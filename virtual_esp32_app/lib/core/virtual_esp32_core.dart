import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adc_physics.dart';

enum LogCategory { safety, zmpt, radio, nvs, crypto }

enum RadioTargetMode { bleA001, loraA002 }

class SerialLogEntry {
  const SerialLogEntry({
    required this.id,
    required this.timestamp,
    required this.category,
    required this.severity,
    required this.message,
  });

  final int id;
  final String timestamp;
  final LogCategory category;
  final String severity;
  final String message;
}

class NtcChannelDef {
  const NtcChannelDef(this.id, this.shortLabel, this.label, this.payloadKey);
  final String id;
  final String shortLabel;
  final String label;
  final String payloadKey;
}

const List<NtcChannelDef> kNtcChannels = <NtcChannelDef>[
  NtcChannelDef('contactor', 'CONT', 'Contactor', 'temp_contactor'),
  NtcChannelDef('motherboard', 'MB', 'Motherboard', 'temp_motherboard'),
  NtcChannelDef('mi_r', 'MI-R', 'Mains In R', 'temp_mir'),
  NtcChannelDef('mi_y', 'MI-Y', 'Mains In Y', 'temp_miy'),
  NtcChannelDef('mi_b', 'MI-B', 'Mains In B', 'temp_mib'),
  NtcChannelDef('iso_r', 'ISO-R', 'Isolator R', 'temp_isor'),
  NtcChannelDef('iso_y', 'ISO-Y', 'Isolator Y', 'temp_isoy'),
  NtcChannelDef('iso_b', 'ISO-B', 'Isolator B', 'temp_isob'),
  NtcChannelDef('mo_1', 'MO-1', 'Motor Out 1', 'temp_mo1'),
  NtcChannelDef('mo_2', 'MO-2', 'Motor Out 2', 'temp_mo2'),
  NtcChannelDef('mo_3', 'MO-3', 'Motor Out 3', 'temp_mo3'),
];

class VirtualEsp32Core extends ChangeNotifier {
  static const String hardwareId = 'ESP32-NEX-8842';
  static const String firmwareVersion = 'v1.0.0-PHASE1';
  static const String _nvsPrefsKey = 'virtual_esp32_s3_nvs_v1';
  static const int _seqRingCapacity = 16;
  static const double overheatThresholdC = 70.0;
  static const double overloadAmps = 10.0;
  static const double dryRunAmps = 7.0;
  static const int recoveryDurationSec = 25;
  static const int estopCooldownSec = 300;
  static const int otaRollbackDurationSec = 30;
  static const int maxLogs = 240;

  SharedPreferences? _prefs;
  Timer? _tickTimer;
  Timer? _waveTimer;
  bool _disposed = false;

  double minPsi = 15.0;
  double maxPsi = 100.0;
  int bypassMinutes = 5;
  bool pressureProtectionEnabled = true;
  bool autoMode = false;
  String securityPin = '1234';
  double totalKwh = 0.0;
  int totalRunSeconds = 0;
  bool paired = false;
  String activePartition = 'ota_0';
  String otaStatus = 'IDLE';
  int nvsWriteCount = 0;

  int zmptPeakR = voltsLLToZmptPeak(412.0);
  int zmptPeakY = voltsLLToZmptPeak(410.0);
  int zmptPeakB = voltsLLToZmptPeak(414.0);
  bool reversePhaseOrder = false;
  double harmonic3Pct = 2.0;
  double harmonic5Pct = 1.5;
  double adcNoiseCounts = 12.0;

  bool autoPhysics = true;
  String autoPhysicsPreset = 'NORMAL';
  int ctAdcCount = ampsToCtAdc(0.0);
  int pressureAdcCount = psiToPressureAdc(0.0);
  double batteryVoltage = 3.32;

  final Map<String, int> ntcAdcCounts = <String, int>{};

  bool screw1 = true;
  bool screw2 = true;
  bool screw3 = true;
  bool screw4 = true;
  bool meshIntact = true;
  bool cableIntact = true;
  bool isolator = true;
  bool fuseR = true;
  bool fuseY = true;
  bool fuseB = true;

  bool isMotorRunning = false;
  bool safetyLock = false;
  bool overheatTripped = false;
  String overheatComponent = '';
  bool emergencyActive = false;
  int emergencyTimer = 0;
  int recoveryCountdown = 0;
  int bypassRemainingSec = 0;
  String pressureTripType = 'NORMAL';
  String voltageFaultType = 'NORMAL';
  String voltageWarningText = '';
  String criticalIncidentId = '';
  bool criticalAlarmAcked = false;
  String semiIncidentId = '';
  bool semiAlarmAcked = false;
  bool _prevGridHealthy = true;
  String _lastTripKey = '';
  int _incidentCounter = 1;
  final List<String> executedSeqIds = <String>[];

  RadioTargetMode radioMode = RadioTargetMode.bleA001;
  bool wsServerRunning = false;
  String localIp = '0.0.0.0';
  int connectedClientCount = 0;
  int wifiRssi = -56;

  int otaChunksReceived = 0;
  final int otaTotalChunks = 20;
  int otaLockRemainingSec = 0;
  bool otaRunning = false;
  bool injectBootFailure = false;
  int rollbackRemainingSec = 0;
  String lastBootReason = 'POWER_ON_RESET';

  double _phaseShiftRad = 0.0;
  int _noiseTick = 0;
  late ZmptAnalysis latestZmpt;
  Map<String, dynamic> latestTelemetry = <String, dynamic>{};

  int core0LoopUs = 108;
  int core1LoopUs = 248;
  int core0JitterUs = 6;
  int core1JitterUs = 4;

  final List<SerialLogEntry> logs = <SerialLogEntry>[];
  int _logSeq = 1;

  void Function(Map<String, dynamic> payload)? onImmediateBroadcast;

  VirtualEsp32Core() {
    for (final NtcChannelDef ch in kNtcChannels) {
      ntcAdcCounts[ch.id] = tempCToNtcAdc(ch.id == 'motherboard' ? 34.0 : 32.0);
    }
    _refreshWaveform();
    latestTelemetry = _buildTelemetryPacket();
    addLog(LogCategory.crypto, 'info', 'CipherHook: PLAIN_JSON (Phase 2 AES-256-GCM ready)');
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    _loadNvs();
    latestTelemetry = _buildTelemetryPacket();
    addLog(
      LogCategory.nvs,
      'ok',
      'NVS mounted (paired=$paired, part=$activePartition, writes=$nvsWriteCount)',
    );

    _waveTimer?.cancel();
    _waveTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (_disposed) return;
      _phaseShiftRad = (_phaseShiftRad + 0.32) % (2.0 * math.pi);
      _noiseTick++;
      _refreshWaveform();
      notifyListeners();
    });

    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      _runOneSecondCoreTick();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _waveTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  void _refreshWaveform() {
    final Stopwatch sw = Stopwatch()..start();
    final RawWaveformSet raw = generateZmptRawSamples(
      peakR: zmptPeakR,
      peakY: zmptPeakY,
      peakB: zmptPeakB,
      reversePhaseOrder: reversePhaseOrder,
      harmonic3Pct: harmonic3Pct,
      harmonic5Pct: harmonic5Pct,
      noiseCounts: adcNoiseCounts,
      phaseShiftRad: _phaseShiftRad,
      noiseSeed: _noiseTick * 7,
    );
    latestZmpt = analyzeZmptSamples(raw);
    sw.stop();
    core1LoopUs = (220 + sw.elapsedMicroseconds).clamp(180, 485);
    core1JitterUs = 2 + (_noiseTick % 9);
    core0LoopUs = wsServerRunning ? (95 + (connectedClientCount * 14)) : 62;
    core0JitterUs = 3 + (_noiseTick % 7);
  }

  int get batteryPercent => lifepo4VoltageToPercent(batteryVoltage);
  bool get lidScrewTampered => !screw1 || !screw2 || !screw3 || !screw4;
  bool get meshTampered => !meshIntact;
  bool get motherboardTampered => lidScrewTampered || meshTampered;
  double get currentAmps => double.parse(ctAdcToAmps(ctAdcCount).toStringAsFixed(2));
  double get pressurePsi => double.parse(pressureAdcToPsi(pressureAdcCount).toStringAsFixed(1));

  double tempCForChannel(String id) {
    final int adc = ntcAdcCounts[id] ?? tempCToNtcAdc(32.0);
    return double.parse(ntcAdcToTempC(adc).toStringAsFixed(1));
  }

  String get maxTempComponentId {
    String maxId = kNtcChannels.first.id;
    double maxVal = -100.0;
    for (final NtcChannelDef ch in kNtcChannels) {
      final double t = tempCForChannel(ch.id);
      if (t > maxVal) {
        maxVal = t;
        maxId = ch.id;
      }
    }
    return maxId;
  }

  double get maxPanelTemp => tempCForChannel(maxTempComponentId);

  Map<String, double> get sramBreakdownKb {
    final double waveformKb = (kSamplesPerCycle * 3 * 2) / 1024.0 + 18.0;
    final double telemetryKb = 28.4 + (connectedClientCount * 6.2);
    final double seqRingKb = (_seqRingCapacity * 0.25) + 2.0;
    final double coreStackKb = 96.5 + (otaRunning ? 32.0 : 0.0);
    final double used = waveformKb + telemetryKb + seqRingKb + coreStackKb;
    final double free = (512.0 - used).clamp(0.0, 512.0);
    return <String, double>{
      'waveform': double.parse(waveformKb.toStringAsFixed(1)),
      'telemetry': double.parse(telemetryKb.toStringAsFixed(1)),
      'seqRing': double.parse(seqRingKb.toStringAsFixed(1)),
      'heapStack': double.parse(coreStackKb.toStringAsFixed(1)),
      'free': double.parse(free.toStringAsFixed(1)),
    };
  }

  Map<String, Object> get nvsSnapshot => <String, Object>{
        'min_psi': minPsi,
        'max_psi': maxPsi,
        'bypass_minutes': bypassMinutes,
        'pressure_protection_enabled': pressureProtectionEnabled,
        'auto_mode': autoMode,
        'security_pin': securityPin,
        'total_kwh': double.parse(totalKwh.toStringAsFixed(3)),
        'total_run_seconds': totalRunSeconds,
        'paired': paired,
        'active_partition': activePartition,
        'ota_status': otaStatus,
      };

  void _loadNvs() {
    final String? raw = _prefs?.getString(_nvsPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      minPsi = _asDouble(decoded['min_psi'], minPsi).clamp(0.0, 150.0);
      maxPsi = _asDouble(decoded['max_psi'], maxPsi).clamp(0.0, 150.0);
      bypassMinutes = _asInt(decoded['bypass_minutes'], bypassMinutes).clamp(5, 30);
      pressureProtectionEnabled =
          _asBool(decoded['pressure_protection_enabled'], pressureProtectionEnabled);
      autoMode = _asBool(decoded['auto_mode'], autoMode);
      securityPin = decoded['security_pin']?.toString() ?? securityPin;
      totalKwh = _asDouble(decoded['total_kwh'], totalKwh);
      totalRunSeconds = _asInt(decoded['total_run_seconds'], totalRunSeconds);
      paired = _asBool(decoded['paired'], paired);
      activePartition = decoded['active_partition']?.toString() ?? activePartition;
      otaStatus = decoded['ota_status']?.toString() ?? otaStatus;
      nvsWriteCount = _asInt(decoded['nvs_write_count'], 0);
    } catch (_) {}
  }

  void _commitNvs(String reason) {
    nvsWriteCount++;
    final Map<String, Object> blob = <String, Object>{
      ...nvsSnapshot,
      'nvs_write_count': nvsWriteCount,
    };
    _prefs?.setString(_nvsPrefsKey, jsonEncode(blob));
    addLog(LogCategory.nvs, 'ok', 'NVS write #$nvsWriteCount ($reason)');
  }

  void addLog(LogCategory cat, String severity, String message) {
    final DateTime now = DateTime.now();
    final String ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(
      0,
      SerialLogEntry(
        id: _logSeq++,
        timestamp: ts,
        category: cat,
        severity: severity,
        message: message,
      ),
    );
    if (logs.length > maxLogs) {
      logs.removeRange(maxLogs, logs.length);
    }
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  void _runOneSecondCoreTick() {
    if (emergencyActive && emergencyTimer > 0) {
      emergencyTimer--;
      if (emergencyTimer == 0) {
        emergencyActive = false;
        addLog(LogCategory.safety, 'ok', 'E-Stop 5-min cooldown completed');
      }
    }

    if (otaLockRemainingSec > 0) otaLockRemainingSec--;
    if (rollbackRemainingSec > 0) {
      rollbackRemainingSec--;
      if (rollbackRemainingSec == 0) {
        activePartition = activePartition == 'ota_0' ? 'ota_1' : 'ota_0';
        otaStatus = 'UPDATE_FAILED (Rolled Back)';
        lastBootReason = 'WATCHDOG_OTA_ROLLBACK';
        _commitNvs('ota_rollback');
        addLog(
          LogCategory.safety,
          'error',
          'Boot check failed! Auto-rolled back to $activePartition',
        );
      }
    } else if (otaRunning) {
      if (batteryPercent < 30) {
        otaRunning = false;
        otaStatus = 'POSTPONED_LOW_BATT';
        addLog(LogCategory.safety, 'warn', 'OTA postponed: battery $batteryPercent% < 30%');
      } else if (otaChunksReceived < otaTotalChunks) {
        otaChunksReceived++;
        otaStatus = 'DOWNLOADING ${(otaChunksReceived * 100 ~/ otaTotalChunks)}%';
        if (otaChunksReceived == otaTotalChunks) {
          otaRunning = false;
          final String targetPart = activePartition == 'ota_0' ? 'ota_1' : 'ota_0';
          activePartition = targetPart;
          otaLockRemainingSec = 15 * 60;
          if (injectBootFailure) {
            otaStatus = 'VERIFYING_NEW_BOOT';
            rollbackRemainingSec = otaRollbackDurationSec;
            addLog(
              LogCategory.safety,
              'warn',
              'Switched to $targetPart; verifying boot (30s rollback timer armed)',
            );
          } else {
            otaStatus = 'ACTIVE_VERIFIED';
            _commitNvs('ota_commit');
            addLog(LogCategory.nvs, 'ok', 'OTA committed cleanly on $targetPart');
          }
        }
      }
    }

    if (lidScrewTampered) {
      _tripCritical('LID SCREW TAMPER', 'Panel cover limit switch opened!');
    } else if (meshTampered) {
      _tripCritical('COPPER MESH CUT', 'Enclosure security mesh severed!');
    } else if (!cableIntact) {
      _tripCritical('SUBMERSIBLE CABLE CUT', 'Motor cable continuity broken!');
    }

    final String hottestId = maxTempComponentId;
    final double hottestC = tempCForChannel(hottestId);
    if (hottestC >= overheatThresholdC && !overheatTripped) {
      overheatTripped = true;
      overheatComponent = hottestId;
      _tripCritical(
        'THERMAL OVERHEAT TRIP',
        '${hottestId.toUpperCase()} reached ${hottestC.toStringAsFixed(1)} C (>=70 C)',
      );
    }

    final bool gridOk = latestZmpt.isGridHealthy &&
        latestZmpt.isPhaseHealthy &&
        !latestZmpt.reverseSequence;
    if (!gridOk) {
      if (isMotorRunning) {
        final String reason = latestZmpt.reverseSequence
            ? 'REVERSE_SEQUENCE'
            : latestZmpt.voltageFaultType;
        stopMotor(reason: reason);
        _tripSemiCritical(
          latestZmpt.reverseSequence ? 'REVERSE PHASE SEQUENCE' : latestZmpt.voltageFaultType,
          latestZmpt.reverseSequence
              ? 'Sequence factor ${latestZmpt.sequenceFactor} (R-B-Y inverted).'
              : latestZmpt.voltageWarningText,
        );
      }
      recoveryCountdown = 0;
    } else {
      if (!_prevGridHealthy && autoMode && !isMotorRunning && !safetyLock && !emergencyActive) {
        recoveryCountdown = recoveryDurationSec;
        addLog(LogCategory.zmpt, 'info', 'Grid healthy -> 25s auto-recovery countdown started');
      }
      if (recoveryCountdown > 0) {
        recoveryCountdown--;
        if (recoveryCountdown == 0 && autoMode && !isMotorRunning) {
          tryStartMotor(source: 'AUTO_RECOVERY');
        }
      }
    }
    _prevGridHealthy = gridOk;

    if (isMotorRunning) {
      totalRunSeconds++;
      if (autoPhysics) {
        if (autoPhysicsPreset == 'OVERLOAD') {
          ctAdcCount = ampsToCtAdc(12.4);
        } else if (autoPhysicsPreset == 'DRY_RUN') {
          ctAdcCount = ampsToCtAdc(4.3);
        } else {
          ctAdcCount = ampsToCtAdc(8.35 + ((_noiseTick % 5) * 0.06));
        }

        final double currentPsi = pressurePsi;
        if (autoPhysicsPreset == 'VALVE_CLOSED') {
          pressureAdcCount = psiToPressureAdc((currentPsi + 14.0).clamp(0.0, 150.0));
        } else if (autoPhysicsPreset == 'PIPE_LEAK') {
          pressureAdcCount = psiToPressureAdc((currentPsi + 2.0).clamp(0.0, 9.0));
        } else {
          pressureAdcCount = psiToPressureAdc((currentPsi + 6.0).clamp(0.0, 48.0));
        }
      }

      final double avgLL = (latestZmpt.vrLL + latestZmpt.vyLL + latestZmpt.vbLL) / 3.0;
      final double kw = (kSqrt3 * avgLL * currentAmps * 0.94) / 1000.0;
      totalKwh += kw / 3600.0;

      if (!isolator) {
        stopMotor(reason: 'ISOLATOR_TRIP');
        _tripSemiCritical('ISOLATOR TRIP', 'Main isolator opened while motor running.');
      } else if (!fuseR || !fuseY || !fuseB) {
        stopMotor(reason: 'FUSE_BREAK');
        _tripSemiCritical('FUSE BREAK', 'Phase fuse open while motor running.');
      } else if (currentAmps > overloadAmps) {
        voltageFaultType = 'OVERLOAD';
        voltageWarningText = 'OVERLOAD TRIP (${currentAmps.toStringAsFixed(1)}A)';
        stopMotor(reason: 'OVERLOAD');
        _tripSemiCritical('OVERLOAD TRIP', voltageWarningText);
      } else if (currentAmps < dryRunAmps) {
        voltageFaultType = 'DRY_RUN';
        voltageWarningText = 'DRY RUN TRIP (${currentAmps.toStringAsFixed(1)}A)';
        stopMotor(reason: 'DRY_RUN');
        _tripSemiCritical('DRY RUN TRIP', voltageWarningText);
      } else if (pressureProtectionEnabled) {
        if (pressurePsi > maxPsi) {
          pressureTripType = 'HIGH_PRESSURE';
          stopMotor(reason: 'HIGH_PRESSURE');
          _tripSemiCritical(
            'HIGH PRESSURE TRIP',
            'Pressure ${pressurePsi.toStringAsFixed(1)} PSI > $maxPsi PSI',
          );
        } else if (bypassRemainingSec > 0) {
          bypassRemainingSec--;
        } else if (pressurePsi <= minPsi) {
          pressureTripType = 'LOW_PRESSURE';
          stopMotor(reason: 'LOW_PRESSURE');
          _tripSemiCritical(
            'LOW PRESSURE TRIP',
            'Bypass ended & pressure ${pressurePsi.toStringAsFixed(1)} PSI <= $minPsi PSI',
          );
        }
      }
    } else if (autoPhysics) {
      ctAdcCount = ampsToCtAdc(0.0);
      if (autoPhysicsPreset == 'VALVE_CLOSED') {
        final double held = math.max(pressurePsi, maxPsi + 12.0).clamp(0.0, 150.0);
        pressureAdcCount = psiToPressureAdc(held);
      } else if (pressurePsi > 0.0) {
        pressureAdcCount = psiToPressureAdc((pressurePsi - 3.0).clamp(0.0, 150.0));
      }
    }

    latestTelemetry = _buildTelemetryPacket();
    onImmediateBroadcast?.call(latestTelemetry);
    notifyListeners();
  }

  bool tryStartMotor({String source = 'MANUAL'}) {
    if (isMotorRunning) return true;
    if (safetyLock) {
      addLog(LogCategory.safety, 'error', 'START blocked ($source): Safety Lock active');
      return false;
    }
    if (emergencyActive) {
      addLog(LogCategory.safety, 'error', 'START blocked ($source): E-Stop cooldown ${emergencyTimer}s');
      return false;
    }
    if (!latestZmpt.isGridHealthy || !latestZmpt.isPhaseHealthy || latestZmpt.reverseSequence) {
      addLog(LogCategory.zmpt, 'warn', 'START blocked ($source): Grid/Phase/Sequence fault');
      return false;
    }
    if (!isolator || !fuseR || !fuseY || !fuseB) {
      addLog(LogCategory.safety, 'warn', 'START blocked ($source): Isolator/Fuse open');
      return false;
    }
    if (pressureProtectionEnabled && pressurePsi > maxPsi) {
      addLog(
        LogCategory.safety,
        'warn',
        'START blocked ($source): Backpressure ${pressurePsi.toStringAsFixed(1)} > $maxPsi PSI',
      );
      _tripSemiCritical(
        'HIGH PRESSURE BLOCK',
        'Pre-start pressure ${pressurePsi.toStringAsFixed(1)} PSI > $maxPsi PSI',
      );
      return false;
    }

    isMotorRunning = true;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    bypassRemainingSec = pressureProtectionEnabled ? (bypassMinutes * 60) : 0;
    addLog(LogCategory.safety, 'ok', 'RELAY ON ($source) | Min-PSI bypass=${bypassRemainingSec}s');
    _emitNow();
    return true;
  }

  void stopMotor({String reason = 'MANUAL'}) {
    if (!isMotorRunning) return;
    isMotorRunning = false;
    ctAdcCount = ampsToCtAdc(0.0);
    bypassRemainingSec = 0;
    addLog(LogCategory.safety, 'info', 'RELAY OFF ($reason)');
    _emitNow();
  }

  void triggerEmergencyStop() {
    stopMotor(reason: 'E_STOP');
    emergencyActive = true;
    emergencyTimer = estopCooldownSec;
    addLog(LogCategory.safety, 'error', 'E-STOP latched (5-min cooldown started)');
    _emitNow();
  }

  void _tripCritical(String title, String body) {
    stopMotor(reason: title);
    safetyLock = true;
    final String key = 'C:$title';
    if (_lastTripKey == key && criticalIncidentId.isNotEmpty && !criticalAlarmAcked) return;
    _lastTripKey = key;
    if (criticalIncidentId.isEmpty || criticalAlarmAcked) {
      criticalIncidentId = 'crit_${DateTime.now().millisecondsSinceEpoch}_${_incidentCounter++}';
      criticalAlarmAcked = false;
    }
    addLog(LogCategory.safety, 'error', 'CRITICAL: $title -> $body');
    final Map<String, dynamic> pkt = _buildTelemetryPacket(
      cmd: 'CRITICAL_ALARM',
      fault: title,
      body: body,
      incidentId: criticalIncidentId,
    );
    latestTelemetry = pkt;
    onImmediateBroadcast?.call(pkt);
    notifyListeners();
  }

  void _tripSemiCritical(String title, String body) {
    final String key = 'S:$title';
    if (_lastTripKey == key && semiIncidentId.isNotEmpty && !semiAlarmAcked) return;
    _lastTripKey = key;
    if (semiIncidentId.isEmpty || semiAlarmAcked) {
      semiIncidentId = 'semi_${DateTime.now().millisecondsSinceEpoch}_${_incidentCounter++}';
      semiAlarmAcked = false;
    }
    addLog(LogCategory.safety, 'warn', 'SEMI-CRITICAL: $title -> $body');
    final Map<String, dynamic> pkt = _buildTelemetryPacket(
      cmd: 'SEMI_CRITICAL_ALARM',
      fault: title,
      body: body,
      incidentId: semiIncidentId,
    );
    latestTelemetry = pkt;
    onImmediateBroadcast?.call(pkt);
    notifyListeners();
  }

  void _emitNow() {
    latestTelemetry = _buildTelemetryPacket();
    onImmediateBroadcast?.call(latestTelemetry);
    notifyListeners();
  }

  Map<String, dynamic> _buildTelemetryPacket({
    String? cmd,
    String? fault,
    String? body,
    String? incidentId,
  }) {
    final double avgLL = (latestZmpt.vrLL + latestZmpt.vyLL + latestZmpt.vbLL) / 3.0;
    final double kw = isMotorRunning ? (kSqrt3 * avgLL * currentAmps * 0.94) / 1000.0 : 0.0;
    final String effectiveVoltageFault =
        (voltageFaultType == 'OVERLOAD' || voltageFaultType == 'DRY_RUN')
            ? voltageFaultType
            : latestZmpt.voltageFaultType;
    final String effectiveWarning =
        voltageWarningText.isNotEmpty ? voltageWarningText : latestZmpt.voltageWarningText;

    final Map<String, dynamic> packet = <String, dynamic>{
      'hardware_id': hardwareId,
      'firmware_version': firmwareVersion,
      'is_motor_running': isMotorRunning,
      'is_auto_mode': autoMode,
      'is_grid_healthy': latestZmpt.isGridHealthy,
      'is_phase_healthy': latestZmpt.isPhaseHealthy,
      'reverse_sequence': latestZmpt.reverseSequence,
      'recovery_countdown': recoveryCountdown,
      'emergency_active': emergencyActive,
      'emergency_timer': emergencyTimer,
      'vr': latestZmpt.vrLL,
      'vy': latestZmpt.vyLL,
      'vb': latestZmpt.vbLL,
      'amps': currentAmps,
      'freq': latestZmpt.isGridHealthy ? 50.0 : 0.0,
      'pf': isMotorRunning ? 0.94 : 0.0,
      'kw': double.parse(kw.toStringAsFixed(2)),
      'kwh': double.parse(totalKwh.toStringAsFixed(3)),
      'total_run_seconds': totalRunSeconds,
      'wifi_rssi': wifiRssi,
      'pressure_psi': pressurePsi,
      'pressure_trip_type': pressureTripType,
      'min_psi': minPsi,
      'max_psi': maxPsi,
      'bypass_minutes': bypassMinutes,
      'bypass_remaining_sec': bypassRemainingSec,
      'pressure_protection_enabled': pressureProtectionEnabled,
      'isolator': isolator,
      'fuse_r': fuseR,
      'fuse_y': fuseY,
      'fuse_b': fuseB,
      'screw_1': screw1,
      'screw_2': screw2,
      'screw_3': screw3,
      'screw_4': screw4,
      'lid_screw_tampered': lidScrewTampered,
      'mesh_tampered': meshTampered,
      'motherboard_tampered': motherboardTampered,
      'cable_intact': cableIntact,
      'max_panel_temp': maxPanelTemp,
      'overheat_tripped': overheatTripped,
      'overheat_component': overheatComponent,
      'voltage_fault_type': effectiveVoltageFault,
      'voltage_warning_text': effectiveWarning,
      'voltage_unbalance_pct': latestZmpt.unbalancePct,
      'critical_incident_id': criticalIncidentId,
      'critical_alarm_acked': criticalAlarmAcked,
      'semi_incident_id': semiIncidentId,
      'semi_critical_alarm_acked': semiAlarmAcked,
    };

    for (final NtcChannelDef ch in kNtcChannels) {
      packet[ch.payloadKey] = tempCForChannel(ch.id);
    }

    if (cmd != null) packet['cmd'] = cmd;
    if (fault != null) packet['fault'] = fault;
    if (body != null) packet['body'] = body;
    if (incidentId != null) packet['incident_id'] = incidentId;
    return packet;
  }

  void handleIncomingCommand(Map<String, dynamic> msg) {
    final String? seqRaw = msg['seq_id']?.toString();
    if (seqRaw != null && seqRaw.isNotEmpty) {
      if (executedSeqIds.contains(seqRaw)) {
        addLog(LogCategory.radio, 'warn', 'Replay ignored: seq_id=$seqRaw');
        return;
      }
      executedSeqIds.add(seqRaw);
      if (executedSeqIds.length > _seqRingCapacity) {
        executedSeqIds.removeAt(0);
      }
    }

    final String action = (msg['action'] ?? msg['cmd'] ?? '').toString().toUpperCase();
    addLog(LogCategory.radio, 'info', 'RX CMD: $action');

    if (action == 'START' || action == 'START_MOTOR') {
      tryStartMotor(source: 'APP_REMOTE');
    } else if (action == 'STOP' || action == 'STOP_MOTOR') {
      stopMotor(reason: 'APP_REMOTE');
    } else if (action == 'SET_AUTO_MODE') {
      final bool next = msg['enabled'] == true || msg['auto'] == true;
      if (next != autoMode) {
        autoMode = next;
        _commitNvs('auto_mode');
      }
    } else if (action == 'SET_PRESSURE_CONFIG') {
      bool changed = false;
      if (msg['enabled'] is bool && msg['enabled'] != pressureProtectionEnabled) {
        pressureProtectionEnabled = msg['enabled'] == true;
        changed = true;
      }
      if (msg['min_psi'] is num) {
        final double nextMin = (msg['min_psi'] as num).toDouble().clamp(0.0, 150.0);
        if (nextMin != minPsi) {
          minPsi = nextMin;
          changed = true;
        }
      }
      if (msg['max_psi'] is num) {
        final double nextMax = (msg['max_psi'] as num).toDouble().clamp(0.0, 150.0);
        if (nextMax != maxPsi) {
          maxPsi = nextMax;
          changed = true;
        }
      }
      if (msg['bypass_minutes'] is num) {
        final int nextByp = (msg['bypass_minutes'] as num).toInt().clamp(5, 30);
        if (nextByp != bypassMinutes) {
          bypassMinutes = nextByp;
          changed = true;
        }
      }
      if (changed) _commitNvs('pressure_config');
    } else if (action == 'SET_SECURITY_PIN' && msg['pin'] != null) {
      final String nextPin = msg['pin'].toString().trim();
      if (nextPin.isNotEmpty && nextPin != securityPin) {
        securityPin = nextPin;
        _commitNvs('security_pin');
      }
    } else if (action == 'ACK_CRITICAL' || action == 'DISMISS_ALARM') {
      criticalAlarmAcked = true;
      addLog(LogCategory.safety, 'ok', 'Critical siren silenced (Safety Lock remains active)');
    } else if (action == 'ACK_SEMI_CRITICAL') {
      semiAlarmAcked = true;
      pressureTripType = 'NORMAL';
      if (voltageFaultType == 'OVERLOAD' || voltageFaultType == 'DRY_RUN') {
        voltageFaultType = 'NORMAL';
        voltageWarningText = '';
      }
      addLog(LogCategory.safety, 'ok', 'Semi-critical alarm acknowledged');
    } else {
      addLog(LogCategory.radio, 'warn', 'Unknown command: $action');
    }
    _emitNow();
  }

  void repairAllAndClearLock() {
    screw1 = true;
    screw2 = true;
    screw3 = true;
    screw4 = true;
    meshIntact = true;
    cableIntact = true;
    isolator = true;
    fuseR = true;
    fuseY = true;
    fuseB = true;
    for (final NtcChannelDef ch in kNtcChannels) {
      ntcAdcCounts[ch.id] = tempCToNtcAdc(ch.id == 'motherboard' ? 34.0 : 32.0);
    }
    autoPhysicsPreset = 'NORMAL';
    pressureAdcCount = psiToPressureAdc(0.0);
    ctAdcCount = ampsToCtAdc(0.0);
    safetyLock = false;
    overheatTripped = false;
    overheatComponent = '';
    emergencyActive = false;
    emergencyTimer = 0;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    criticalIncidentId = '';
    criticalAlarmAcked = false;
    semiIncidentId = '';
    semiAlarmAcked = false;
    _lastTripKey = '';
    addLog(LogCategory.safety, 'ok', 'All faults repaired & Safety Lock cleared');
    _emitNow();
  }

  void softRebootEn() {
    isMotorRunning = false;
    safetyLock = false;
    overheatTripped = false;
    overheatComponent = '';
    emergencyActive = false;
    emergencyTimer = 0;
    recoveryCountdown = 0;
    bypassRemainingSec = 0;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    criticalIncidentId = '';
    criticalAlarmAcked = false;
    semiIncidentId = '';
    semiAlarmAcked = false;
    _lastTripKey = '';
    executedSeqIds.clear();
    lastBootReason = 'EN_SOFT_REBOOT';
    addLog(LogCategory.nvs, 'info', 'EN soft reboot: RAM cleared, NVS preserved (writes=$nvsWriteCount)');
    _emitNow();
  }

  Future<void> factoryResetBoot() async {
    await _prefs?.remove(_nvsPrefsKey);
    minPsi = 15.0;
    maxPsi = 100.0;
    bypassMinutes = 5;
    pressureProtectionEnabled = true;
    autoMode = false;
    securityPin = '1234';
    totalKwh = 0.0;
    totalRunSeconds = 0;
    paired = false;
    activePartition = 'ota_0';
    otaStatus = 'IDLE';
    nvsWriteCount = 0;
    otaChunksReceived = 0;
    otaRunning = false;
    otaLockRemainingSec = 0;
    rollbackRemainingSec = 0;
    repairAllAndClearLock();
    lastBootReason = 'FACTORY_NVS_WIPE';
    addLog(LogCategory.nvs, 'warn', 'NVS wiped -> chip reset to UNPROVISIONED state');
    _emitNow();
  }

  void commitRuntimeCountersToNvs() {
    _commitNvs('runtime_counters');
    notifyListeners();
  }

  void setWsState({bool? running, String? ip, int? clients}) {
    if (running != null) wsServerRunning = running;
    if (ip != null) localIp = ip;
    if (clients != null) {
      connectedClientCount = clients;
      if (clients > 0 && !paired) {
        paired = true;
        _commitNvs('first_client_paired');
      }
    }
    notifyListeners();
  }

  void setRadioMode(RadioTargetMode mode) {
    radioMode = mode;
    addLog(
      LogCategory.radio,
      'info',
      'BLE role preset -> ${mode == RadioTargetMode.bleA001 ? "Direct BLE (A001)" : "LoRa Bridge (A002)"} (Phase 2)',
    );
    notifyListeners();
  }

  void setZmptPreset(String preset) {
    if (preset == 'NORMAL') {
      zmptPeakR = voltsLLToZmptPeak(412.0);
      zmptPeakY = voltsLLToZmptPeak(410.0);
      zmptPeakB = voltsLLToZmptPeak(414.0);
      reversePhaseOrder = false;
    } else if (preset == 'SINGLE_PHASE') {
      zmptPeakR = voltsLLToZmptPeak(410.0);
      zmptPeakY = 0;
      zmptPeakB = voltsLLToZmptPeak(412.0);
      reversePhaseOrder = false;
    } else if (preset == 'GRID_CUT') {
      zmptPeakR = 0;
      zmptPeakY = 0;
      zmptPeakB = 0;
      reversePhaseOrder = false;
    } else if (preset == 'REVERSE') {
      zmptPeakR = voltsLLToZmptPeak(412.0);
      zmptPeakY = voltsLLToZmptPeak(410.0);
      zmptPeakB = voltsLLToZmptPeak(414.0);
      reversePhaseOrder = true;
    }
    _refreshWaveform();
    addLog(LogCategory.zmpt, 'info', 'ZMPT preset -> $preset (seq=${latestZmpt.sequenceFactor})');
    notifyListeners();
  }

  void startOrResumeOta() {
    if (batteryPercent < 30) {
      otaStatus = 'POSTPONED_LOW_BATT';
      addLog(LogCategory.safety, 'warn', 'OTA blocked: battery $batteryPercent% < 30%');
      notifyListeners();
      return;
    }
    if (otaChunksReceived >= otaTotalChunks) {
      otaChunksReceived = 0;
    }
    otaRunning = true;
    otaStatus = 'DOWNLOADING';
    addLog(LogCategory.nvs, 'info', 'OTA stream started/resumed from chunk $otaChunksReceived/$otaTotalChunks');
    notifyListeners();
  }

  void pauseOta() {
    otaRunning = false;
    otaStatus = 'PAUSED (${otaChunksReceived * 100 ~/ otaTotalChunks}%)';
    addLog(LogCategory.nvs, 'info', 'OTA paused at chunk $otaChunksReceived/$otaTotalChunks');
    notifyListeners();
  }

  void triggerRefresh() => notifyListeners();

  double _asDouble(Object? v, double fallback) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? fallback;
  }

  int _asInt(Object? v, int fallback) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? fallback;
  }

  bool _asBool(Object? v, bool fallback) {
    if (v is bool) return v;
    return fallback;
  }
}

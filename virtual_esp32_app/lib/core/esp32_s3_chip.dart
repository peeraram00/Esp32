import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'signal_dsp.dart';

enum LogCategory { boot, safety, zmpt, wire, radio, nvs, crypto }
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
  const NtcChannelDef(this.id, this.shortLabel, this.payloadKey);
  final String id;
  final String shortLabel;
  final String payloadKey;
}

const List<NtcChannelDef> kNtcChannels = <NtcChannelDef>[
  NtcChannelDef('contactor', 'CONT', 'temp_contactor'),
  NtcChannelDef('motherboard', 'MB', 'temp_motherboard'),
  NtcChannelDef('mi_r', 'MI-R', 'temp_mir'),
  NtcChannelDef('mi_y', 'MI-Y', 'temp_miy'),
  NtcChannelDef('mi_b', 'MI-B', 'temp_mib'),
  NtcChannelDef('iso_r', 'ISO-R', 'temp_isor'),
  NtcChannelDef('iso_y', 'ISO-Y', 'temp_isoy'),
  NtcChannelDef('iso_b', 'ISO-B', 'temp_isob'),
  NtcChannelDef('mo_1', 'MO-1', 'temp_mo1'),
  NtcChannelDef('mo_2', 'MO-2', 'temp_mo2'),
  NtcChannelDef('mo_3', 'MO-3', 'temp_mo3'),
];

/// Pure Black-Box ESP32-S3-WROOM-1-N16R8 Controller.
/// Receives ONLY raw pin voltages/ADC counts and digital GPIO levels over Port 82 Virtual Wire.
class Esp32S3Chip extends ChangeNotifier {
  static const String moduleName = 'ESP32-S3-WROOM-1-N16R8';
  static const String chipSilicon = 'ESP32-S3 (QFN56) rev v0.2';
  static const String serialNumber = 'NX32S3-N16R8-8842A9';
  static const String efuseMac = '48:27:E2:88:42:1C';
  static const String hardwareId = 'ESP32-NEX-8842';
  static const String firmwareVersion = 'v2.0.0-N16R8-HIL';
  static const String flashSpec = '16 MB Quad SPI (80 MHz)';
  static const String psramSpec = '8 MB Octal OPI PSRAM (80 MHz)';
  static const String _nvsPrefsKey = 'esp32_s3_n16r8_nvs_v2';

  static const int _seqRingCapacity = 16;
  static const double overheatThresholdC = 70.0;
  static const double overloadAmps = 10.0;
  static const double dryRunAmps = 7.0;
  static const int recoveryDurationSec = 25;
  static const int estopCooldownSec = 300;
  static const int otaRollbackDurationSec = 30;
  static const int maxLogs = 260;

  SharedPreferences? _prefs;
  Timer? _tickTimer;
  bool _disposed = false;

  // Persistent NVS Flash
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

  // Raw Hardware Pin Registers (driven externally by Port 82 Virtual Wire)
  final Map<int, int> adcRegisters = <int, int>{
    1: kAdcMid,
    2: kAdcMid,
    3: kAdcMid,
    4: 0,
    5: 0,
    6: tempCToNtcAdc(32.0),
    7: battVoltageToAdc(3.32),
  };

  final Map<int, bool> gpioInputRegisters = <int, bool>{
    8: true,  // Screw 1
    9: true,  // Screw 2
    10: true, // Screw 3
    11: true, // Screw 4
    12: true, // Copper Mesh
    13: true, // Submersible Cable
    14: true, // Main Isolator
    15: true, // Fuse R
    16: true, // Fuse Y
    17: true, // Fuse B
    18: true, // HW E-Stop (active LOW)
  };

  final Map<int, bool> gpioOutputRegisters = <int, bool>{
    21: false, // Motor Contactor Relay
    38: false, // Safety Lock Fault LED
    39: false, // NTC MUX S0
    40: false, // NTC MUX S1
    41: false, // NTC MUX S2
    42: false, // NTC MUX S3
    48: true,  // Onboard RGB LED
  };

  List<int> _zmptBufR = List<int>.filled(kSamplesPerCycle, kAdcMid);
  List<int> _zmptBufY = List<int>.filled(kSamplesPerCycle, kAdcMid);
  List<int> _zmptBufB = List<int>.filled(kSamplesPerCycle, kAdcMid);
  final Map<String, int> ntcAdcRegisters = <String, int>{};

  // Core runtime state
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
  bool _prevGridHealthy = false;
  String _lastTripKey = '';
  int _incidentCounter = 1;
  final List<String> executedSeqIds = <String>[];

  // Radio (Port 81) & Virtual Wire (Port 82)
  RadioTargetMode radioMode = RadioTargetMode.bleA001;
  bool radioServerRunning = false;
  int radioClientCount = 0;
  bool wireServerRunning = false;
  int wireClientCount = 0;
  int wirePacketsRx = 0;
  String localIp = '0.0.0.0';
  int wifiRssi = -54;

  // OTA simulation
  int otaChunksReceived = 0;
  final int otaTotalChunks = 20;
  int otaLockRemainingSec = 0;
  bool otaRunning = false;
  bool injectBootFailure = false;
  int rollbackRemainingSec = 0;
  String lastBootReason = 'POWERON_RESET';

  // Core telemetry
  late ZmptDspResult latestZmpt;
  Map<String, dynamic> latestTelemetry = <String, dynamic>{};
  int core0LoopUs = 98;
  int core1LoopUs = 216;
  int _tickCount = 0;

  final List<SerialLogEntry> logs = <SerialLogEntry>[];
  int _logSeq = 1;

  void Function(Map<String, dynamic> payload)? onRadioBroadcast;
  void Function(Map<String, dynamic> outputState)? onWireOutputSync;

  Esp32S3Chip() {
    for (final NtcChannelDef ch in kNtcChannels) {
      ntcAdcRegisters[ch.id] = tempCToNtcAdc(ch.id == 'motherboard' ? 34.0 : 32.0);
    }
    latestZmpt = processZmptRawBuffer(_zmptBufR, _zmptBufY, _zmptBufB);
    latestTelemetry = _buildTelemetryPacket();
    _emitBootBanner();
  }

  void _emitBootBanner() {
    addLog(LogCategory.boot, 'info', 'ESP-ROM:esp32s3-20210327 (Build Mar 27 2021)');
    addLog(LogCategory.boot, 'info', 'rst:0x1 ($lastBootReason), boot:0x8 (SPI_FAST_FLASH_BOOT)');
    addLog(LogCategory.boot, 'ok', '$moduleName | $chipSilicon | 240MHz Dual-Core');
    addLog(LogCategory.boot, 'ok', 'Flash: $flashSpec | PSRAM: $psramSpec');
    addLog(LogCategory.boot, 'info', 'eFuse MAC: $efuseMac | S/N: $serialNumber');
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
      'NVS partition mounted (paired=$paired, part=$activePartition, writes=$nvsWriteCount)',
    );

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
    _tickTimer?.cancel();
    super.dispose();
  }

  // Computed getters from raw pin registers
  bool get screw1 => gpioInputRegisters[8] ?? true;
  bool get screw2 => gpioInputRegisters[9] ?? true;
  bool get screw3 => gpioInputRegisters[10] ?? true;
  bool get screw4 => gpioInputRegisters[11] ?? true;
  bool get meshIntact => gpioInputRegisters[12] ?? true;
  bool get cableIntact => gpioInputRegisters[13] ?? true;
  bool get isolator => gpioInputRegisters[14] ?? true;
  bool get fuseR => gpioInputRegisters[15] ?? true;
  bool get fuseY => gpioInputRegisters[16] ?? true;
  bool get fuseB => gpioInputRegisters[17] ?? true;
  bool get estopButtonHigh => gpioInputRegisters[18] ?? true;

  bool get lidScrewTampered => !screw1 || !screw2 || !screw3 || !screw4;
  bool get meshTampered => !meshIntact;
  bool get motherboardTampered => lidScrewTampered || meshTampered;

  double get batteryVoltage => battAdcToVoltage(adcRegisters[7] ?? battVoltageToAdc(3.32));
  int get batteryPercent => lifepo4VoltageToPercent(batteryVoltage);
  double get currentAmps =>
      double.parse(ctAdcToAmps(adcRegisters[4] ?? 0).toStringAsFixed(2));
  double get pressurePsi =>
      double.parse(pressureAdcToPsi(adcRegisters[5] ?? 0).toStringAsFixed(1));

  double tempCForChannel(String id) {
    final int adc = ntcAdcRegisters[id] ?? tempCToNtcAdc(32.0);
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
    final double waveformKb = 18.2;
    final double commsKb = 32.0 + (radioClientCount * 6.0) + (wireClientCount * 4.5);
    final double coreStackKb = 98.4 + (otaRunning ? 28.0 : 0.0);
    final double used = waveformKb + commsKb + coreStackKb;
    return <String, double>{
      'waveform': waveformKb,
      'comms': double.parse(commsKb.toStringAsFixed(1)),
      'stack': double.parse(coreStackKb.toStringAsFixed(1)),
      'free': double.parse((512.0 - used).clamp(0.0, 512.0).toStringAsFixed(1)),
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

  /// External Port 82 Virtual Wire feeds raw ADC arrays & GPIO logic levels here.
  void ingestVirtualWireFrame(Map<String, dynamic> msg) {
    wirePacketsRx++;
    final String cmd = (msg['cmd'] ?? 'PIN_FRAME').toString().toUpperCase();

    if (cmd == 'REPAIR_ALL') {
      repairAllPhysicalFaults();
      return;
    }

    if (cmd == 'SET_GPIO') {
      final int? pin = _tryInt(msg['pin']);
      if (pin != null && gpioInputRegisters.containsKey(pin)) {
        gpioInputRegisters[pin] = msg['level'] == 1 || msg['level'] == true;
        addLog(LogCategory.wire, 'info', 'PIN GPIO$pin <- ${gpioInputRegisters[pin]! ? "HIGH" : "LOW"}');
      }
    } else if (cmd == 'SET_ADC') {
      final int? pin = _tryInt(msg['pin']);
      final int? raw = _tryInt(msg['raw']);
      if (pin != null && raw != null && adcRegisters.containsKey(pin)) {
        adcRegisters[pin] = clampAdc(raw);
      }
    } else {
      // Batch PIN_FRAME from Chrome Sensor Bench
      final List<int>? r = _parseIntList(msg['zmpt_r']);
      final List<int>? y = _parseIntList(msg['zmpt_y']);
      final List<int>? b = _parseIntList(msg['zmpt_b']);
      if (r != null && y != null && b != null) {
        _zmptBufR = r;
        _zmptBufY = y;
        _zmptBufB = b;
        if (r.isNotEmpty) adcRegisters[1] = r.first;
        if (y.isNotEmpty) adcRegisters[2] = y.first;
        if (b.isNotEmpty) adcRegisters[3] = b.first;
        final Stopwatch sw = Stopwatch()..start();
        latestZmpt = processZmptRawBuffer(_zmptBufR, _zmptBufY, _zmptBufB);
        sw.stop();
        core1LoopUs = (195 + sw.elapsedMicroseconds).clamp(160, 480);
      }

      final Object? adcMap = msg['adc'];
      if (adcMap is Map) {
        adcMap.forEach((Object? k, Object? v) {
          final int? pin = _tryInt(k);
          final int? raw = _tryInt(v);
          if (pin != null && raw != null && adcRegisters.containsKey(pin)) {
            adcRegisters[pin] = clampAdc(raw);
          }
        });
      }

      final Object? ntcMap = msg['ntc_adc'];
      if (ntcMap is Map) {
        ntcMap.forEach((Object? k, Object? v) {
          final String key = k.toString();
          final int? raw = _tryInt(v);
          if (raw != null && ntcAdcRegisters.containsKey(key)) {
            ntcAdcRegisters[key] = clampAdc(raw);
          }
        });
        adcRegisters[6] = ntcAdcRegisters[maxTempComponentId] ?? tempCToNtcAdc(32.0);
      }

      final Object? gpioMap = msg['gpio'];
      if (gpioMap is Map) {
        gpioMap.forEach((Object? k, Object? v) {
          final int? pin = _tryInt(k);
          if (pin != null && gpioInputRegisters.containsKey(pin)) {
            gpioInputRegisters[pin] = v == 1 || v == true;
          }
        });
      }
    }

    if (!estopButtonHigh && !emergencyActive) {
      triggerEmergencyStop(source: 'GPIO18_HW_ESTOP');
    }

    _evaluateImmediateSafety();
    latestTelemetry = _buildTelemetryPacket();
    onWireOutputSync?.call(buildWireOutputSnapshot());
    notifyListeners();
  }

  Map<String, dynamic> buildWireOutputSnapshot() => <String, dynamic>{
        'type': 'ESP32_PIN_STATE',
        'module': moduleName,
        'serial': serialNumber,
        'mac': efuseMac,
        'is_motor_running': isMotorRunning,
        'safety_lock': safetyLock,
        'emergency_active': emergencyActive,
        'gpio_out': <String, int>{
          '21': gpioOutputRegisters[21] == true ? 1 : 0,
          '38': gpioOutputRegisters[38] == true ? 1 : 0,
          '48': gpioOutputRegisters[48] == true ? 1 : 0,
        },
        'vr_ll': latestZmpt.vrLL,
        'vy_ll': latestZmpt.vyLL,
        'vb_ll': latestZmpt.vbLL,
        'seq_factor': latestZmpt.sequenceFactor,
        'amps': currentAmps,
        'pressure_psi': pressurePsi,
        'max_temp_c': maxPanelTemp,
      };

  void _syncOutputPins() {
    gpioOutputRegisters[21] = isMotorRunning;
    gpioOutputRegisters[38] = safetyLock;
    final int muxIdx = _tickCount % kNtcChannels.length;
    gpioOutputRegisters[39] = (muxIdx & 1) != 0;
    gpioOutputRegisters[40] = (muxIdx & 2) != 0;
    gpioOutputRegisters[41] = (muxIdx & 4) != 0;
    gpioOutputRegisters[42] = (muxIdx & 8) != 0;
  }

  void _evaluateImmediateSafety() {
    if (lidScrewTampered) {
      _tripCritical('LID SCREW TAMPER', 'GPIO8-11 cover limit switch opened!');
    } else if (meshTampered) {
      _tripCritical('COPPER MESH CUT', 'GPIO12 enclosure security mesh severed!');
    } else if (!cableIntact) {
      _tripCritical('SUBMERSIBLE CABLE CUT', 'GPIO13 motor cable continuity broken!');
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
    _syncOutputPins();
  }

  void _runOneSecondCoreTick() {
    _tickCount++;
    core0LoopUs = 72 + (radioClientCount * 14) + (wireClientCount * 10);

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
        lastBootReason = 'TG0WDT_SYS_RESET';
        _commitNvs('ota_rollback');
        addLog(LogCategory.safety, 'error', 'Watchdog rollback -> $activePartition');
      }
    } else if (otaRunning) {
      if (batteryPercent < 30) {
        otaRunning = false;
        otaStatus = 'POSTPONED_LOW_BATT';
        addLog(LogCategory.safety, 'warn', 'OTA postponed: VBAT $batteryPercent% < 30%');
      } else if (otaChunksReceived < otaTotalChunks) {
        otaChunksReceived++;
        otaStatus = 'FLASHING ${(otaChunksReceived * 100 ~/ otaTotalChunks)}%';
        if (otaChunksReceived == otaTotalChunks) {
          otaRunning = false;
          activePartition = activePartition == 'ota_0' ? 'ota_1' : 'ota_0';
          otaLockRemainingSec = 15 * 60;
          if (injectBootFailure) {
            otaStatus = 'VERIFYING_NEW_BOOT';
            rollbackRemainingSec = otaRollbackDurationSec;
            addLog(LogCategory.safety, 'warn', 'Boot verify armed (30s rollback)');
          } else {
            otaStatus = 'ACTIVE_VERIFIED';
            _commitNvs('ota_commit');
          }
        }
      }
    }

    _evaluateImmediateSafety();

    final bool gridOk = latestZmpt.isGridHealthy &&
        latestZmpt.isPhaseHealthy &&
        !latestZmpt.reverseSequence;
    if (!gridOk) {
      if (isMotorRunning) {
        final String reason =
            latestZmpt.reverseSequence ? 'REVERSE_SEQUENCE' : latestZmpt.voltageFaultType;
        stopMotor(reason: reason);
        _tripSemiCritical(
          latestZmpt.reverseSequence ? 'REVERSE PHASE SEQUENCE' : latestZmpt.voltageFaultType,
          latestZmpt.reverseSequence
              ? 'SeqFactor ${latestZmpt.sequenceFactor} (R-B-Y inverted)'
              : latestZmpt.voltageWarningText,
        );
      }
      recoveryCountdown = 0;
    } else {
      if (!_prevGridHealthy && autoMode && !isMotorRunning && !safetyLock && !emergencyActive) {
        recoveryCountdown = recoveryDurationSec;
        addLog(LogCategory.zmpt, 'info', 'Grid healthy -> 25s auto-recovery timer started');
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
      final double avgLL = (latestZmpt.vrLL + latestZmpt.vyLL + latestZmpt.vbLL) / 3.0;
      final double kw = (kSqrt3 * avgLL * currentAmps * 0.94) / 1000.0;
      totalKwh += kw / 3600.0;

      if (!isolator) {
        stopMotor(reason: 'ISOLATOR_TRIP');
        _tripSemiCritical('ISOLATOR TRIP', 'GPIO14 isolator opened while running.');
      } else if (!fuseR || !fuseY || !fuseB) {
        stopMotor(reason: 'FUSE_BREAK');
        _tripSemiCritical('FUSE BREAK', 'GPIO15-17 phase fuse opened while running.');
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
          _tripSemiCritical('HIGH PRESSURE TRIP', '${pressurePsi.toStringAsFixed(1)} PSI > $maxPsi PSI');
        } else if (bypassRemainingSec > 0) {
          bypassRemainingSec--;
        } else if (pressurePsi <= minPsi) {
          pressureTripType = 'LOW_PRESSURE';
          stopMotor(reason: 'LOW_PRESSURE');
          _tripSemiCritical('LOW PRESSURE TRIP', '${pressurePsi.toStringAsFixed(1)} PSI <= $minPsi PSI');
        }
      }
    }

    _syncOutputPins();
    latestTelemetry = _buildTelemetryPacket();
    onRadioBroadcast?.call(latestTelemetry);
    onWireOutputSync?.call(buildWireOutputSnapshot());
    notifyListeners();
  }

  bool tryStartMotor({String source = 'APP_REMOTE'}) {
    if (isMotorRunning) return true;
    if (safetyLock) {
      addLog(LogCategory.safety, 'error', 'START blocked ($source): Safety Lock active');
      return false;
    }
    if (emergencyActive) {
      addLog(LogCategory.safety, 'error', 'START blocked ($source): E-Stop ${emergencyTimer}s');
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
      _tripSemiCritical('HIGH PRESSURE BLOCK', 'Pre-start ${pressurePsi.toStringAsFixed(1)} > $maxPsi PSI');
      return false;
    }

    isMotorRunning = true;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    bypassRemainingSec = pressureProtectionEnabled ? (bypassMinutes * 60) : 0;
    _syncOutputPins();
    addLog(LogCategory.safety, 'ok', 'GPIO21 RELAY HIGH ($source) | bypass=${bypassRemainingSec}s');
    _emitNow();
    return true;
  }

  void stopMotor({String reason = 'APP_REMOTE'}) {
    if (!isMotorRunning) return;
    isMotorRunning = false;
    bypassRemainingSec = 0;
    _syncOutputPins();
    addLog(LogCategory.safety, 'info', 'GPIO21 RELAY LOW ($reason)');
    _emitNow();
  }

  void triggerEmergencyStop({String source = 'E_STOP'}) {
    stopMotor(reason: source);
    emergencyActive = true;
    emergencyTimer = estopCooldownSec;
    addLog(LogCategory.safety, 'error', 'E-STOP latched ($source, 5-min cooldown)');
    _emitNow();
  }

  void repairAllPhysicalFaults() {
    for (final int p in gpioInputRegisters.keys) {
      gpioInputRegisters[p] = true;
    }
    for (final NtcChannelDef ch in kNtcChannels) {
      ntcAdcRegisters[ch.id] = tempCToNtcAdc(ch.id == 'motherboard' ? 34.0 : 32.0);
    }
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
    _syncOutputPins();
    addLog(LogCategory.safety, 'ok', 'Physical faults cleared & Safety Lock reset');
    _emitNow();
  }

  void handleRadioCommand(Map<String, dynamic> msg) {
    final String? seqRaw = msg['seq_id']?.toString();
    if (seqRaw != null && seqRaw.isNotEmpty) {
      if (executedSeqIds.contains(seqRaw)) {
        addLog(LogCategory.radio, 'warn', 'Replay ignored: seq_id=$seqRaw');
        return;
      }
      executedSeqIds.add(seqRaw);
      if (executedSeqIds.length > _seqRingCapacity) executedSeqIds.removeAt(0);
    }

    final String action = (msg['action'] ?? msg['cmd'] ?? '').toString().toUpperCase();
    addLog(LogCategory.radio, 'info', 'RX RADIO CMD: $action');

    if (action == 'START' || action == 'START_MOTOR') {
      tryStartMotor(source: 'NEXMOTOR_APP');
    } else if (action == 'STOP' || action == 'STOP_MOTOR') {
      stopMotor(reason: 'NEXMOTOR_APP');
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
        final double v = (msg['min_psi'] as num).toDouble().clamp(0.0, 150.0);
        if (v != minPsi) { minPsi = v; changed = true; }
      }
      if (msg['max_psi'] is num) {
        final double v = (msg['max_psi'] as num).toDouble().clamp(0.0, 150.0);
        if (v != maxPsi) { maxPsi = v; changed = true; }
      }
      if (msg['bypass_minutes'] is num) {
        final int v = (msg['bypass_minutes'] as num).toInt().clamp(5, 30);
        if (v != bypassMinutes) { bypassMinutes = v; changed = true; }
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
      addLog(LogCategory.safety, 'ok', 'Critical siren ACKed (Safety Lock stays latched)');
    } else if (action == 'ACK_SEMI_CRITICAL') {
      semiAlarmAcked = true;
      pressureTripType = 'NORMAL';
      if (voltageFaultType == 'OVERLOAD' || voltageFaultType == 'DRY_RUN') {
        voltageFaultType = 'NORMAL';
        voltageWarningText = '';
      }
      addLog(LogCategory.safety, 'ok', 'Semi-critical alarm ACKed');
    }
    _emitNow();
  }

  void _tripCritical(String title, String body) {
    stopMotor(reason: title);
    safetyLock = true;
    _syncOutputPins();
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
    onRadioBroadcast?.call(pkt);
    onWireOutputSync?.call(buildWireOutputSnapshot());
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
    onRadioBroadcast?.call(pkt);
    onWireOutputSync?.call(buildWireOutputSnapshot());
    notifyListeners();
  }

  void _emitNow() {
    latestTelemetry = _buildTelemetryPacket();
    onRadioBroadcast?.call(latestTelemetry);
    onWireOutputSync?.call(buildWireOutputSnapshot());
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
      'serial_number': serialNumber,
      'mac_address': efuseMac,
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
    lastBootReason = 'SW_CPU_RESET';
    _syncOutputPins();
    _emitBootBanner();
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
    lastBootReason = 'NVS_FACTORY_WIPE';
    repairAllPhysicalFaults();
    addLog(LogCategory.nvs, 'warn', 'NVS flash erased -> UNPROVISIONED');
    _emitNow();
  }

  void setRadioState({bool? running, String? ip, int? clients}) {
    if (running != null) radioServerRunning = running;
    if (ip != null) localIp = ip;
    if (clients != null) {
      radioClientCount = clients;
      if (clients > 0 && !paired) {
        paired = true;
        _commitNvs('first_radio_pair');
      }
    }
    notifyListeners();
  }

  void setWireState({bool? running, int? clients}) {
    if (running != null) wireServerRunning = running;
    if (clients != null) wireClientCount = clients;
    notifyListeners();
  }

  void setRadioMode(RadioTargetMode mode) {
    radioMode = mode;
    addLog(LogCategory.radio, 'info', 'BLE role -> ${mode.name} (Phase 2 native)');
    notifyListeners();
  }

  void startOrResumeOta() {
    if (batteryPercent < 30) {
      otaStatus = 'POSTPONED_LOW_BATT';
      addLog(LogCategory.safety, 'warn', 'OTA blocked: VBAT $batteryPercent% < 30%');
      notifyListeners();
      return;
    }
    if (otaChunksReceived >= otaTotalChunks) otaChunksReceived = 0;
    otaRunning = true;
    otaStatus = 'FLASHING';
    notifyListeners();
  }

  void pauseOta() {
    otaRunning = false;
    otaStatus = 'PAUSED (${otaChunksReceived * 100 ~/ otaTotalChunks}%)';
    notifyListeners();
  }

  void commitRuntimeCountersToNvs() {
    _commitNvs('runtime_counters');
    notifyListeners();
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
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
    if (logs.length > maxLogs) logs.removeRange(maxLogs, logs.length);
  }

  void _loadNvs() {
    final String? raw = _prefs?.getString(_nvsPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final Object? d = jsonDecode(raw);
      if (d is! Map) return;
      minPsi = _asDouble(d['min_psi'], minPsi).clamp(0.0, 150.0);
      maxPsi = _asDouble(d['max_psi'], maxPsi).clamp(0.0, 150.0);
      bypassMinutes = _asInt(d['bypass_minutes'], bypassMinutes).clamp(5, 30);
      pressureProtectionEnabled = _asBool(d['pressure_protection_enabled'], pressureProtectionEnabled);
      autoMode = _asBool(d['auto_mode'], autoMode);
      securityPin = d['security_pin']?.toString() ?? securityPin;
      totalKwh = _asDouble(d['total_kwh'], totalKwh);
      totalRunSeconds = _asInt(d['total_run_seconds'], totalRunSeconds);
      paired = _asBool(d['paired'], paired);
      activePartition = d['active_partition']?.toString() ?? activePartition;
      otaStatus = d['ota_status']?.toString() ?? otaStatus;
      nvsWriteCount = _asInt(d['nvs_write_count'], 0);
    } catch (_) {}
  }

  void _commitNvs(String reason) {
    nvsWriteCount++;
    _prefs?.setString(
      _nvsPrefsKey,
      jsonEncode(<String, Object>{...nvsSnapshot, 'nvs_write_count': nvsWriteCount}),
    );
    addLog(LogCategory.nvs, 'ok', 'NVS write #$nvsWriteCount ($reason)');
  }

  void triggerRefresh() => notifyListeners();

  List<int>? _parseIntList(Object? v) {
    if (v is! List) return null;
    final List<int> out = <int>[];
    for (final Object? item in v) {
      final int? n = _tryInt(item);
      if (n != null) out.add(clampAdc(n));
    }
    return out;
  }

  int? _tryInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.round();
    return int.tryParse(v?.toString() ?? '');
  }

  double _asDouble(Object? v, double fb) =>
      v is num ? v.toDouble() : (double.tryParse(v?.toString() ?? '') ?? fb);

  int _asInt(Object? v, int fb) =>
      v is num ? v.toInt() : (int.tryParse(v?.toString() ?? '') ?? fb);

  bool _asBool(Object? v, bool fb) => v is bool ? v : fb;
}

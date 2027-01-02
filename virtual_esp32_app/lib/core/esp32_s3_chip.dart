import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'signal_dsp.dart';

enum LogCategory { boot, safety, zmpt, wire, modem4g, radio, nvs, schedule }
enum RadioTargetMode { bleA001, loraA002 }
enum CommLinkMode { offlineLocal, online4g }
enum MotorRunSource { none, manual, auto, motorSchedule, dailyWindow }

class SerialLogEntry {
  const SerialLogEntry({
    required this.id, required this.timestamp, required this.category,
    required this.severity, required this.message,
  });
  final int id;
  final String timestamp, severity, message;
  final LogCategory category;
}

class NtcChannelDef {
  const NtcChannelDef(this.id, this.shortLabel, this.payloadKey);
  final String id, shortLabel, payloadKey;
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

class Esp32S3Chip extends ChangeNotifier {
  static const String moduleName = 'ESP32-S3-WROOM-1-N16R8';
  static const String chipSilicon = 'ESP32-S3 (QFN56) rev v0.2';
  static const String serialNumber = 'NX32S3-N16R8-8842A9';
  static const String efuseMac = '48:27:E2:88:42:1C';
  static const String hardwareId = 'ESP32-NEX-8842';
  static const String firmwareVersion = 'v2.1.0-N16R8-HIL';
  static const String flashSpec = '16 MB Quad SPI (80 MHz)';
  static const String psramSpec = '8 MB Octal OPI PSRAM (80 MHz)';
  static const String _nvsPrefsKey = 'esp32_s3_n16r8_nvs_v3';
  static const int _seqRingCapacity = 16;
  static const int maxLogs = 260;

  SharedPreferences? _prefs;
  Timer? _tickTimer;
  bool _disposed = false;

  // ==================== USER-CONFIGURABLE NVS SETTINGS ====================
  double minPsi = 15.0;
  double maxPsi = 100.0;
  int bypassMinutes = 5;
  bool pressureProtectionEnabled = true;
  bool autoMode = false; // Rocker Switch
  String securityPin = '1234';

  // ==================== ADMIN-CONFIGURABLE NVS SETTINGS ====================
  String adminPin = '9999';
  double adminOverloadAmps = 10.0;
  double adminDryRunAmps = 7.0;
  double adminUnderVoltLL = 340.0;
  double adminOverVoltLL = 460.0;
  double adminUnbalanceWarnPct = 6.0;
  double adminThermalWarnC = 50.0;
  double adminThermalSemiC = 60.0;
  double adminThermalCriticalC = 75.0;
  double adminThermalCriticalRate = 5.0; // degC/min >= 55C
  int adminStabilityDurationSec = 25;
  int adminEstopCooldownSec = 300;
  bool adminMaintenanceMode = false;

  // ==================== PERSISTENT RUNTIME & SCHEDULES (NVS) ====================
  double totalKwh = 0.0;
  int totalRunSeconds = 0;
  bool paired = false;
  String activePartition = 'ota_0';
  String otaStatus = 'IDLE';
  int nvsWriteCount = 0;
  int estopUnlockEpochMs = 0;

  // Motor Schedule (Countdown Timer: pauses on grid cut, resumes after 25s check)
  bool motorScheduleActive = false;
  int motorScheduleRemainingSec = 0;
  int motorScheduleTotalSec = 0;

  // Daily Window (Fixed end-time by default; optional confirmed extend up to 12h)
  bool dailyWindowEnabled = false;
  int dailyStartMin = 360; // 06:00
  int dailyEndMin = 480;   // 08:00
  bool dailyExtendEnabled = false;
  int dailyMissedSecToday = 0;
  int dailyRunSecToday = 0;
  int _dailyTrackedDay = -1;
  int _clockOffsetSec = 0;

  // ==================== RAW HARDWARE PIN REGISTERS ====================
  final Map<int, int> adcRegisters = <int, int>{
    1: kAdcMid, 2: kAdcMid, 3: kAdcMid, 4: 0, 5: 0,
    6: tempCToNtcAdc(32.0), 7: battVoltageToAdc(3.32),
  };
  final Map<int, bool> gpioInputRegisters = <int, bool>{
    8: true, 9: true, 10: true, 11: true, 12: true, 13: true,
    14: true, 15: true, 16: true, 17: true, 18: true,
  };
  final Map<int, bool> gpioOutputRegisters = <int, bool>{
    21: false, 38: false, 39: false, 40: false, 41: false, 42: false, 48: true,
  };

  List<int> _zmptBufR = List<int>.filled(kSamplesPerCycle, kAdcMid);
  List<int> _zmptBufY = List<int>.filled(kSamplesPerCycle, kAdcMid);
  List<int> _zmptBufB = List<int>.filled(kSamplesPerCycle, kAdcMid);
  final Map<String, int> ntcAdcRegisters = <String, int>{};
  final Map<String, List<double>> _ntcHistory = <String, List<double>>{};
  double maxThermalRiseRateCPerMin = 0.0;

  // ==================== CORE SAFETY & RUNTIME STATE ====================
  bool isMotorRunning = false;
  MotorRunSource runSource = MotorRunSource.none;
  bool safetyLock = false;
  bool autoRestartBlocked = false; // Blocks auto-restart after motor/thermal/pressure faults
  bool overheatTripped = false;
  String overheatComponent = '';
  bool emergencyActive = false;
  int emergencyTimer = 0;
  int stabilityCountdown = 25; // Mandatory 25s grid/isolator/fuse stability check
  int bypassRemainingSec = 0;
  String pressureTripType = 'NORMAL';
  String voltageFaultType = 'NORMAL';
  String voltageWarningText = '';
  String lastInfoNotification = '';
  String criticalIncidentId = '';
  String criticalAlarmId = '';
  bool criticalAlarmAcked = false;
  String semiIncidentId = '';
  String semiAlarmId = '';
  bool semiAlarmAcked = false;
  final List<String> ackedIncidentIds = <String>[];
  bool _prevSupplyHealthy = false;
  bool _prevGridOff = false;
  String _lastTripKey = '';
  String _lastCriticalTripKey = '';
  String _lastSemiTripKey = '';
  int _incidentCounter = 1;
  final List<String> executedSeqIds = <String>[];

  // ==================== 4G MODEM (PORT 8083) & AUTO-FAILOVER ====================
  CommLinkMode commLinkMode = CommLinkMode.offlineLocal;
  bool modemServerRunning = false;
  int modemClientCount = 0;
  bool modemPowerOn = false;
  bool modemOnline = false;
  String modemImei = '';
  String modemOperator = '';
  int modemCsq = 0;
  int modemRssiDbm = -113;
  bool modemGpsFix = false;
  double modemLat = 0.0;
  double modemLon = 0.0;
  int modemSats = 0;
  DateTime? _lastModemSeen;
  int modemMqttTxCount = 0;

  // Radio (Port 8081) & Virtual Wire (Port 8082)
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
  bool otaRunning = false;
  bool injectBootFailure = false;
  int rollbackRemainingSec = 0;
  String lastBootReason = 'POWERON_RESET';

  late ZmptDspResult latestZmpt;
  Map<String, dynamic> latestTelemetry = <String, dynamic>{};
  int core0LoopUs = 84;
  int core1LoopUs = 212;
  int _tickCount = 0;
  int _dryRunDebounceTicks = 0;

  final List<SerialLogEntry> logs = <SerialLogEntry>[];
  int _logSeq = 1;

  void Function(Map<String, dynamic> payload)? onRadioBroadcast;
  void Function(Map<String, dynamic> outputState)? onWireOutputSync;
  void Function(Map<String, dynamic> mqttPacket)? onModemMqttPublish;
  void Function(Map<String, dynamic> payload)? onBleBroadcast;
  int bleClientCount = 0;

  DateTime _lastCloudTxAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastSentMask = -1;
  int _lastSentFault = -1;
  int _lastSentAck = -1;
  String _lastSentSb = '';
  int _lastSentVr = -999, _lastSentVy = -999, _lastSentVb = -999;
  double _lastSentAmps = -999.0;
  double _lastSentPsi = -999.0;
  double _lastSentTemp = -999.0;
  double _lastSentLat = 0.0;
  double _lastSentLon = 0.0;

  void setBleClientCount(int count) {
    bleClientCount = count;
    if (count > 0 && !paired) { paired = true; _commitNvs('first_ble_pair'); }
    notifyListeners();
  }

  Esp32S3Chip() {
    for (final NtcChannelDef ch in kNtcChannels) {
      final double baseT = ch.id == 'motherboard' ? 34.0 : 32.0;
      ntcAdcRegisters[ch.id] = tempCToNtcAdc(baseT);
      _ntcHistory[ch.id] = <double>[baseT];
    }
    latestZmpt = _runZmptDsp();
    latestTelemetry = _buildTelemetryPacket();
    _emitBootBanner();
  }

  void _emitBootBanner() {
    addLog(LogCategory.boot, 'info', 'ESP-ROM:esp32s3-20210327 | rst:0x1 ($lastBootReason)');
    addLog(LogCategory.boot, 'ok', '$moduleName | 240MHz Dual-Core | $firmwareVersion');
    addLog(LogCategory.boot, 'ok', 'Flash: $flashSpec | PSRAM: $psramSpec');
    addLog(LogCategory.boot, 'info', 'eFuse MAC: $efuseMac | S/N: $serialNumber');
    addLog(LogCategory.safety, 'info', 'Mandatory ${adminStabilityDurationSec}s grid stability guard armed');
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    _loadNvs();
    _restoreEstopFromNvs();
    latestTelemetry = _buildTelemetryPacket();
    addLog(LogCategory.nvs, 'ok', 'NVS mounted (paired=$paired, part=$activePartition, writes=$nvsWriteCount)');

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

  DateTime get chipNow => DateTime.now().add(Duration(seconds: _clockOffsetSec));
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
  bool get allFusesHealthy => fuseR && fuseY && fuseB;
  bool get isSupplyHealthy =>
      latestZmpt.isGridHealthy &&
      latestZmpt.isPhaseHealthy &&
      !latestZmpt.reverseSequence &&
      isolator &&
      allFusesHealthy;

  bool get autoLockedBySchedule => motorScheduleActive || dailyWindowEnabled;
  double get batteryVoltage => battAdcToVoltage(adcRegisters[7] ?? battVoltageToAdc(3.32));
  int get batteryPercent => lifepo4VoltageToPercent(batteryVoltage);
  double get currentAmps => double.parse(ctAdcToAmps(adcRegisters[4] ?? 0).toStringAsFixed(2));
  double get pressurePsi => double.parse(pressureAdcToPsi(adcRegisters[5] ?? 0).toStringAsFixed(1));

  double tempCForChannel(String id) {
    final int adc = ntcAdcRegisters[id] ?? tempCToNtcAdc(32.0);
    return double.parse(ntcAdcToTempC(adc).toStringAsFixed(1));
  }

  String get maxTempComponentId {
    String maxId = kNtcChannels.first.id;
    double maxVal = -100.0;
    for (final NtcChannelDef ch in kNtcChannels) {
      final double t = tempCForChannel(ch.id);
      if (t > maxVal) { maxVal = t; maxId = ch.id; }
    }
    return maxId;
  }

  double get maxPanelTemp => tempCForChannel(maxTempComponentId);

  ZmptDspResult _runZmptDsp() => processZmptRawBuffer(
        _zmptBufR, _zmptBufY, _zmptBufB,
        underVoltLL: adminUnderVoltLL,
        overVoltLL: adminOverVoltLL,
        unbalanceWarnPct: adminUnbalanceWarnPct,
      );

  Map<String, double> get sramBreakdownKb {
    final double commsKb = 34.0 + (radioClientCount * 6.0) + (wireClientCount * 4.5) + (modemClientCount * 5.0);
    final double coreStackKb = 104.2 + (otaRunning ? 28.0 : 0.0);
    final double used = 18.2 + commsKb + coreStackKb;
    return <String, double>{
      'waveform': 18.2,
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
        'admin_overload_amps': adminOverloadAmps,
        'admin_dry_run_amps': adminDryRunAmps,
        'admin_volt_band': '${adminUnderVoltLL.toInt()}-${adminOverVoltLL.toInt()}V',
        'admin_temp_crit': '${adminThermalCriticalC.toInt()}C / ${adminThermalCriticalRate}C/m',
        'admin_stability_sec': adminStabilityDurationSec,
        'admin_maintenance': adminMaintenanceMode,
        'total_kwh': double.parse(totalKwh.toStringAsFixed(3)),
        'total_run_seconds': totalRunSeconds,
        'paired': paired,
        'active_partition': activePartition,
        'ota_status': otaStatus,
      };

  // ==================== PORT 8082: RAW SENSOR WIRE INGEST ====================
  void ingestVirtualWireFrame(Map<String, dynamic> msg) {
    wirePacketsRx++;
    final String cmd = (msg['cmd'] ?? 'PIN_FRAME').toString().toUpperCase();
    if (cmd == 'REPAIR_ALL') {
      repairAllPhysicalFaults();
      return;
    }

    final List<int>? r = _parseIntList(msg['zmpt_r']);
    final List<int>? y = _parseIntList(msg['zmpt_y']);
    final List<int>? b = _parseIntList(msg['zmpt_b']);
    if (r != null && y != null && b != null) {
      _zmptBufR = r; _zmptBufY = y; _zmptBufB = b;
      if (r.isNotEmpty) adcRegisters[1] = r.first;
      if (y.isNotEmpty) adcRegisters[2] = y.first;
      if (b.isNotEmpty) adcRegisters[3] = b.first;
      final Stopwatch sw = Stopwatch()..start();
      latestZmpt = _runZmptDsp();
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

    if (!estopButtonHigh && !emergencyActive) {
      triggerEmergencyStop(source: 'GPIO18_HW_ESTOP');
    }

    _evaluateImmediateSafety();
    latestTelemetry = _buildTelemetryPacket();
    onWireOutputSync?.call(buildWireOutputSnapshot());
    notifyListeners();
  }

  // ==================== PORT 8083: 4G MODEM UART1 INGEST ====================
  void ingestModemFrame(Map<String, dynamic> msg) {
    final String cmd = (msg['cmd'] ?? '').toString().toUpperCase();
    if (cmd == 'MODEM_STATUS') {
      _lastModemSeen = DateTime.now();
      modemPowerOn = msg['power_on'] == true;
      modemOnline = msg['online'] == true && modemPowerOn;
      modemImei = (msg['imei'] ?? modemImei).toString();
      modemOperator = (msg['operator'] ?? modemOperator).toString();
      modemCsq = _tryInt(msg['csq']) ?? modemCsq;
      modemRssiDbm = _tryInt(msg['rssi_dbm']) ?? modemRssiDbm;
      modemGpsFix = msg['gps_fix'] == true;
      modemLat = _asDouble(msg['lat'], modemLat);
      modemLon = _asDouble(msg['lon'], modemLon);
      modemSats = _tryInt(msg['sats']) ?? modemSats;
      _evaluateCommFailover();
      notifyListeners();
      return;
    }
    // Remote command forwarded from Cloud Backend via 4G Modem
    handleControlCommand(msg, origin: 'CLOUD_4G');
  }

  void _evaluateCommFailover() {
    final bool fresh = _lastModemSeen != null &&
        DateTime.now().difference(_lastModemSeen!).inSeconds <= 4;
    final bool linkUp = modemClientCount > 0 && modemPowerOn && modemOnline && fresh;
    final CommLinkMode nextMode = linkUp ? CommLinkMode.online4g : CommLinkMode.offlineLocal;
    if (nextMode != commLinkMode) {
      commLinkMode = nextMode;
      final String info = nextMode == CommLinkMode.online4g
          ? 'FAILOVER -> ONLINE_4G ($modemOperator CSQ:$modemCsq)'
          : 'FAILOVER -> OFFLINE_LOCAL (Wi-Fi Port 8081 / BLE Direct)';
      _emitInfoNotification(info);
      addLog(LogCategory.modem4g, nextMode == CommLinkMode.online4g ? 'ok' : 'warn', info);
    }
  }

  Map<String, dynamic> buildWireOutputSnapshot() => <String, dynamic>{
        'type': 'ESP32_PIN_STATE',
        'module': moduleName,
        'serial': serialNumber,
        'mac': efuseMac,
        'comm_mode': commLinkMode == CommLinkMode.online4g ? 'ONLINE_4G' : 'OFFLINE_LOCAL',
        'is_motor_running': isMotorRunning,
        'run_source': runSource.name,
        'safety_lock': safetyLock,
        'emergency_active': emergencyActive,
        'stability_countdown': stabilityCountdown,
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
    gpioOutputRegisters[38] = safetyLock || emergencyActive;
    final int muxIdx = _tickCount % kNtcChannels.length;
    gpioOutputRegisters[39] = (muxIdx & 1) != 0;
    gpioOutputRegisters[40] = (muxIdx & 2) != 0;
    gpioOutputRegisters[41] = (muxIdx & 4) != 0;
    gpioOutputRegisters[42] = (muxIdx & 8) != 0;
  }

  void _evaluateImmediateSafety() {
    if (!adminMaintenanceMode) {
      if (lidScrewTampered) {
        _tripCritical('LID_TAMPER', 'GPIO8-11 cover limit switch opened!');
      } else if (meshTampered) {
        _tripCritical('MESH_TAMPER', 'GPIO12 motherboard security mesh severed!');
      } else if (!cableIntact) {
        _tripCritical('CABLE_CUT', 'GPIO13 motor cable loop broken!');
      }
    }

    final String hottestId = maxTempComponentId;
    final double hottestC = tempCForChannel(hottestId);
    if (hottestC > adminThermalCriticalC && !overheatTripped) {
      overheatTripped = true;
      overheatComponent = hottestId;
      _tripCritical(
        'OVERHEAT_CRITICAL',
        '${hottestId.toUpperCase()} reached ${hottestC.toStringAsFixed(1)}C (>${adminThermalCriticalC.toInt()}C)',
      );
    } else if (overheatTripped && hottestC <= (adminThermalCriticalC - 5.0)) {
      overheatTripped = false;
      overheatComponent = '';
    }
    final bool anyPhysicalCritical =
        (!adminMaintenanceMode && (lidScrewTampered || meshTampered || !cableIntact)) ||
        overheatTripped;
    // Keep criticalIncidentId alive if UNACKED even after physical fault clears, so App ACK button stays visible.
    // Clear lock & incident once physical fault is gone AND alarm was ACKed (or no incident pending).
    if (!anyPhysicalCritical && !emergencyActive) {
      if (criticalIncidentId.isEmpty || criticalAlarmAcked) {
        if (safetyLock || _lastCriticalTripKey.isNotEmpty || criticalAlarmAcked || criticalIncidentId.isNotEmpty) {
          safetyLock = false;
          criticalAlarmAcked = false;
          criticalIncidentId = '';
          criticalAlarmId = '';
          _lastCriticalTripKey = '';
          _commitNvs('critical_cleared');
        }
      } else if (safetyLock) {
        safetyLock = false;
      }
    }
    _syncOutputPins();
  }

  void _evaluateThermalRateOfRise() {
    double highestRate = 0.0;
    String fastestId = kNtcChannels.first.id;
    for (final NtcChannelDef ch in kNtcChannels) {
      final double cur = tempCForChannel(ch.id);
      final List<double> hist = _ntcHistory.putIfAbsent(ch.id, () => <double>[cur]);
      hist.add(cur);
      if (hist.length > 16) hist.removeAt(0);
      if (hist.length >= 6) {
        final double delta = cur - hist.first;
        final double dtMin = (hist.length - 1) / 60.0;
        final double rate = dtMin > 0 ? (delta / dtMin) : 0.0;
        if (rate > highestRate) {
          highestRate = rate;
          fastestId = ch.id;
        }
      }
    }
    maxThermalRiseRateCPerMin = double.parse(highestRate.toStringAsFixed(1));
    final double hottestC = tempCForChannel(fastestId);

    // Thermal Critical triggers strictly above adminThermalCriticalC (75C) inside _evaluateImmediateSafety().
  }

  void _runOneSecondCoreTick() {
    _tickCount++;
    core0LoopUs = 72 + (radioClientCount * 14) + (wireClientCount * 10) + (modemClientCount * 12);

    _evaluateCommFailover();

    // NVS-backed Emergency Stop countdown
    if (emergencyActive) {
      final int remMs = estopUnlockEpochMs - DateTime.now().millisecondsSinceEpoch;
      if (remMs <= 0) {
        emergencyActive = false;
        emergencyTimer = 0;
        estopUnlockEpochMs = 0;
        _commitNvs('estop_expired');
        _emitInfoNotification('E-Stop 5-min lock expired; controls unlocked');
        _emitNow();
      } else {
        emergencyTimer = (remMs / 1000).ceil();
      }
    }

    // OTA State
    if (rollbackRemainingSec > 0) {
      rollbackRemainingSec--;
      if (rollbackRemainingSec == 0) {
        activePartition = activePartition == 'ota_0' ? 'ota_1' : 'ota_0';
        otaStatus = 'UPDATE_FAILED (Rolled Back)';
        lastBootReason = 'TG0WDT_SYS_RESET';
        _commitNvs('ota_rollback');
      }
    } else if (otaRunning) {
      if (batteryPercent < 30) {
        otaRunning = false;
        otaStatus = 'POSTPONED_LOW_BATT';
        _emitInfoNotification('LiFePO4 battery $batteryPercent% < 30%: OTA postponed');
      } else if (otaChunksReceived < otaTotalChunks) {
        otaChunksReceived++;
        otaStatus = 'FLASHING ${(otaChunksReceived * 100 ~/ otaTotalChunks)}%';
        if (otaChunksReceived == otaTotalChunks) {
          otaRunning = false;
          activePartition = activePartition == 'ota_0' ? 'ota_1' : 'ota_0';
          if (injectBootFailure) {
            otaStatus = 'VERIFYING_NEW_BOOT';
            rollbackRemainingSec = 30;
          } else {
            otaStatus = 'ACTIVE_VERIFIED';
            _commitNvs('ota_commit');
          }
        }
      }
    }

    _evaluateImmediateSafety();
    _evaluateThermalRateOfRise();

    // Grid ON/OFF transition -> Normal Notification (suppressed if any Critical/Semi alarm active)
    final bool isGridOffNow = latestZmpt.voltageFaultType == 'GRID_OUTAGE' ||
        (latestZmpt.vrLn < 30 && latestZmpt.vyLn < 30 && latestZmpt.vbLn < 30);
    if (_tickCount > 1 && isGridOffNow != _prevGridOff) {
      if (isGridOffNow) {
        _emitNormalNotification('GRID_OFF', '3-phase grid power supply went OFF.');
      } else {
        _emitNormalNotification('GRID_ON', '3-phase grid power supply restored.');
      }
    }
    _prevGridOff = isGridOffNow;

    // 25-Second Mandatory Grid/Isolator/Fuse Stability Check
    final bool supplyOk = isSupplyHealthy;
    if (!supplyOk) {
      if (_prevSupplyHealthy) {
        _emitInfoNotification('Grid/Supply fault detected — stability guard armed (${adminStabilityDurationSec}s)');
      }
      stabilityCountdown = adminStabilityDurationSec;
      // Semi-Critical supply alarms fire STRICTLY when Motor was ON
      if (isMotorRunning) {
        String reason;
        if (isGridOffNow) {
          reason = 'GRID_OUTAGE';
        } else if (!isolator) {
          reason = 'ISOLATOR_OFF';
        } else if (!fuseR && latestZmpt.vrLn < 30) {
          reason = 'FUSE_R_BREAK';
        } else if (!fuseY && latestZmpt.vyLn < 30) {
          reason = 'FUSE_Y_BREAK';
        } else if (!fuseB && latestZmpt.vbLn < 30) {
          reason = 'FUSE_B_BREAK';
        } else if (!allFusesHealthy) {
          reason = 'PHASE_FAIL';
        } else if (latestZmpt.reverseSequence) {
          reason = 'REVERSE_SEQUENCE';
        } else {
          reason = latestZmpt.voltageFaultType;
        }
        stopMotor(reason: reason, suppressNormalNotif: true);
        if (reason == 'GRID_OUTAGE') {
          _emitInfoNotification('Grid power lost — motor safely paused');
        } else {
          _tripSemiCritical(
            reason,
            latestZmpt.voltageWarningText.isNotEmpty ? latestZmpt.voltageWarningText : 'Supply fault while motor running ($reason)',
          );
        }
      }
    } else {
      if (!_prevSupplyHealthy) {
        stabilityCountdown = adminStabilityDurationSec;
        _emitInfoNotification('Supply restored — ${adminStabilityDurationSec}s stability check started');
      }
      if (stabilityCountdown > 0) {
        stabilityCountdown--;
        if (stabilityCountdown == 0) {
          _emitInfoNotification('25s grid stability verified — controls ready');
        }
      }
    }
    _prevSupplyHealthy = supplyOk;

    // Schedule & Auto-Mode Execution (ONLY after 25s stability passes & no locks)
    _stepSchedulesAndAuto(supplyOk);

    // Running Motor Protection Checks (ONLY when grid supply is healthy)
    if (isMotorRunning && supplyOk) {
      totalRunSeconds++;
      final double avgLL = (latestZmpt.vrLL + latestZmpt.vyLL + latestZmpt.vbLL) / 3.0;
      final double kw = (kSqrt3 * avgLL * currentAmps * 0.94) / 1000.0;
      totalKwh += kw / 3600.0;

      if (currentAmps > adminOverloadAmps) {
        _dryRunDebounceTicks = 0;
        autoRestartBlocked = true;
        voltageFaultType = 'OVERLOAD';
        voltageWarningText = 'OVERLOAD TRIP (${currentAmps.toStringAsFixed(1)}A > ${adminOverloadAmps}A)';
        stopMotor(reason: 'OVERLOAD', suppressNormalNotif: true);
        _tripSemiCritical('OVERLOAD', voltageWarningText);
      } else if (currentAmps < adminDryRunAmps) {
        _dryRunDebounceTicks++;
        if (_dryRunDebounceTicks >= 2) {
          _dryRunDebounceTicks = 0;
          autoRestartBlocked = true;
          voltageFaultType = 'DRY_RUN';
          voltageWarningText = 'DRY RUN TRIP (${currentAmps.toStringAsFixed(1)}A < ${adminDryRunAmps}A)';
          stopMotor(reason: 'DRY_RUN', suppressNormalNotif: true);
          _tripSemiCritical('DRY_RUN', voltageWarningText);
        }
      } else {
        _dryRunDebounceTicks = 0;
        if (pressureProtectionEnabled) {
        if (pressurePsi > maxPsi) {
          autoRestartBlocked = true;
          pressureTripType = 'HIGH_PRESSURE';
          stopMotor(reason: 'HIGH_PRESSURE', suppressNormalNotif: true);
          _tripSemiCritical('HIGH_PRESSURE', '${pressurePsi.toStringAsFixed(1)} PSI > $maxPsi PSI');
        } else if (bypassRemainingSec > 0) {
          bypassRemainingSec--;
        } else if (pressurePsi <= minPsi) {
          autoRestartBlocked = true;
          pressureTripType = 'LOW_PRESSURE';
          stopMotor(reason: 'LOW_PRESSURE', suppressNormalNotif: true);
          _tripSemiCritical('LOW_PRESSURE', '${pressurePsi.toStringAsFixed(1)} PSI <= $minPsi PSI');
        }
        }
      }
    } else {
      _dryRunDebounceTicks = 0;
    }

    _syncOutputPins();
    final bool gpsMoved = modemGpsFix &&
        (modemLat != 0.0 || modemLon != 0.0) &&
        ((modemLat - _lastSentLat).abs() >= 0.0001 || (modemLon - _lastSentLon).abs() >= 0.0001);

    latestTelemetry = _buildTelemetryPacket(includeGps: gpsMoved);

    if (commLinkMode == CommLinkMode.online4g) {
      if (_shouldSendCloudTelemetry(latestTelemetry, forceGps: gpsMoved)) {
        modemMqttTxCount++;
        _markCloudTelemetrySent(latestTelemetry, sentGps: gpsMoved);
        onModemMqttPublish?.call(latestTelemetry);
      }
      if (bleClientCount > 0) {
        onBleBroadcast?.call(latestTelemetry);
      }
    } else {
      onRadioBroadcast?.call(latestTelemetry);
      onBleBroadcast?.call(latestTelemetry);
    }
    onWireOutputSync?.call(buildWireOutputSnapshot());
    notifyListeners();
  }

  void _stepSchedulesAndAuto(bool supplyOk) {
    final DateTime now = chipNow;
    if (supplyOk &&
        pressureTripType == 'NORMAL' &&
        voltageFaultType != 'OVERLOAD' &&
        voltageFaultType != 'DRY_RUN' &&
        (semiIncidentId.isEmpty || semiAlarmAcked) &&
        (_lastSemiTripKey.isNotEmpty || semiAlarmAcked || semiIncidentId.isNotEmpty)) {
      _lastSemiTripKey = '';
      semiIncidentId = '';
      semiAlarmId = '';
      semiAlarmAcked = false;
      _commitNvs('semi_cleared');
    }

    final int dayKey = now.year * 1000 + now.month * 32 + now.day;
    if (_dailyTrackedDay != dayKey) {
      _dailyTrackedDay = dayKey;
      dailyMissedSecToday = 0;
      dailyRunSecToday = 0;
      if (dailyWindowEnabled && motorScheduleTotalSec > 0) {
        motorScheduleRemainingSec = motorScheduleTotalSec;
      }
    }

    // 1. Daily Window Check (Runs within window up to daily duration quota)
    if (dailyWindowEnabled) {
      final int nowMin = now.hour * 60 + now.minute;
      final bool inBaseWindow = dailyStartMin < dailyEndMin
          ? (nowMin >= dailyStartMin && nowMin < dailyEndMin)
          : (nowMin >= dailyStartMin || nowMin < dailyEndMin);
      final int maxExtendMin = (dailyMissedSecToday ~/ 60).clamp(0, 12 * 60);
      final int extendedEndMin = (dailyEndMin + maxExtendMin) % (24 * 60);
      final bool inExtendedWindow = dailyExtendEnabled &&
          maxExtendMin > 0 &&
          !inBaseWindow &&
          (nowMin >= dailyEndMin && nowMin < extendedEndMin);
      final bool shouldRunDaily = inBaseWindow || inExtendedWindow;
      final bool quotaDone = motorScheduleTotalSec > 0 && motorScheduleRemainingSec <= 0;

      if (quotaDone) {
        if (isMotorRunning && runSource == MotorRunSource.dailyWindow) {
          stopMotor(reason: 'DAILY_QUOTA_COMPLETE', suppressNormalNotif: true);
          _emitNormalNotification('SCHEDULE_COMPLETED', 'Daily Window run quota completed.');
        }
      } else if (shouldRunDaily) {
        if (!supplyOk) {
          if (inBaseWindow && dailyMissedSecToday < 12 * 3600) dailyMissedSecToday++;
        } else if (stabilityCountdown == 0 && !safetyLock && !emergencyActive && !autoRestartBlocked) {
          if (!isMotorRunning) {
            tryStartMotor(source: MotorRunSource.dailyWindow);
          } else if (runSource == MotorRunSource.dailyWindow) {
            dailyRunSecToday++;
            if (motorScheduleRemainingSec > 0) {
              motorScheduleRemainingSec--;
            }
          }
        }
      } else if (isMotorRunning && runSource == MotorRunSource.dailyWindow) {
        stopMotor(reason: 'DAILY_WINDOW_END');
      }
      return;
    }

    // 2. Motor Countdown Schedule (Pauses on grid cut, resumes after 25s check)
    if (motorScheduleActive) {
      if (motorScheduleRemainingSec <= 0) {
        motorScheduleActive = false;
        motorScheduleTotalSec = 0;
        if (isMotorRunning && runSource == MotorRunSource.motorSchedule) {
          stopMotor(reason: 'SCHEDULE_COMPLETE', suppressNormalNotif: true);
        }
        _commitNvs('schedule_complete');
        _emitNormalNotification('SCHEDULE_COMPLETED', 'Scheduled motor run completed.');
        _emitNow();
      } else if (supplyOk && stabilityCountdown == 0 && !safetyLock && !emergencyActive && !autoRestartBlocked) {
        if (!isMotorRunning) {
          tryStartMotor(source: MotorRunSource.motorSchedule);
        } else if (runSource == MotorRunSource.motorSchedule) {
          motorScheduleRemainingSec--;
        }
      }
      return;
    }

    // 3. Rocker Switch (Auto Mode) — restarts after 25s check ONLY if not fault-blocked
    if (autoMode && supplyOk && stabilityCountdown == 0 && !isMotorRunning && !safetyLock && !emergencyActive && !autoRestartBlocked) {
      tryStartMotor(source: MotorRunSource.auto);
    }
  }

  bool tryStartMotor({MotorRunSource source = MotorRunSource.manual}) {
    if (isMotorRunning) return true;
    if (safetyLock) {
      addLog(LogCategory.safety, 'error', 'START blocked (${source.name}): Safety Lock active');
      return false;
    }
    if (emergencyActive) {
      addLog(LogCategory.safety, 'error', 'START blocked (${source.name}): E-Stop ${emergencyTimer}s');
      return false;
    }
    if (!isSupplyHealthy) {
      addLog(LogCategory.zmpt, 'warn', 'START blocked (${source.name}): Grid/Isolator/Fuse fault');
      return false;
    }
    if (stabilityCountdown > 0) {
      addLog(LogCategory.safety, 'warn', 'START blocked (${source.name}): 25s stability check (${stabilityCountdown}s left)');
      return false;
    }
    if (pressureProtectionEnabled && pressurePsi > maxPsi) {
      // Motor OFF: Safety Banner only — NEVER trigger Semi-Critical alarm!
      addLog(LogCategory.safety, 'warn', 'START blocked (${source.name}): High pressure ${pressurePsi.toStringAsFixed(1)} > $maxPsi PSI');
      return false;
    }

    isMotorRunning = true;
    runSource = source;
    autoRestartBlocked = false;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    bypassRemainingSec = pressureProtectionEnabled ? (bypassMinutes * 60) : 0;
    _syncOutputPins();
    addLog(LogCategory.safety, 'ok', 'GPIO21 RELAY HIGH (${source.name}) | bypass=${bypassRemainingSec}s');
    _emitNormalNotification('MOTOR_STARTED', 'Motor started (${source.name}).');
    return true;
  }

  void stopMotor({String reason = 'MANUAL', bool suppressNormalNotif = false}) {
    if (!isMotorRunning) return;
    isMotorRunning = false;
    runSource = MotorRunSource.none;
    bypassRemainingSec = 0;
    _syncOutputPins();
    addLog(LogCategory.safety, 'info', 'GPIO21 RELAY LOW ($reason)');
    if (suppressNormalNotif) {
      _emitNow();
    } else {
      _emitNormalNotification('MOTOR_STOPPED', 'Motor stopped ($reason).');
    }
  }

  void triggerEmergencyStop({String source = 'E_STOP'}) {
    final int estopSec = adminEstopCooldownSec > 0 ? adminEstopCooldownSec : 300;
    emergencyActive = true;
    emergencyTimer = estopSec;
    estopUnlockEpochMs = DateTime.now().millisecondsSinceEpoch + (estopSec * 1000);
    motorScheduleActive = false;
    motorScheduleRemainingSec = 0;
    motorScheduleTotalSec = 0;
    stopMotor(reason: source);
    _commitNvs('estop_latch');
    addLog(LogCategory.safety, 'error', 'E-STOP latched ($source, ${estopSec}s NVS lock)');
    _emitNow();
  }

  void repairAllPhysicalFaults() {
    for (final int p in gpioInputRegisters.keys) {
      gpioInputRegisters[p] = true;
    }
    for (final NtcChannelDef ch in kNtcChannels) {
      final double t = ch.id == 'motherboard' ? 34.0 : 32.0;
      ntcAdcRegisters[ch.id] = tempCToNtcAdc(t);
      _ntcHistory[ch.id] = <double>[t];
    }
    safetyLock = false;
    autoRestartBlocked = false;
    overheatTripped = false;
    overheatComponent = '';
    emergencyActive = false;
    emergencyTimer = 0;
    estopUnlockEpochMs = 0;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    criticalIncidentId = '';
    criticalAlarmId = '';
    criticalAlarmAcked = false;
    semiIncidentId = '';
    semiAlarmId = '';
    semiAlarmAcked = false;
    _lastTripKey = '';
    _lastCriticalTripKey = '';
    _lastSemiTripKey = '';
    _commitNvs('fault_repair');
    _syncOutputPins();
    addLog(LogCategory.safety, 'ok', 'Physical faults cleared & Safety Lock reset');
    _emitNow();
  }

  int _txSeq = 0;

  void handleControlCommand(Map<String, dynamic> msg, {String origin = 'NEXMOTOR_LOCAL'}) {
    final String? seqRaw = (msg['seq'] ?? msg['seq_id'])?.toString();
    if (seqRaw != null && seqRaw.isNotEmpty) {
      if (executedSeqIds.contains(seqRaw)) {
        addLog(LogCategory.radio, 'warn', 'Replay ignored: seq_id=$seqRaw');
        return;
      }
      executedSeqIds.add(seqRaw);
      if (executedSeqIds.length > _seqRingCapacity) executedSeqIds.removeAt(0);
    }

    final String action = (msg['action'] ?? msg['cmd'] ?? '').toString().toUpperCase();
    addLog(LogCategory.radio, 'info', 'RX CMD ($origin): $action');

    if (action == 'EMERGENCY_STOP' || action == 'E_STOP' || action == 'EMERGENCY_ON') {
      triggerEmergencyStop(source: origin);
      return;
    }

    if (emergencyActive &&
        action != 'ACK_CRITICAL' &&
        action != 'ACK_SEMI_CRITICAL' &&
        action != 'REQUEST_LIVE_STATE' &&
        action != 'SYNC_TIME' &&
        action != 'GET_LOCATION') {
      addLog(LogCategory.safety, 'warn', 'CMD $action blocked: E-Stop active (${emergencyTimer}s)');
      return;
    }

    if (action == 'START' || action == 'START_MOTOR') {
      tryStartMotor(source: autoMode ? MotorRunSource.auto : MotorRunSource.manual);
    } else if (action == 'STOP' || action == 'STOP_MOTOR') {
      if (autoMode) {
        addLog(LogCategory.safety, 'warn', 'Manual STOP blocked: Rocker (Auto) is ON — turn Rocker OFF first');
      } else {
        stopMotor(reason: origin);
      }
    } else if (action == 'SET_AUTO_MODE' || action == 'AUTO_MODE_TOGGLE' || action == 'AUTO_ON' || action == 'AUTO_OFF') {
      final bool next = action == 'AUTO_ON'
          ? true
          : (action == 'AUTO_OFF' ? false : (msg['enabled'] == true || msg['auto'] == true));
      if (next && autoLockedBySchedule) {
        addLog(LogCategory.schedule, 'warn', 'Auto Rocker locked while Schedule/Daily Window is active');
      } else if (next != autoMode) {
        autoMode = next;
        if (autoMode) {
          // Bumpless handover if already running in Manual
          if (isMotorRunning) {
            runSource = MotorRunSource.auto;
            addLog(LogCategory.safety, 'ok', 'Bumpless handover: Manual -> Auto (motor kept ON)');
          } else if (isSupplyHealthy && stabilityCountdown == 0 && !safetyLock && !autoRestartBlocked) {
            tryStartMotor(source: MotorRunSource.auto);
          }
        } else {
          // Rocker OFF immediately stops motor
          stopMotor(reason: 'ROCKER_OFF');
        }
        _commitNvs('auto_mode');
      }
    } else if (action == 'SET_MOTOR_SCHEDULE') {
      final int mins = _asInt(msg['minutes'], 0).clamp(0, 720);
      if (mins == 0) {
        motorScheduleActive = false;
        motorScheduleRemainingSec = 0;
        if (isMotorRunning && runSource == MotorRunSource.motorSchedule) stopMotor(reason: 'SCHEDULE_CANCEL');
      } else {
        if (autoMode) {
          autoMode = false;
          addLog(LogCategory.schedule, 'info', 'Auto Rocker turned OFF & locked for Motor Schedule');
        }
        motorScheduleActive = true;
        motorScheduleTotalSec = mins * 60;
        motorScheduleRemainingSec = mins * 60;
        autoRestartBlocked = false;
        _commitNvs('motor_schedule');
        _emitNormalNotification('SCHEDULE_STARTED', 'Motor schedule started for $mins min.');
      }
    } else if (action == 'SET_DAILY_WINDOW') {
      dailyWindowEnabled = msg['enabled'] == true;
      dailyStartMin = _asInt(msg['start_min'], dailyStartMin).clamp(0, 1439);
      dailyEndMin = _asInt(msg['end_min'], dailyEndMin).clamp(0, 1439);
      final bool reqExtend = msg['extend_enabled'] == true;
      final bool confirmed = msg['extend_confirmed'] == true;
      dailyExtendEnabled = reqExtend && confirmed;
      if (dailyWindowEnabled && autoMode) {
        autoMode = false;
        addLog(LogCategory.schedule, 'info', 'Auto Rocker turned OFF & locked for Daily Window');
      }
      _commitNvs('daily_window');
      if (dailyWindowEnabled) _emitNormalNotification('SCHEDULE_STARTED', 'Daily window schedule activated.');
    } else if (action == 'SET_WINDOW_SCHEDULE') {
      if (msg['unix_time'] is num) {
        final int targetSec = (msg['unix_time'] as num).toInt();
        _clockOffsetSec = targetSec - (DateTime.now().millisecondsSinceEpoch ~/ 1000);
      }
      final String mode = (msg['mode'] ?? '').toString().toUpperCase();
      final String wStart = (msg['window_start'] ?? '00:00').toString();
      final String wEnd = (msg['window_end'] ?? '23:59').toString();
      final int durMin = (msg['duration_minutes'] is num) ? (msg['duration_minutes'] as num).toInt() : 0;

      int parseHHMM(String hhmm, int fallback) {
        final parts = hhmm.split(':');
        if (parts.length != 2) return fallback;
        final h = int.tryParse(parts[0]) ?? 0;
        final m = int.tryParse(parts[1]) ?? 0;
        return (h * 60 + m).clamp(0, 1439);
      }

      if (mode == 'DAILY_WINDOW' || (wStart != '00:00' && wEnd != '23:59')) {
        if (autoMode) autoMode = false;
        dailyWindowEnabled = true;
        motorScheduleActive = false;
        autoRestartBlocked = false;
        dailyStartMin = parseHHMM(wStart, dailyStartMin);
        dailyEndMin = parseHHMM(wEnd, dailyEndMin);
        motorScheduleTotalSec = durMin > 0 ? durMin * 60 : 0;
        motorScheduleRemainingSec = durMin > 0 ? durMin * 60 : 0;
        dailyRunSecToday = 0;
        addLog(LogCategory.schedule, 'ok', 'Daily Window set: $wStart-$wEnd (${durMin}m)');
      } else if (durMin > 0) {
        if (autoMode) autoMode = false;
        dailyWindowEnabled = false;
        motorScheduleActive = true;
        autoRestartBlocked = false;
        motorScheduleTotalSec = durMin * 60;
        motorScheduleRemainingSec = durMin * 60;
        addLog(LogCategory.schedule, 'ok', 'Motor Schedule set: ${durMin}m (Grid-fail pause active)');
      }
      _commitNvs('daily_window');
      if (dailyWindowEnabled || motorScheduleActive) _emitNormalNotification('SCHEDULE_STARTED', 'Motor schedule activated.');
    } else if (action == 'CANCEL_SCHEDULE') {
      motorScheduleActive = false;
      motorScheduleRemainingSec = 0;
      motorScheduleTotalSec = 0;
      dailyWindowEnabled = false;
      dailyRunSecToday = 0;
      if (isMotorRunning && (runSource == MotorRunSource.motorSchedule || runSource == MotorRunSource.dailyWindow)) {
        stopMotor(reason: 'SCHEDULE_CANCEL');
      }
      _commitNvs('daily_window');
      addLog(LogCategory.schedule, 'ok', 'Schedule cancelled by user');
    } else if (action == 'SYNC_TIME' && (msg['unix_time'] is num || msg['epoch_sec'] is num)) {
      final int targetSec = ((msg['unix_time'] ?? msg['epoch_sec']) as num).toInt();
      _clockOffsetSec = targetSec - (DateTime.now().millisecondsSinceEpoch ~/ 1000);
      addLog(LogCategory.schedule, 'ok', 'RTC clock synced (offset=${_clockOffsetSec}s)');
    } else if (action == 'SET_PRESSURE_CONFIG' || action == 'SET_PRESSURE_LIMITS') {
      bool changed = false;
      if (msg['enabled'] is bool && msg['enabled'] != pressureProtectionEnabled) {
        pressureProtectionEnabled = msg['enabled'] == true; changed = true;
      }
      if (msg['min_psi'] is num) { minPsi = (msg['min_psi'] as num).toDouble().clamp(0.0, 150.0); changed = true; }
      if (msg['max_psi'] is num) { maxPsi = (msg['max_psi'] as num).toDouble().clamp(0.0, 150.0); changed = true; }
      if (maxPsi < minPsi) { maxPsi = minPsi; changed = true; }
      if (msg['bypass_minutes'] is num) { bypassMinutes = (msg['bypass_minutes'] as num).toInt().clamp(5, 30); changed = true; }
      if (changed) {
        _commitNvs('pressure_config');
        addLog(LogCategory.safety, 'ok', 'Pressure limits synced: enabled=$pressureProtectionEnabled, min=$minPsi, max=$maxPsi PSI');
      }
    } else if (action == 'SET_SECURITY_PIN' && msg['pin'] != null) {
      final String nextPin = msg['pin'].toString().trim();
      if (nextPin.isNotEmpty && nextPin != securityPin) { securityPin = nextPin; _commitNvs('security_pin'); }
    } else if (action == 'SET_ADMIN_CONFIG') {
      if (msg['admin_pin']?.toString() != adminPin) {
        addLog(LogCategory.safety, 'error', 'Admin config rejected: Invalid Admin PIN');
        return;
      }
      if (msg['overload_amps'] is num) adminOverloadAmps = (msg['overload_amps'] as num).toDouble().clamp(5.0, 30.0);
      if (msg['dry_run_amps'] is num) adminDryRunAmps = (msg['dry_run_amps'] as num).toDouble().clamp(1.0, 15.0);
      if (msg['under_volt_ll'] is num) adminUnderVoltLL = (msg['under_volt_ll'] as num).toDouble().clamp(280.0, 390.0);
      if (msg['over_volt_ll'] is num) adminOverVoltLL = (msg['over_volt_ll'] as num).toDouble().clamp(420.0, 520.0);
      if (msg['unbalance_pct'] is num) adminUnbalanceWarnPct = (msg['unbalance_pct'] as num).toDouble().clamp(2.0, 15.0);
      if (msg['thermal_warn_c'] is num) adminThermalWarnC = (msg['thermal_warn_c'] as num).toDouble().clamp(40.0, 65.0);
      if (msg['thermal_semi_c'] is num) adminThermalSemiC = (msg['thermal_semi_c'] as num).toDouble().clamp(50.0, 75.0);
      if (msg['thermal_crit_c'] is num) adminThermalCriticalC = (msg['thermal_crit_c'] as num).toDouble().clamp(60.0, 95.0);
      if (msg['thermal_crit_rate'] is num) adminThermalCriticalRate = (msg['thermal_crit_rate'] as num).toDouble().clamp(2.0, 20.0);
      if (msg['stability_sec'] is num) adminStabilityDurationSec = (msg['stability_sec'] as num).toInt().clamp(5, 120);
      if (msg['estop_sec'] is num) adminEstopCooldownSec = (msg['estop_sec'] as num).toInt().clamp(30, 900);
      if (msg['maintenance_mode'] is bool) adminMaintenanceMode = msg['maintenance_mode'] == true;
      _commitNvs('admin_config');
    } else if (action == 'ACK_CRITICAL' || action == 'DISMISS_ALARM') {
      final String ackInc = (msg['incident_id'] ?? criticalIncidentId).toString();
      final String ackAlarm = (msg['alarm_id'] ?? criticalAlarmId).toString();
      _recordAckedIncident(ackInc);
      criticalAlarmAcked = true;
      final bool anyPhysicalCritical =
          (!adminMaintenanceMode && (lidScrewTampered || meshTampered || !cableIntact)) ||
          overheatTripped;
      if (!anyPhysicalCritical) {
        safetyLock = false;
        criticalIncidentId = '';
        criticalAlarmId = '';
        criticalAlarmAcked = false;
        _lastCriticalTripKey = '';
      }
      addLog(LogCategory.safety, 'ok', 'Critical ACKed [alarm=$ackAlarm | inc=$ackInc]');
      _commitNvs('ack_critical');
    } else if (action == 'ACK_SEMI_CRITICAL') {
      final String ackInc = (msg['incident_id'] ?? semiIncidentId).toString();
      final String ackAlarm = (msg['alarm_id'] ?? semiAlarmId).toString();
      _recordAckedIncident(ackInc);
      semiAlarmAcked = true;
      autoRestartBlocked = false;
      pressureTripType = 'NORMAL';
      if (voltageFaultType == 'OVERLOAD' || voltageFaultType == 'DRY_RUN') {
        voltageFaultType = 'NORMAL'; voltageWarningText = '';
      }
      if (isSupplyHealthy) {
        semiIncidentId = '';
        semiAlarmId = '';
        semiAlarmAcked = false;
        _lastSemiTripKey = '';
      }
      addLog(LogCategory.safety, 'ok', 'Semi-critical ACKed [alarm=$ackAlarm | inc=$ackInc]');
      _commitNvs('ack_semi');
    } else if (action == 'GET_LOCATION') {
      final Map<String, dynamic> gpsPkt = <String, dynamic>{
        'id': 'NX8842',
        'seq': ++_txSeq,
        'g': <double>[
          double.parse(modemLat.toStringAsFixed(5)),
          double.parse(modemLon.toStringAsFixed(5)),
        ],
      };
      _dispatchTelemetry(gpsPkt);
      notifyListeners();
      return;
    } else if (action == 'REQUEST_LIVE_STATE') {
      addLog(LogCategory.radio, 'info', 'Live Compact v3 snapshot requested');
    }
    _emitNow();
  }

  void _emitInfoNotification(String msg) {
    lastInfoNotification = msg;
  }

  bool get hasActiveAlarm =>
      (criticalIncidentId.isNotEmpty && !criticalAlarmAcked) ||
      (semiIncidentId.isNotEmpty && !semiAlarmAcked);

  void _recordAckedIncident(String incId) {
    if (incId.isEmpty) return;
    if (!ackedIncidentIds.contains(incId)) {
      ackedIncidentIds.add(incId);
      if (ackedIncidentIds.length > 24) ackedIncidentIds.removeAt(0);
    }
  }

  void _emitNormalNotification(String eventCode, String body) {
    lastInfoNotification = body;
    // Rule: Normal notifications NEVER sent while Critical or Semi-Critical alarm is active
    if (hasActiveAlarm) {
      _emitNow();
      return;
    }
    final String incId = 'norm_${DateTime.now().millisecondsSinceEpoch}_${_incidentCounter++}';
    final Map<String, dynamic> pkt = _buildTelemetryPacket(
      cmd: 'NORMAL_NOTIFICATION',
      fault: eventCode,
      alarmId: eventCode,
      body: body,
      incidentId: incId,
    );
    latestTelemetry = pkt;
    _dispatchTelemetry(pkt);
    notifyListeners();
  }

  void _tripCritical(String alarmCode, String body) {
    if (isMotorRunning) {
      stopMotor(reason: alarmCode, suppressNormalNotif: true);
    }
    safetyLock = true;
    autoRestartBlocked = true;
    _syncOutputPins();
    final String key = 'C:$alarmCode';
    if (_lastCriticalTripKey == key && criticalIncidentId.isNotEmpty) return;
    _lastCriticalTripKey = key;
    _lastTripKey = key;
    criticalAlarmId = alarmCode;
    criticalIncidentId = 'crit_${DateTime.now().millisecondsSinceEpoch}_${_incidentCounter++}';
    criticalAlarmAcked = false;
    _commitNvs('critical_trip');
    addLog(LogCategory.safety, 'error', 'CRITICAL: $alarmCode -> $body');
    final Map<String, dynamic> pkt = _buildTelemetryPacket(
      cmd: 'CRITICAL_ALARM',
      fault: alarmCode,
      alarmId: alarmCode,
      body: body,
      incidentId: criticalIncidentId,
    );
    latestTelemetry = pkt;
    _dispatchTelemetry(pkt);
    notifyListeners();
  }

  void _tripSemiCritical(String alarmCode, String body) {
    if (isMotorRunning) {
      stopMotor(reason: alarmCode, suppressNormalNotif: true);
    }
    final String key = 'S:$alarmCode';
    if (_lastSemiTripKey == key && semiIncidentId.isNotEmpty) return;
    _lastSemiTripKey = key;
    _lastTripKey = key;
    semiAlarmId = alarmCode;
    semiIncidentId = 'semi_${DateTime.now().millisecondsSinceEpoch}_${_incidentCounter++}';
    semiAlarmAcked = false;
    _commitNvs('semi_trip');
    addLog(LogCategory.safety, 'warn', 'SEMI-CRITICAL: $alarmCode -> $body');
    final Map<String, dynamic> pkt = _buildTelemetryPacket(
      cmd: 'SEMI_CRITICAL_ALARM',
      fault: alarmCode,
      alarmId: alarmCode,
      body: body,
      incidentId: semiIncidentId,
    );
    latestTelemetry = pkt;
    _dispatchTelemetry(pkt);
    notifyListeners();
  }

  bool _shouldSendCloudTelemetry(Map<String, dynamic> pkt, {bool forceGps = false}) {
    if (forceGps) return true;
    final int mask = (pkt['m'] as int?) ?? 0;
    final int fault = (pkt['f'] as int?) ?? 0;
    final int ack = (pkt['ack'] as int?) ?? 0;
    final String sb = (pkt['sb'] ?? '').toString();
    final List<int> v = (pkt['v'] as List<int>?) ?? const <int>[0, 0, 0];
    final double amps = ((pkt['a'] as num?) ?? 0).toDouble();
    final double psi = ((pkt['p'] as num?) ?? 0).toDouble();
    final List<double> t = (pkt['t'] as List<double>?) ?? const <double>[0, 0];
    final bool changed =
        mask != _lastSentMask ||
        fault != _lastSentFault ||
        ack != _lastSentAck ||
        sb != _lastSentSb ||
        (v[0] - _lastSentVr).abs() >= 5 ||
        (v[1] - _lastSentVy).abs() >= 5 ||
        (v[2] - _lastSentVb).abs() >= 5 ||
        (amps - _lastSentAmps).abs() >= 0.3 ||
        (psi - _lastSentPsi).abs() >= 2.0 ||
        (t[0] - _lastSentTemp).abs() >= 1.0;
    if (changed) return true;
    return DateTime.now().difference(_lastCloudTxAt).inSeconds >= 5;
  }

  void _markCloudTelemetrySent(Map<String, dynamic> pkt, {bool sentGps = false}) {
    _lastCloudTxAt = DateTime.now();
    _lastSentMask = (pkt['m'] as int?) ?? 0;
    _lastSentFault = (pkt['f'] as int?) ?? 0;
    _lastSentAck = (pkt['ack'] as int?) ?? 0;
    _lastSentSb = (pkt['sb'] ?? '').toString();
    final List<int> v = (pkt['v'] as List<int>?) ?? const <int>[0, 0, 0];
    _lastSentVr = v[0]; _lastSentVy = v[1]; _lastSentVb = v[2];
    _lastSentAmps = ((pkt['a'] as num?) ?? 0).toDouble();
    _lastSentPsi = ((pkt['p'] as num?) ?? 0).toDouble();
    final List<double> t = (pkt['t'] as List<double>?) ?? const <double>[0, 0];
    _lastSentTemp = t[0];
    if (sentGps) { _lastSentLat = modemLat; _lastSentLon = modemLon; }
  }

  void _dispatchTelemetry(Map<String, dynamic> pkt) {
    if (commLinkMode == CommLinkMode.online4g) {
      _markCloudTelemetrySent(pkt, sentGps: pkt.containsKey('g'));
      onModemMqttPublish?.call(pkt);
      if (bleClientCount > 0) {
        onBleBroadcast?.call(pkt);
      }
    } else {
      onRadioBroadcast?.call(pkt);
      onBleBroadcast?.call(pkt);
    }
    onWireOutputSync?.call(buildWireOutputSnapshot());
  }

  void _emitNow() {
    latestTelemetry = _buildTelemetryPacket();
    _dispatchTelemetry(latestTelemetry);
    notifyListeners();
  }

  Map<String, dynamic> _buildTelemetryPacket({
    String? cmd, String? fault, String? alarmId, String? body, String? incidentId, bool includeGps = false,
  }) {
    final String effectiveVoltageFault =
        (voltageFaultType == 'OVERLOAD' || voltageFaultType == 'DRY_RUN')
            ? voltageFaultType
            : latestZmpt.voltageFaultType;

    // Exact Grid-Off & Optocoupler+ZeroVolt Fuse Blown Detection
    final bool isGridOff = latestZmpt.voltageFaultType == 'GRID_OUTAGE' || (latestZmpt.vrLn < 30 && latestZmpt.vyLn < 30 && latestZmpt.vbLn < 30);
    final bool fuseRBlown = !isGridOff && !fuseR && latestZmpt.vrLn < 30;
    final bool fuseYBlown = !isGridOff && !fuseY && latestZmpt.vyLn < 30;
    final bool fuseBBlown = !isGridOff && !fuseB && latestZmpt.vbLn < 30;

    // Priority Fault Code (0-17)
    // Motor OFF: ONLY Critical alarms (11-14) + Grid Outage info (1) allowed.
    int faultCode = 0;
    if (emergencyActive) {
      faultCode = 14;
    } else if (overheatTripped) {
      faultCode = 13;
    } else if (!cableIntact) {
      faultCode = 12;
    } else if (motherboardTampered || lidScrewTampered || meshTampered) {
      faultCode = 11;
    } else if (isGridOff) {
      faultCode = 1;
    } else {
      if (fuseRBlown) {
        faultCode = 2;
      } else if (fuseYBlown) {
        faultCode = 3;
      } else if (fuseBBlown) {
        faultCode = 4;
      } else if (latestZmpt.reverseSequence) {
        faultCode = 6;
      } else if (effectiveVoltageFault == 'OVERLOAD') {
        faultCode = 7;
      } else if (effectiveVoltageFault == 'DRY_RUN') {
        faultCode = 8;
      } else if (pressureTripType == 'HIGH_PRESSURE') {
        faultCode = 9;
      } else if (pressureTripType == 'LOW_PRESSURE') {
        faultCode = 10;
      } else if (effectiveVoltageFault == 'PHASE_FAIL') {
        faultCode = 5;
      } else if (effectiveVoltageFault == 'UNDER_VOLT') {
        faultCode = 15;
      } else if (effectiveVoltageFault == 'OVER_VOLT') {
        faultCode = 16;
      } else if (effectiveVoltageFault == 'UNBALANCE') {
        faultCode = 17;
      }
    }

    // 12-bit Bitmask 'm' — Exact mirror of CompactProtocolV3
    int mask = 0;
    if (isMotorRunning) mask |= (1 << 0);
    if (autoMode) mask |= (1 << 1);
    if (latestZmpt.isGridHealthy) mask |= (1 << 2);
    final bool motorOffHighPressure = !isMotorRunning && pressureProtectionEnabled && pressurePsi > maxPsi;
    if (safetyLock || (faultCode != 0 && faultCode != 1) || !isolator || motorOffHighPressure) mask |= (1 << 3);
    if (emergencyActive) mask |= (1 << 4);
    if (motherboardTampered || lidScrewTampered || meshTampered) mask |= (1 << 5);
    if (!cableIntact) mask |= (1 << 6);
    if (motorScheduleActive || dailyWindowEnabled) mask |= (1 << 7);
    if (!isolator) mask |= (1 << 8);
    if (latestZmpt.reverseSequence) mask |= (1 << 9);
    if (overheatTripped) mask |= (1 << 10);

    final int activeRssi =
        commLinkMode == CommLinkMode.online4g ? modemRssiDbm : wifiRssi;

    final Map<String, dynamic> packet = <String, dynamic>{
      'id': 'NX8842',
      'seq': ++_txSeq,
      'm': mask,
      'v': <int>[
        latestZmpt.vrLL.round(),
        latestZmpt.vyLL.round(),
        latestZmpt.vbLL.round(),
      ],
      'a': double.parse(currentAmps.toStringAsFixed(1)),
      'p': double.parse(pressurePsi.toStringAsFixed(1)),
      't': <double>[
        double.parse(maxPanelTemp.toStringAsFixed(1)),
        double.parse(maxThermalRiseRateCPerMin.toStringAsFixed(1)),
      ],
      'f': faultCode,
      'c': stabilityCountdown,
      'r': activeRssi,
      'b': batteryPercent,
    };

    if (includeGps && modemGpsFix && (modemLat != 0.0 || modemLon != 0.0)) {
      packet['g'] = <double>[
        double.parse(modemLat.toStringAsFixed(5)),
        double.parse(modemLon.toStringAsFixed(5)),
      ];
    }
    final List<String> lockReasons = <String>[];
    if (emergencyActive) {
      final int mins = emergencyTimer ~/ 60;
      final int secs = emergencyTimer % 60;
      lockReasons.add('Emergency Stop (${mins}m ${secs.toString().padLeft(2, '0')}s)');
    }
    if (lidScrewTampered || meshTampered || motherboardTampered) {
      lockReasons.add('Motherboard / Box Tamper');
    }
    if (!cableIntact) lockReasons.add('Submersible Cable Cut');
    if (overheatTripped) lockReasons.add('Thermal Overheat (${maxPanelTemp.toStringAsFixed(0)}C)');
    if (!isolator) lockReasons.add('Isolator Switch OFF');
    if (fuseRBlown) lockReasons.add('R-Phase Fuse Blown');
    if (fuseYBlown) lockReasons.add('Y-Phase Fuse Blown');
    if (fuseBBlown) lockReasons.add('B-Phase Fuse Blown');
    if (latestZmpt.reverseSequence) lockReasons.add('Reverse Phase Sequence');
    if (isGridOff) {
      // Grid power loss is a normal status event (f=1), never a safety lock/alarm banner
    } else if (effectiveVoltageFault == 'OVERLOAD') {
      lockReasons.add('Motor Overload Trip');
    } else if (effectiveVoltageFault == 'DRY_RUN') {
      lockReasons.add('Dry Run Trip');
    } else if (effectiveVoltageFault == 'UNDER_VOLT') {
      lockReasons.add('Under Voltage Fault');
    } else if (effectiveVoltageFault == 'OVER_VOLT') {
      lockReasons.add('Over Voltage Fault');
    } else if (effectiveVoltageFault == 'PHASE_FAIL') {
      lockReasons.add('Phase Failure');
    } else if (effectiveVoltageFault == 'UNBALANCE') {
      lockReasons.add('Voltage Unbalance');
    }
    if (pressureTripType == 'HIGH_PRESSURE' || motorOffHighPressure) {
      lockReasons.add('High Water Pressure (${pressurePsi.toStringAsFixed(0)} > ${maxPsi.toInt()} PSI)');
    }
    if (pressureTripType == 'LOW_PRESSURE') lockReasons.add('Low Water Pressure');

    packet['ack'] = (criticalAlarmAcked ? 1 : 0) | (semiAlarmAcked ? 2 : 0);
    packet['et'] = emergencyActive ? emergencyTimer : 0;
    if (lockReasons.isNotEmpty) {
      packet['sb'] = lockReasons.join(', ');
    }
    if (criticalIncidentId.isNotEmpty) packet['cid'] = criticalIncidentId;
    if (semiIncidentId.isNotEmpty) packet['sid'] = semiIncidentId;
    final String activeAid = criticalAlarmId.isNotEmpty ? criticalAlarmId : semiAlarmId;
    if (activeAid.isNotEmpty) packet['aid'] = activeAid;
    packet['pl'] = <int>[minPsi.round(), maxPsi.round(), pressureProtectionEnabled ? 1 : 0];
    if (motorScheduleActive || dailyWindowEnabled) {
      packet['s'] = <int>[motorScheduleRemainingSec, motorScheduleTotalSec ~/ 60];
    }
    if (dailyWindowEnabled) {
      packet['dw'] = <int>[dailyStartMin, dailyEndMin];
    }
    if (cmd != null) packet['cmd'] = cmd;
    if (fault != null && fault.isNotEmpty) packet['fault'] = fault;
    if (alarmId != null && alarmId.isNotEmpty) packet['alarm_id'] = alarmId;
    if (body != null && body.isNotEmpty) packet['body'] = body;
    if (incidentId != null && incidentId.isNotEmpty) {
      packet['incident_id'] = incidentId;
    }
    return packet;
  }

  void softRebootEn() {
    isMotorRunning = false;
    runSource = MotorRunSource.none;
    safetyLock = false;
    overheatTripped = false;
    overheatComponent = '';
    stabilityCountdown = adminStabilityDurationSec;
    bypassRemainingSec = 0;
    pressureTripType = 'NORMAL';
    voltageFaultType = 'NORMAL';
    voltageWarningText = '';
    _lastTripKey = '';
    if (!criticalAlarmAcked) _lastCriticalTripKey = '';
    if (!semiAlarmAcked) _lastSemiTripKey = '';
    executedSeqIds.clear();
    lastBootReason = 'SW_CPU_RESET';
    _restoreEstopFromNvs();
    _syncOutputPins();
    _emitBootBanner();
    _emitNow();
  }

  Future<void> factoryResetBoot() async {
    await _prefs?.remove(_nvsPrefsKey);
    minPsi = 15.0; maxPsi = 100.0; bypassMinutes = 5;
    pressureProtectionEnabled = true; autoMode = false; securityPin = '1234';
    adminOverloadAmps = 10.0; adminDryRunAmps = 7.0;
    adminUnderVoltLL = 340.0; adminOverVoltLL = 460.0;
    adminThermalCriticalC = 75.0; adminStabilityDurationSec = 25;
    adminMaintenanceMode = false;
    totalKwh = 0.0; totalRunSeconds = 0; paired = false;
    activePartition = 'ota_0'; otaStatus = 'IDLE'; nvsWriteCount = 0;
    estopUnlockEpochMs = 0; motorScheduleActive = false; dailyWindowEnabled = false;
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
      if (clients > 0 && !paired) { paired = true; _commitNvs('first_radio_pair'); }
    }
    notifyListeners();
  }

  void setWireState({bool? running, int? clients}) {
    if (running != null) wireServerRunning = running;
    if (clients != null) wireClientCount = clients;
    notifyListeners();
  }

  void setModemServerState({bool? running, int? clients}) {
    if (running != null) modemServerRunning = running;
    if (clients != null) {
      modemClientCount = clients;
      if (clients == 0) { modemOnline = false; _evaluateCommFailover(); }
    }
    notifyListeners();
  }

  void setRadioMode(RadioTargetMode mode) {
    radioMode = mode;
    addLog(LogCategory.radio, 'info', 'BLE role -> ${mode.name}');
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
    otaRunning = true; otaStatus = 'FLASHING';
    notifyListeners();
  }

  void pauseOta() {
    otaRunning = false;
    otaStatus = 'PAUSED (${otaChunksReceived * 100 ~/ otaTotalChunks}%)';
    notifyListeners();
  }

  void commitRuntimeCountersToNvs() { _commitNvs('runtime_counters'); notifyListeners(); }
  void clearLogs() { logs.clear(); notifyListeners(); }
  void triggerRefresh() => notifyListeners();

  void addLog(LogCategory cat, String severity, String message) {
    final DateTime now = DateTime.now();
    final String ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(0, SerialLogEntry(id: _logSeq++, timestamp: ts, category: cat, severity: severity, message: message));
    if (logs.length > maxLogs) logs.removeRange(maxLogs, logs.length);
  }

  void _restoreEstopFromNvs() {
    final int remMs = estopUnlockEpochMs - DateTime.now().millisecondsSinceEpoch;
    if (remMs > 0) {
      emergencyActive = true;
      emergencyTimer = (remMs / 1000).ceil();
      addLog(LogCategory.safety, 'warn', 'NVS E-Stop lock restored (${emergencyTimer}s left)');
    } else {
      emergencyActive = false;
      emergencyTimer = 0;
      estopUnlockEpochMs = 0;
    }
  }

  void _loadNvs() {
    final String? raw = _prefs?.getString(_nvsPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final Object? d = jsonDecode(raw);
      if (d is! Map) return;
      minPsi = _asDouble(d['min_psi'], minPsi);
      maxPsi = _asDouble(d['max_psi'], maxPsi);
      bypassMinutes = _asInt(d['bypass_minutes'], bypassMinutes);
      pressureProtectionEnabled = _asBool(d['pressure_protection_enabled'], pressureProtectionEnabled);
      autoMode = _asBool(d['auto_mode'], autoMode);
      securityPin = d['security_pin']?.toString() ?? securityPin;
      adminOverloadAmps = _asDouble(d['admin_overload_amps'], adminOverloadAmps);
      adminDryRunAmps = _asDouble(d['admin_dry_run_amps'], adminDryRunAmps);
      adminUnderVoltLL = _asDouble(d['admin_under_volt_ll'], adminUnderVoltLL);
      adminOverVoltLL = _asDouble(d['admin_over_volt_ll'], adminOverVoltLL);
      adminThermalCriticalC = _asDouble(d['admin_thermal_crit_c'], adminThermalCriticalC);
      adminStabilityDurationSec = _asInt(d['admin_stability_sec'], adminStabilityDurationSec);
      adminMaintenanceMode = _asBool(d['admin_maintenance'], adminMaintenanceMode);
      totalKwh = _asDouble(d['total_kwh'], totalKwh);
      totalRunSeconds = _asInt(d['total_run_seconds'], totalRunSeconds);
      paired = _asBool(d['paired'], paired);
      activePartition = d['active_partition']?.toString() ?? activePartition;
      otaStatus = d['ota_status']?.toString() ?? otaStatus;
      estopUnlockEpochMs = _asInt(d['estop_unlock_epoch_ms'], 0);
      motorScheduleActive = _asBool(d['motor_schedule_active'], false);
      motorScheduleTotalSec = _asInt(d['motor_schedule_total_sec'], 0);
      motorScheduleRemainingSec = _asInt(d['motor_schedule_remaining_sec'], 0);
      dailyWindowEnabled = _asBool(d['daily_window_enabled'], false);
      dailyStartMin = _asInt(d['daily_start_min'], dailyStartMin);
      dailyEndMin = _asInt(d['daily_end_min'], dailyEndMin);
      criticalAlarmAcked = _asBool(d['critical_alarm_acked'], false);
      semiAlarmAcked = _asBool(d['semi_alarm_acked'], false);
      criticalIncidentId = d['critical_incident_id']?.toString() ?? '';
      criticalAlarmId = d['critical_alarm_id']?.toString() ?? '';
      semiIncidentId = d['semi_incident_id']?.toString() ?? '';
      semiAlarmId = d['semi_alarm_id']?.toString() ?? '';
      _lastCriticalTripKey = d['last_critical_trip_key']?.toString() ?? '';
      _lastSemiTripKey = d['last_semi_trip_key']?.toString() ?? '';
      nvsWriteCount = _asInt(d['nvs_write_count'], 0);
    } catch (_) {}
  }

  void _commitNvs(String reason) {
    nvsWriteCount++;
    _prefs?.setString(_nvsPrefsKey, jsonEncode(<String, Object>{
      ...nvsSnapshot,
      'admin_under_volt_ll': adminUnderVoltLL,
      'admin_over_volt_ll': adminOverVoltLL,
      'admin_thermal_crit_c': adminThermalCriticalC,
      'estop_unlock_epoch_ms': estopUnlockEpochMs,
      'motor_schedule_active': motorScheduleActive,
      'motor_schedule_total_sec': motorScheduleTotalSec,
      'motor_schedule_remaining_sec': motorScheduleRemainingSec,
      'daily_window_enabled': dailyWindowEnabled,
      'daily_start_min': dailyStartMin,
      'daily_end_min': dailyEndMin,
      'critical_alarm_acked': criticalAlarmAcked,
      'semi_alarm_acked': semiAlarmAcked,
      'critical_incident_id': criticalIncidentId,
      'critical_alarm_id': criticalAlarmId,
      'semi_incident_id': semiIncidentId,
      'semi_alarm_id': semiAlarmId,
      'last_critical_trip_key': _lastCriticalTripKey,
      'last_semi_trip_key': _lastSemiTripKey,
      'nvs_write_count': nvsWriteCount,
    }));
    addLog(LogCategory.nvs, 'ok', 'NVS write #$nvsWriteCount ($reason)');
  }

  List<int>? _parseIntList(Object? v) {
    if (v is! List) return null;
    final List<int> out = <int>[];
    for (final Object? item in v) {
      final int? n = _tryInt(item);
      if (n != null) out.add(clampAdc(n));
    }
    return out;
  }

  int? _tryInt(Object? v) => v is int ? v : (v is num ? v.round() : int.tryParse(v?.toString() ?? ''));
  double _asDouble(Object? v, double fb) => v is num ? v.toDouble() : (double.tryParse(v?.toString() ?? '') ?? fb);
  int _asInt(Object? v, int fb) => v is num ? v.toInt() : (int.tryParse(v?.toString() ?? '') ?? fb);
  bool _asBool(Object? v, bool fb) => v is bool ? v : fb;
}

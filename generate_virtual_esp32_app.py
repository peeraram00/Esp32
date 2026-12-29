#!/usr/bin/env python3
from pathlib import Path
import re

BASE = Path("virtual_esp32_app")
FILES: dict[str, str] = {}

FILES["pubspec.yaml"] = r'''name: virtual_esp32_app
description: Standalone Virtual ESP32-S3 motor controller test bench for NexMotor.
publish_to: "none"
version: 1.0.0+1

environment:
  sdk: ">=3.1.0 <4.0.0"

dependencies:
  flutter:
    sdk: flutter
  provider: ^6.1.2
  shared_preferences: ^2.3.2
  qr_flutter: ^4.1.0

dev_dependencies:
  flutter_test:
    sdk: flutter

flutter:
  uses-material-design: true
'''

FILES["analysis_options.yaml"] = r'''analyzer:
  errors:
    missing_required_param: error
    missing_return: error
  language:
    strict-casts: true
    strict-raw-types: true

linter:
  rules:
    - avoid_print
    - prefer_final_locals
    - prefer_const_constructors
    - use_key_in_widget_constructors
'''

FILES["lib/theme/bench_theme.dart"] = r'''import 'package:flutter/material.dart';

class BenchColors {
  static const Color bg = Color(0xFF090D12);
  static const Color surface = Color(0xFF111720);
  static const Color surfaceAlt = Color(0xFF161E29);
  static const Color border = Color(0xFF232E3E);
  static const Color textPrimary = Color(0xFFE6EDF3);
  static const Color textMuted = Color(0xFF8B9AB0);
  static const Color cyan = Color(0xFF06B6D4);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFF43F5E);
  static const Color violet = Color(0xFFA78BFA);
  static const Color slate = Color(0xFF475569);
}

ThemeData buildBenchTheme() {
  const colorScheme = ColorScheme.dark(
    primary: BenchColors.cyan,
    secondary: BenchColors.emerald,
    error: BenchColors.rose,
    surface: BenchColors.surface,
    onPrimary: Color(0xFF041318),
    onSecondary: Color(0xFF051A13),
    onError: Colors.white,
    onSurface: BenchColors.textPrimary,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: BenchColors.bg,
    dividerColor: BenchColors.border,
    appBarTheme: const AppBarTheme(
      backgroundColor: BenchColors.surface,
      foregroundColor: BenchColors.textPrimary,
      elevation: 0,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: BenchColors.cyan,
      inactiveTrackColor: BenchColors.border,
      thumbColor: BenchColors.cyan,
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: BenchColors.surface,
      indicatorColor: Color(0xFF132E3A),
      surfaceTintColor: Colors.transparent,
      height: 64,
    ),
  );
}
'''

FILES["lib/comms/cipher_hook.dart"] = r'''import 'dart:convert';

abstract class CipherHook {
  String get modeLabel;
  String encryptFrame(Map<String, dynamic> payload);
  Map<String, dynamic>? decryptFrame(String rawMessage);
}

class PlainJsonCipherHook implements CipherHook {
  @override
  String get modeLabel => 'PLAIN_JSON (AES-256-GCM ready)';

  @override
  String encryptFrame(Map<String, dynamic> payload) => jsonEncode(payload);

  @override
  Map<String, dynamic>? decryptFrame(String rawMessage) {
    try {
      final Object? decoded = jsonDecode(rawMessage);
      if (decoded is Map) {
        final Map<String, dynamic> out = <String, dynamic>{};
        decoded.forEach((Object? k, Object? v) {
          if (k != null) {
            out[k.toString()] = v;
          }
        });
        return out;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
'''

FILES["lib/core/adc_physics.dart"] = r'''import 'dart:math' as math;

const int kAdcMax = 4095;
const int kAdcMid = 2048;
const int kSamplesPerCycle = 40;
const double kSqrt3 = 1.7320508075688772;
const double kZmptVoltsPerAdcRms = 230.0 / (1320.0 / 1.41421356237);
const double kCtMaxAmps = 20.0;
const double kPressureMaxPsi = 150.0;

const double kNtcSeriesOhms = 10000.0;
const double kNtcR0Ohms = 10000.0;
const double kNtcT0Kelvin = 298.15;
const double kNtcBeta = 3950.0;

const double kGridOffLL = 50.0;
const double kPhaseFailLL = 285.0;
const double kUnderVoltLL = 340.0;
const double kOverVoltLL = 460.0;
const double kUnbalanceWarnPct = 6.0;
const double kSequenceDeadband = 12000.0;

int clampAdc(num value) => value.round().clamp(0, kAdcMax);

double _round1(double v) => (v * 10.0).roundToDouble() / 10.0;

double _deterministicNoise(int seed, double amplitude) {
  if (amplitude <= 0.0) return 0.0;
  final double x = math.sin(seed * 12.9898 + 78.233) * 43758.5453;
  final double frac = x - x.floorToDouble();
  return (frac * 2.0 - 1.0) * amplitude;
}

int voltsLnToZmptPeak(double voltsLnRms) {
  final double rmsCounts = voltsLnRms / kZmptVoltsPerAdcRms;
  return clampAdc(rmsCounts * math.sqrt2);
}

int voltsLLToZmptPeak(double voltsLL) => voltsLnToZmptPeak(voltsLL / kSqrt3);

double zmptPeakToVoltsLL(int peak) {
  final double rmsCounts = peak / math.sqrt2;
  return _round1(rmsCounts * kZmptVoltsPerAdcRms * kSqrt3);
}

int ampsToCtAdc(double amps) => clampAdc((amps / kCtMaxAmps) * kAdcMax);

double ctAdcToAmps(int adc) => (adc.clamp(0, kAdcMax) / kAdcMax) * kCtMaxAmps;

int psiToPressureAdc(double psi) => clampAdc((psi / kPressureMaxPsi) * kAdcMax);

double pressureAdcToPsi(int adc) =>
    (adc.clamp(0, kAdcMax) / kAdcMax) * kPressureMaxPsi;

int tempCToNtcAdc(double tempC) {
  final double tK = tempC + 273.15;
  final double rNtc =
      kNtcR0Ohms * math.exp(kNtcBeta * ((1.0 / tK) - (1.0 / kNtcT0Kelvin)));
  final double ratio = rNtc / (kNtcSeriesOhms + rNtc);
  return clampAdc(ratio * kAdcMax);
}

double ntcAdcToTempC(int adc) {
  final int safe = adc.clamp(8, kAdcMax - 8);
  final double ratio = safe / kAdcMax;
  final double rNtc = kNtcSeriesOhms * (ratio / (1.0 - ratio));
  final double invT =
      (1.0 / kNtcT0Kelvin) + (math.log(rNtc / kNtcR0Ohms) / kNtcBeta);
  return (1.0 / invT) - 273.15;
}

int lifepo4VoltageToPercent(double voltage) {
  final double v = voltage.clamp(2.50, 3.65);
  const List<List<double>> curve = <List<double>>[
    <double>[2.50, 0],
    <double>[2.90, 5],
    <double>[3.10, 12],
    <double>[3.20, 25],
    <double>[3.25, 40],
    <double>[3.30, 65],
    <double>[3.35, 85],
    <double>[3.45, 95],
    <double>[3.65, 100],
  ];
  for (int i = 0; i < curve.length - 1; i++) {
    final double v0 = curve[i][0];
    final double p0 = curve[i][1];
    final double v1 = curve[i + 1][0];
    final double p1 = curve[i + 1][1];
    if (v >= v0 && v <= v1) {
      return (p0 + ((v - v0) / (v1 - v0)) * (p1 - p0)).round();
    }
  }
  return v >= 3.65 ? 100 : 0;
}

class RawWaveformSet {
  const RawWaveformSet({
    required this.rawR,
    required this.rawY,
    required this.rawB,
  });

  final List<int> rawR;
  final List<int> rawY;
  final List<int> rawB;
}

RawWaveformSet generateZmptRawSamples({
  required int peakR,
  required int peakY,
  required int peakB,
  required bool reversePhaseOrder,
  required double harmonic3Pct,
  required double harmonic5Pct,
  required double noiseCounts,
  required double phaseShiftRad,
  required int noiseSeed,
}) {
  final List<int> rawR = List<int>.filled(kSamplesPerCycle, kAdcMid);
  final List<int> rawY = List<int>.filled(kSamplesPerCycle, kAdcMid);
  final List<int> rawB = List<int>.filled(kSamplesPerCycle, kAdcMid);

  final double h3 = harmonic3Pct / 100.0;
  final double h5 = harmonic5Pct / 100.0;
  final double offsetY =
      reversePhaseOrder ? (2.0 * math.pi / 3.0) : (-2.0 * math.pi / 3.0);
  final double offsetB =
      reversePhaseOrder ? (-2.0 * math.pi / 3.0) : (2.0 * math.pi / 3.0);

  int samplePhase(int peak, double theta, int seed) {
    final double wave = math.sin(theta) +
        (h3 * math.sin(3.0 * theta)) +
        (h5 * math.sin(5.0 * theta));
    final double noise = _deterministicNoise(seed, noiseCounts);
    return clampAdc(kAdcMid + (peak * wave) + noise);
  }

  for (int i = 0; i < kSamplesPerCycle; i++) {
    final double base = (2.0 * math.pi * i / kSamplesPerCycle) + phaseShiftRad;
    rawR[i] = samplePhase(peakR, base, noiseSeed + (i * 3) + 1);
    rawY[i] = samplePhase(peakY, base + offsetY, noiseSeed + (i * 3) + 2);
    rawB[i] = samplePhase(peakB, base + offsetB, noiseSeed + (i * 3) + 3);
  }
  return RawWaveformSet(rawR: rawR, rawY: rawY, rawB: rawB);
}

class ZmptAnalysis {
  const ZmptAnalysis({
    required this.vrLn,
    required this.vyLn,
    required this.vbLn,
    required this.vrLL,
    required this.vyLL,
    required this.vbLL,
    required this.dcOffsetR,
    required this.dcOffsetY,
    required this.dcOffsetB,
    required this.sequenceFactor,
    required this.isGridHealthy,
    required this.isPhaseHealthy,
    required this.reverseSequence,
    required this.unbalancePct,
    required this.voltageFaultType,
    required this.voltageWarningText,
    required this.samples,
  });

  final double vrLn;
  final double vyLn;
  final double vbLn;
  final double vrLL;
  final double vyLL;
  final double vbLL;
  final double dcOffsetR;
  final double dcOffsetY;
  final double dcOffsetB;
  final int sequenceFactor;
  final bool isGridHealthy;
  final bool isPhaseHealthy;
  final bool reverseSequence;
  final double unbalancePct;
  final String voltageFaultType;
  final String voltageWarningText;
  final RawWaveformSet samples;
}

ZmptAnalysis analyzeZmptSamples(RawWaveformSet set) {
  final int n = set.rawR.length;
  double sumR = 0.0;
  double sumY = 0.0;
  double sumB = 0.0;
  for (int i = 0; i < n; i++) {
    sumR += set.rawR[i];
    sumY += set.rawY[i];
    sumB += set.rawB[i];
  }
  final double dcR = sumR / n;
  final double dcY = sumY / n;
  final double dcB = sumB / n;

  double sqR = 0.0;
  double sqY = 0.0;
  double sqB = 0.0;
  double crossSum = 0.0;
  double vRPrev = set.rawR[n - 1] - dcR;
  double vYPrev = set.rawY[n - 1] - dcY;

  for (int i = 0; i < n; i++) {
    final double vR = set.rawR[i] - dcR;
    final double vY = set.rawY[i] - dcY;
    final double vB = set.rawB[i] - dcB;

    sqR += vR * vR;
    sqY += vY * vY;
    sqB += vB * vB;
    crossSum += (vY * vRPrev) - (vR * vYPrev);

    vRPrev = vR;
    vYPrev = vY;
  }

  final double vrLn = _round1(math.sqrt(sqR / n) * kZmptVoltsPerAdcRms);
  final double vyLn = _round1(math.sqrt(sqY / n) * kZmptVoltsPerAdcRms);
  final double vbLn = _round1(math.sqrt(sqB / n) * kZmptVoltsPerAdcRms);

  final double vrLL = _round1(vrLn * kSqrt3);
  final double vyLL = _round1(vyLn * kSqrt3);
  final double vbLL = _round1(vbLn * kSqrt3);

  final double minLL = math.min(vrLL, math.min(vyLL, vbLL));
  final double maxLL = math.max(vrLL, math.max(vyLL, vbLL));
  final double avgLL = (vrLL + vyLL + vbLL) / 3.0;
  final double maxDev = math.max(
    (vrLL - avgLL).abs(),
    math.max((vyLL - avgLL).abs(), (vbLL - avgLL).abs()),
  );
  final double unbalancePct =
      avgLL > 1.0 ? _round1((maxDev / avgLL) * 100.0) : 0.0;

  bool isGridHealthy = true;
  bool isPhaseHealthy = true;
  String vFault = 'NORMAL';
  String vWarn = '';

  if (maxLL < kGridOffLL) {
    isGridHealthy = false;
    isPhaseHealthy = false;
    vFault = 'GRID_OUTAGE';
    vWarn = 'GRID POWER OFF';
  } else if (minLL < kPhaseFailLL) {
    isGridHealthy = false;
    isPhaseHealthy = false;
    vFault = 'PHASE_FAIL';
    vWarn = 'SINGLE PHASING / PHASE MISSING';
  } else if (maxLL > kOverVoltLL) {
    isGridHealthy = false;
    isPhaseHealthy = true;
    vFault = 'OVER_VOLT';
    vWarn = 'OVER VOLTAGE (${maxLL.toStringAsFixed(0)}V L-L)';
  } else if (minLL < kUnderVoltLL) {
    isGridHealthy = false;
    isPhaseHealthy = true;
    vFault = 'UNDER_VOLT';
    vWarn = 'UNDER VOLTAGE (${minLL.toStringAsFixed(0)}V L-L)';
  } else if (unbalancePct >= kUnbalanceWarnPct) {
    isGridHealthy = false;
    isPhaseHealthy = true;
    vFault = 'UNBALANCE';
    vWarn = 'VOLTAGE UNBALANCE (${unbalancePct.toStringAsFixed(1)}%)';
  }

  final double rawSeq = crossSum / n;
  final int seqFactor = isPhaseHealthy ? rawSeq.round() : 0;
  final bool reverseSeq = isPhaseHealthy && rawSeq < -kSequenceDeadband;

  return ZmptAnalysis(
    vrLn: vrLn,
    vyLn: vyLn,
    vbLn: vbLn,
    vrLL: vrLL,
    vyLL: vyLL,
    vbLL: vbLL,
    dcOffsetR: _round1(dcR),
    dcOffsetY: _round1(dcY),
    dcOffsetB: _round1(dcB),
    sequenceFactor: seqFactor,
    isGridHealthy: isGridHealthy,
    isPhaseHealthy: isPhaseHealthy,
    reverseSequence: reverseSeq,
    unbalancePct: unbalancePct,
    voltageFaultType: vFault,
    voltageWarningText: vWarn,
    samples: set,
  );
}
'''

FILES["lib/core/virtual_esp32_core.dart"] = r'''import 'dart:async';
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
'''

FILES["lib/comms/local_ws_server.dart"] = r'''import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/virtual_esp32_core.dart';
import 'cipher_hook.dart';

class LocalWsServer {
  LocalWsServer({required this.core, CipherHook? cipherHook})
      : cipherHook = cipherHook ?? PlainJsonCipherHook();

  static const int port = 81;
  final VirtualEsp32Core core;
  final CipherHook cipherHook;

  HttpServer? _server;
  final Set<WebSocket> _clients = <WebSocket>{};

  bool get isRunning => _server != null;
  int get clientCount => _clients.length;

  Future<String> detectLocalIp() async {
    try {
      final List<NetworkInterface> interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final NetworkInterface iface in interfaces) {
        final String name = iface.name.toLowerCase();
        for (final InternetAddress addr in iface.addresses) {
          final String ip = addr.address;
          fallback ??= ip;
          if (name.contains('wlan') ||
              name.contains('ap') ||
              name.contains('swlan') ||
              ip.startsWith('192.168.')) {
            return ip;
          }
        }
      }
      return fallback ?? '0.0.0.0';
    } catch (_) {
      return '0.0.0.0';
    }
  }

  Future<void> start() async {
    if (_server != null) return;
    try {
      final String ip = await detectLocalIp();
      final HttpServer server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      _server = server;
      core.onImmediateBroadcast = broadcast;
      core.setWsState(running: true, ip: ip, clients: _clients.length);
      core.addLog(LogCategory.radio, 'ok', 'WS server listening on ws://$ip:$port');
      unawaited(_listenLoop(server));
    } catch (e) {
      core.addLog(LogCategory.radio, 'error', 'WS server bind failed: $e');
      core.setWsState(running: false, clients: 0);
    }
  }

  Future<void> _listenLoop(HttpServer server) async {
    await for (final HttpRequest req in server) {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try {
          final WebSocket ws = await WebSocketTransformer.upgrade(req);
          _attachClient(ws);
        } catch (e) {
          core.addLog(LogCategory.radio, 'error', 'WS upgrade error: $e');
        }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'device': VirtualEsp32Core.hardwareId,
          'firmware': VirtualEsp32Core.firmwareVersion,
          'ws_port': port,
          'clients': _clients.length,
        }));
        await req.response.close();
      }
    }
  }

  void _attachClient(WebSocket ws) {
    _clients.add(ws);
    core.setWsState(clients: _clients.length);
    core.addLog(LogCategory.radio, 'ok', 'NexMotor client connected (total=${_clients.length})');

    try {
      ws.add(cipherHook.encryptFrame(core.latestTelemetry));
    } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String
            ? data
            : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        if (raw.isEmpty) return;
        final Map<String, dynamic>? decoded = cipherHook.decryptFrame(raw);
        if (decoded == null) {
          core.addLog(LogCategory.crypto, 'warn', 'Malformed packet dropped');
          return;
        }
        core.handleIncomingCommand(decoded);
      },
      onDone: () {
        _clients.remove(ws);
        core.setWsState(clients: _clients.length);
        core.addLog(LogCategory.radio, 'info', 'Client disconnected (total=${_clients.length})');
      },
      onError: (_) {
        _clients.remove(ws);
        core.setWsState(clients: _clients.length);
      },
      cancelOnError: true,
    );
  }

  void broadcast(Map<String, dynamic> payload) {
    if (_clients.isEmpty) return;
    final String frame = cipherHook.encryptFrame(payload);
    for (final WebSocket ws in _clients.toList()) {
      try {
        if (ws.readyState == WebSocket.open) {
          ws.add(frame);
        } else {
          _clients.remove(ws);
        }
      } catch (_) {
        _clients.remove(ws);
      }
    }
    if (core.connectedClientCount != _clients.length) {
      core.setWsState(clients: _clients.length);
    }
  }

  Future<void> refreshIp() async {
    final String ip = await detectLocalIp();
    core.setWsState(ip: ip);
  }

  Future<void> stop() async {
    core.onImmediateBroadcast = null;
    for (final WebSocket ws in _clients.toList()) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _clients.clear();
    final HttpServer? s = _server;
    _server = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
    }
    core.setWsState(running: false, clients: 0);
    core.addLog(LogCategory.radio, 'info', 'WS server stopped');
  }
}
'''

FILES["lib/screens/provisioning_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../comms/local_ws_server.dart';
import '../core/virtual_esp32_core.dart';
import '../theme/bench_theme.dart';

class ProvisioningScreen extends StatelessWidget {
  const ProvisioningScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final VirtualEsp32Core core = context.watch<VirtualEsp32Core>();
    final LocalWsServer ws = context.read<LocalWsServer>();
    final String endpoint = '${core.localIp}:${LocalWsServer.port}';
    final String qrPayload =
        '{"id":"${VirtualEsp32Core.hardwareId}","ws":"ws://$endpoint"}';

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _PanelCard(
          title: 'Chip Identity & Boot State',
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      VirtualEsp32Core.hardwareId,
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'FW: ${VirtualEsp32Core.firmwareVersion} • ${core.lastBootReason}',
                      style: const TextStyle(fontSize: 11, color: BenchColors.textMuted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        _Badge(
                          label: core.paired ? 'PAIRED' : 'UNPROVISIONED',
                          color: core.paired ? BenchColors.emerald : BenchColors.amber,
                        ),
                        _Badge(
                          label: 'PART: ${core.activePartition}',
                          color: BenchColors.cyan,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: QrImageView(
                  data: qrPayload,
                  version: QrVersions.auto,
                  size: 96,
                  backgroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _PanelCard(
          title: 'Local Wi-Fi WebSocket Server (Port 81)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'ws://$endpoint',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: BenchColors.cyan,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                core.wsServerRunning
                    ? 'Connected clients: ${core.connectedClientCount} • Mode: PLAIN_JSON'
                    : 'Server stopped',
                style: const TextStyle(fontSize: 12, color: BenchColors.textMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () {
                      if (core.wsServerRunning) {
                        ws.stop();
                      } else {
                        ws.start();
                      }
                    },
                    icon: Icon(core.wsServerRunning ? Icons.stop : Icons.play_arrow, size: 18),
                    label: Text(core.wsServerRunning ? 'Stop Server' : 'Start Server'),
                  ),
                  OutlinedButton.icon(
                    onPressed: ws.refreshIp,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Refresh IP'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _PanelCard(
          title: 'BLE / LoRa Radio Role (Phase 2 Native Ready)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SegmentedButton<RadioTargetMode>(
                segments: const <ButtonSegment<RadioTargetMode>>[
                  ButtonSegment<RadioTargetMode>(
                    value: RadioTargetMode.bleA001,
                    label: Text('Direct BLE (A001)'),
                    icon: Icon(Icons.bluetooth),
                  ),
                  ButtonSegment<RadioTargetMode>(
                    value: RadioTargetMode.loraA002,
                    label: Text('LoRa Bridge (A002)'),
                    icon: Icon(Icons.cell_tower),
                  ),
                ],
                selected: <RadioTargetMode>{core.radioMode},
                onSelectionChanged: (Set<RadioTargetMode> s) {
                  core.setRadioMode(s.first);
                },
              ),
              const SizedBox(height: 8),
              const Text(
                'Native Kotlin GATT Peripheral (A001/A002/A003/A004) plugs in during Phase 2. Phase 1 uses real Local Wi-Fi WebSocket on port 81.',
                style: TextStyle(fontSize: 11, color: BenchColors.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _PanelCard(
          title: 'Danger Zone',
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Erase NVS flash, reset counters, and return chip to UNPROVISIONED.',
                  style: TextStyle(fontSize: 11.5, color: BenchColors.textMuted),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: BenchColors.rose),
                onPressed: () async {
                  await core.factoryResetBoot();
                },
                child: const Text('Wipe NVS'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PanelCard extends StatelessWidget {
  const _PanelCard({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: BenchColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BenchColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: BenchColors.textMuted,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: color),
      ),
    );
  }
}
'''

FILES["lib/screens/raw_sensor_bench_screen.dart"] = r'''import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/adc_physics.dart';
import '../core/virtual_esp32_core.dart';
import '../theme/bench_theme.dart';

class RawSensorBenchScreen extends StatefulWidget {
  const RawSensorBenchScreen({super.key});

  @override
  State<RawSensorBenchScreen> createState() => _RawSensorBenchScreenState();
}

class _RawSensorBenchScreenState extends State<RawSensorBenchScreen> {
  String _selectedNtcId = 'contactor';

  @override
  Widget build(BuildContext context) {
    final VirtualEsp32Core core = context.watch<VirtualEsp32Core>();
    final ZmptAnalysis z = core.latestZmpt;
    final int selectedAdc = core.ntcAdcCounts[_selectedNtcId] ?? tempCToNtcAdc(32.0);
    final double selectedTemp = core.tempCForChannel(_selectedNtcId);
    final String seqLabel = !z.isPhaseHealthy
        ? 'GATED (Phase Missing)'
        : (z.reverseSequence ? 'REVERSE (-)' : 'R-Y-B (+)');
    final Color seqColor = !z.isPhaseHealthy
        ? BenchColors.amber
        : (z.reverseSequence ? BenchColors.rose : BenchColors.emerald);

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _BenchBox(
          title: '3-Phase ZMPT101B Raw Waveform Lab (0-4095 ADC)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                height: 112,
                width: double.infinity,
                child: CustomPaint(painter: _ScopePainter(z.samples)),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'LL: ${z.vrLL.toStringAsFixed(0)}/${z.vyLL.toStringAsFixed(0)}/${z.vbLL.toStringAsFixed(0)}V',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'Seq: ${z.sequenceFactor}  $seqLabel',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: seqColor),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  ActionChip(label: const Text('Normal 3-Ph'), onPressed: () => core.setZmptPreset('NORMAL')),
                  ActionChip(label: const Text('Single-Ph'), onPressed: () => core.setZmptPreset('SINGLE_PHASE')),
                  ActionChip(label: const Text('Grid Cut'), onPressed: () => core.setZmptPreset('GRID_CUT')),
                  ActionChip(label: const Text('Reverse R-B-Y'), onPressed: () => core.setZmptPreset('REVERSE')),
                ],
              ),
              _RawSlider(
                label: 'ZMPT-R Peak ADC',
                valueText: '${core.zmptPeakR} (${zmptPeakToVoltsLL(core.zmptPeakR).toStringAsFixed(0)}V LL)',
                value: core.zmptPeakR.toDouble(),
                min: 0,
                max: 1850,
                onChanged: (double v) { core.zmptPeakR = v.round(); core.triggerRefresh(); },
              ),
              _RawSlider(
                label: 'ZMPT-Y Peak ADC',
                valueText: '${core.zmptPeakY} (${zmptPeakToVoltsLL(core.zmptPeakY).toStringAsFixed(0)}V LL)',
                value: core.zmptPeakY.toDouble(),
                min: 0,
                max: 1850,
                onChanged: (double v) { core.zmptPeakY = v.round(); core.triggerRefresh(); },
              ),
              _RawSlider(
                label: 'ZMPT-B Peak ADC',
                valueText: '${core.zmptPeakB} (${zmptPeakToVoltsLL(core.zmptPeakB).toStringAsFixed(0)}V LL)',
                value: core.zmptPeakB.toDouble(),
                min: 0,
                max: 1850,
                onChanged: (double v) { core.zmptPeakB = v.round(); core.triggerRefresh(); },
              ),
              _RawSlider(
                label: '3rd Harmonic',
                valueText: '${core.harmonic3Pct.toStringAsFixed(1)}%',
                value: core.harmonic3Pct,
                min: 0,
                max: 35,
                onChanged: (double v) { core.harmonic3Pct = v; core.triggerRefresh(); },
              ),
              _RawSlider(
                label: '5th Harmonic / Noise',
                valueText: '${core.harmonic5Pct.toStringAsFixed(1)}% / ${core.adcNoiseCounts.round()}c',
                value: core.adcNoiseCounts,
                min: 0,
                max: 180,
                onChanged: (double v) {
                  core.adcNoiseCounts = v;
                  core.harmonic5Pct = (v / 180.0) * 20.0;
                  core.triggerRefresh();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _BenchBox(
          title: 'Motor Relay, CT Load & Water Pipeline',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () {
                      if (core.isMotorRunning) {
                        core.stopMotor(reason: 'PANEL_BTN');
                      } else {
                        core.tryStartMotor(source: 'PANEL_BTN');
                      }
                    },
                    icon: Icon(core.isMotorRunning ? Icons.stop : Icons.play_arrow, size: 18),
                    label: Text(core.isMotorRunning ? 'Stop Motor' : 'Start Motor'),
                  ),
                  OutlinedButton(
                    onPressed: core.triggerEmergencyStop,
                    child: const Text('E-Stop (5m)'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto-Physics Load & Pressure', style: TextStyle(fontSize: 12.5)),
                value: core.autoPhysics,
                onChanged: (bool v) { core.autoPhysics = v; core.triggerRefresh(); },
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <String>['NORMAL', 'DRY_RUN', 'OVERLOAD', 'VALVE_CLOSED', 'PIPE_LEAK']
                    .map((String p) => ChoiceChip(
                          label: Text(p, style: const TextStyle(fontSize: 10.5)),
                          selected: core.autoPhysicsPreset == p,
                          onSelected: (_) { core.autoPhysicsPreset = p; core.triggerRefresh(); },
                        ))
                    .toList(),
              ),
              _RawSlider(
                label: 'CT Raw ADC',
                valueText: '${core.ctAdcCount} (${core.currentAmps.toStringAsFixed(2)}A)',
                value: core.ctAdcCount.toDouble(),
                min: 0,
                max: 4095,
                onChanged: (double v) {
                  core.autoPhysics = false;
                  core.ctAdcCount = v.round();
                  core.triggerRefresh();
                },
              ),
              _RawSlider(
                label: 'Pressure Raw ADC',
                valueText: '${core.pressureAdcCount} (${core.pressurePsi.toStringAsFixed(1)} PSI)',
                value: core.pressureAdcCount.toDouble(),
                min: 0,
                max: 4095,
                onChanged: (double v) {
                  core.autoPhysics = false;
                  core.pressureAdcCount = v.round();
                  core.triggerRefresh();
                },
              ),
              if (core.bypassRemainingSec > 0)
                Text(
                  'Min-PSI startup bypass active: ${core.bypassRemainingSec}s left',
                  style: const TextStyle(fontSize: 11, color: BenchColors.amber),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _BenchBox(
          title: 'Thermal NTC Matrix (11 Terminals, Trip >= 70°C)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: kNtcChannels.map((NtcChannelDef ch) {
                  final double t = core.tempCForChannel(ch.id);
                  final bool hot = t >= VirtualEsp32Core.overheatThresholdC;
                  return ChoiceChip(
                    label: Text(
                      '${ch.shortLabel} ${t.toStringAsFixed(0)}°',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: hot ? BenchColors.rose : BenchColors.textPrimary,
                      ),
                    ),
                    selected: _selectedNtcId == ch.id,
                    onSelected: (_) => setState(() => _selectedNtcId = ch.id),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              _RawSlider(
                label: 'NTC [$_selectedNtcId]',
                valueText: '${selectedTemp.toStringAsFixed(1)}°C (ADC $selectedAdc)',
                value: selectedTemp.clamp(25.0, 95.0),
                min: 25,
                max: 95,
                onChanged: (double degC) {
                  core.ntcAdcCounts[_selectedNtcId] = tempCToNtcAdc(degC);
                  core.triggerRefresh();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _BenchBox(
          title: 'Physical Security & Panel GPIOs (HIGH = Healthy)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  _GpioChip('S1', core.screw1, (bool v) { core.screw1 = v; core.triggerRefresh(); }),
                  _GpioChip('S2', core.screw2, (bool v) { core.screw2 = v; core.triggerRefresh(); }),
                  _GpioChip('S3', core.screw3, (bool v) { core.screw3 = v; core.triggerRefresh(); }),
                  _GpioChip('S4', core.screw4, (bool v) { core.screw4 = v; core.triggerRefresh(); }),
                  _GpioChip('Mesh', core.meshIntact, (bool v) { core.meshIntact = v; core.triggerRefresh(); }),
                  _GpioChip('Cable', core.cableIntact, (bool v) { core.cableIntact = v; core.triggerRefresh(); }),
                  _GpioChip('Isolator', core.isolator, (bool v) { core.isolator = v; core.triggerRefresh(); }),
                  _GpioChip('Fuse-R', core.fuseR, (bool v) { core.fuseR = v; core.triggerRefresh(); }),
                  _GpioChip('Fuse-Y', core.fuseY, (bool v) { core.fuseY = v; core.triggerRefresh(); }),
                  _GpioChip('Fuse-B', core.fuseB, (bool v) { core.fuseB = v; core.triggerRefresh(); }),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: BenchColors.emerald),
                onPressed: core.repairAllAndClearLock,
                icon: const Icon(Icons.build_circle_outlined, size: 18),
                label: const Text('Repair All & Clear Safety Lock'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BenchBox extends StatelessWidget {
  const _BenchBox({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: BenchColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BenchColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: BenchColors.textMuted),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _RawSlider extends StatelessWidget {
  const _RawSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(label, style: const TextStyle(fontSize: 11.5, color: BenchColors.textMuted)),
            Text(valueText, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
          ],
        ),
        Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
      ],
    );
  }
}

class _GpioChip extends StatelessWidget {
  const _GpioChip(this.label, this.isHigh, this.onToggle);
  final String label;
  final bool isHigh;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(
        '$label: ${isHigh ? "HI" : "LO"}',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: isHigh ? BenchColors.emerald : BenchColors.rose,
        ),
      ),
      selected: isHigh,
      onSelected: onToggle,
    );
  }
}

class _ScopePainter extends CustomPainter {
  const _ScopePainter(this.samples);
  final RawWaveformSet samples;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint bgPaint = Paint()..color = BenchColors.bg;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)), bgPaint);
    final Paint midPaint = Paint()..color = BenchColors.border..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, size.height / 2), Offset(size.width, size.height / 2), midPaint);

    void drawWave(List<int> raw, Color color) {
      if (raw.isEmpty) return;
      final Path path = Path();
      for (int i = 0; i < raw.length; i++) {
        final double x = (i / math.max(1, raw.length - 1)) * size.width;
        final double y = size.height - ((raw[i].clamp(0, kAdcMax) / kAdcMax) * size.height);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final Paint line = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.7;
      canvas.drawPath(path, line);
    }

    drawWave(samples.rawR, BenchColors.rose);
    drawWave(samples.rawY, BenchColors.amber);
    drawWave(samples.rawB, BenchColors.cyan);
  }

  @override
  bool shouldRepaint(covariant _ScopePainter oldDelegate) => true;
}
'''

FILES["lib/screens/serial_monitor_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/adc_physics.dart';
import '../core/virtual_esp32_core.dart';
import '../theme/bench_theme.dart';

class SerialMonitorScreen extends StatefulWidget {
  const SerialMonitorScreen({super.key});

  @override
  State<SerialMonitorScreen> createState() => _SerialMonitorScreenState();
}

class _SerialMonitorScreenState extends State<SerialMonitorScreen> {
  LogCategory? _filter;
  bool _paused = false;
  List<SerialLogEntry> _frozen = <SerialLogEntry>[];

  Color _catColor(LogCategory c) {
    switch (c) {
      case LogCategory.safety:
        return BenchColors.rose;
      case LogCategory.zmpt:
        return BenchColors.cyan;
      case LogCategory.radio:
        return BenchColors.emerald;
      case LogCategory.nvs:
        return BenchColors.amber;
      case LogCategory.crypto:
        return BenchColors.violet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final VirtualEsp32Core core = context.watch<VirtualEsp32Core>();
    final List<SerialLogEntry> source = _paused ? _frozen : core.logs;
    final List<SerialLogEntry> visible = _filter == null
        ? source
        : source.where((SerialLogEntry e) => e.category == _filter).toList();
    final ZmptAnalysis z = core.latestZmpt;

    return Column(
      children: <Widget>[
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: BenchColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BenchColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'RAW ADC  -> R:${z.samples.rawR.first} Y:${z.samples.rawY.first} B:${z.samples.rawB.first} | CT:${core.ctAdcCount} | PSI:${core.pressureAdcCount}',
                style: const TextStyle(fontSize: 10.5, color: BenchColors.textMuted),
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 3),
              Text(
                'CALC OUT -> ${z.vrLL.toStringAsFixed(0)}/${z.vyLL.toStringAsFixed(0)}/${z.vbLL.toStringAsFixed(0)}V LL | Seq:${z.sequenceFactor} | ${core.pressurePsi.toStringAsFixed(1)} PSI | Max:${core.maxPanelTemp.toStringAsFixed(1)}°C',
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: BenchColors.cyan),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: <Widget>[
              ChoiceChip(
                label: const Text('ALL', style: TextStyle(fontSize: 10.5)),
                selected: _filter == null,
                onSelected: (_) => setState(() => _filter = null),
              ),
              const SizedBox(width: 6),
              ...LogCategory.values.map((LogCategory cat) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(cat.name.toUpperCase(), style: const TextStyle(fontSize: 10.5)),
                      selected: _filter == cat,
                      onSelected: (_) => setState(() => _filter = cat),
                    ),
                  )),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _paused = !_paused;
                    if (_paused) _frozen = List<SerialLogEntry>.from(core.logs);
                  });
                },
                icon: Icon(_paused ? Icons.play_arrow : Icons.pause, size: 16),
                label: Text(_paused ? 'Resume' : 'Pause', style: const TextStyle(fontSize: 11.5)),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final String text = visible
                      .map((SerialLogEntry e) => '[${e.timestamp}][${e.category.name.toUpperCase()}] ${e.message}')
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Serial logs copied')),
                  );
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy', style: TextStyle(fontSize: 11.5)),
              ),
              const Spacer(),
              TextButton(onPressed: core.clearLogs, child: const Text('Clear')),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF05070B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: BenchColors.border),
            ),
            child: visible.isEmpty
                ? const Center(
                    child: Text('No matching logs', style: TextStyle(fontSize: 12, color: BenchColors.textMuted)),
                  )
                : ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (BuildContext ctx, int idx) {
                      final SerialLogEntry e = visible[idx];
                      final Color c = _catColor(e.category);
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.5),
                        child: Text(
                          '[${e.timestamp}] [${e.category.name.toUpperCase()}] ${e.message}',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: e.severity == 'error' ? BenchColors.rose : c,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}
'''

FILES["lib/screens/internals_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/virtual_esp32_core.dart';
import '../theme/bench_theme.dart';

class InternalsScreen extends StatelessWidget {
  const InternalsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final VirtualEsp32Core core = context.watch<VirtualEsp32Core>();
    final Map<String, double> sram = core.sramBreakdownKb;
    final double usedKb = 512.0 - (sram['free'] ?? 0.0);
    final double otaPct = core.otaChunksReceived / core.otaTotalChunks;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _InternalsCard(
          title: 'Dual-Core Timing (Core 0 Comms / Core 1 Safety)',
          child: Column(
            children: <Widget>[
              _LoadBar('Core 0 (Wi-Fi/WS/Crypto)', core.core0LoopUs / 500.0,
                  '${core.core0LoopUs} µs (±${core.core0JitterUs} µs)', BenchColors.cyan),
              const SizedBox(height: 8),
              _LoadBar('Core 1 (ZMPT ADC/Safety)', core.core1LoopUs / 500.0,
                  '${core.core1LoopUs} µs (±${core.core1JitterUs} µs)', BenchColors.emerald),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _InternalsCard(
          title: '512 KB SRAM Budget (${usedKb.toStringAsFixed(1)} KB used)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 18,
                  child: Row(
                    children: <Widget>[
                      _Seg(sram['waveform'] ?? 0, BenchColors.cyan),
                      _Seg(sram['telemetry'] ?? 0, BenchColors.emerald),
                      _Seg(sram['seqRing'] ?? 0, BenchColors.violet),
                      _Seg(sram['heapStack'] ?? 0, BenchColors.amber),
                      _Seg(sram['free'] ?? 0, BenchColors.border),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Wave ${sram['waveform']} KB • Telem ${sram['telemetry']} KB • Ring ${sram['seqRing']} KB • Stack ${sram['heapStack']} KB • Free ${sram['free']} KB',
                style: const TextStyle(fontSize: 10.5, color: BenchColors.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _InternalsCard(
          title: 'NVS Flash Storage & Wear Counter',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Total Flash Writes: ${core.nvsWriteCount}',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: BenchColors.amber),
                  ),
                  TextButton(
                    onPressed: core.commitRuntimeCountersToNvs,
                    child: const Text('Flush Counters'),
                  ),
                ],
              ),
              ...core.nvsSnapshot.entries.map((MapEntry<String, Object> e) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(e.key, style: const TextStyle(fontSize: 11.5, color: BenchColors.textMuted)),
                        Text(e.value.toString(), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  )),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _InternalsCard(
          title: 'Dual-Partition OTA & Auto-Rollback',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _PartitionBox(
                      name: 'ota_0',
                      active: core.activePartition == 'ota_0',
                      status: core.activePartition == 'ota_0' ? core.otaStatus : 'STANDBY',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PartitionBox(
                      name: 'ota_1',
                      active: core.activePartition == 'ota_1',
                      status: core.activePartition == 'ota_1' ? core.otaStatus : 'STANDBY',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: otaPct, minHeight: 8),
              const SizedBox(height: 4),
              Text(
                'Chunks: ${core.otaChunksReceived}/${core.otaTotalChunks} • Battery: ${core.batteryPercent}%'
                '${core.otaLockRemainingSec > 0 ? " • OTA_LOCK ${core.otaLockRemainingSec}s" : ""}'
                '${core.rollbackRemainingSec > 0 ? " • Rollback check ${core.rollbackRemainingSec}s" : ""}',
                style: const TextStyle(fontSize: 11, color: BenchColors.textMuted),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Inject Boot Failure (Test 30s Rollback)', style: TextStyle(fontSize: 12)),
                value: core.injectBootFailure,
                onChanged: (bool v) { core.injectBootFailure = v; core.triggerRefresh(); },
              ),
              FilledButton(
                onPressed: core.otaRunning ? core.pauseOta : core.startOrResumeOta,
                child: Text(core.otaRunning ? 'Pause OTA' : 'Start / Resume OTA'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InternalsCard extends StatelessWidget {
  const _InternalsCard({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: BenchColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BenchColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: BenchColors.textMuted)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _LoadBar extends StatelessWidget {
  const _LoadBar(this.label, this.ratio, this.meta, this.color);
  final String label;
  final double ratio;
  final String meta;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(label, style: const TextStyle(fontSize: 11.5)),
            Text(meta, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: ratio.clamp(0.0, 1.0), minHeight: 7, color: color, backgroundColor: BenchColors.border),
      ],
    );
  }
}

class _Seg extends StatelessWidget {
  const _Seg(this.kb, this.color);
  final double kb;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final int flex = (kb * 10).round().clamp(1, 5120);
    return Expanded(flex: flex, child: Container(color: color));
  }
}

class _PartitionBox extends StatelessWidget {
  const _PartitionBox({required this.name, required this.active, required this.status});
  final String name;
  final bool active;
  final String status;

  @override
  Widget build(BuildContext context) {
    final Color c = active ? BenchColors.emerald : BenchColors.border;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: BenchColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c, width: active ? 1.5 : 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(
            active ? 'ACTIVE' : 'STANDBY',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: active ? BenchColors.emerald : BenchColors.textMuted),
          ),
          const SizedBox(height: 4),
          Text(status, style: const TextStyle(fontSize: 10.5, color: BenchColors.textMuted), overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}
'''

FILES["lib/main.dart"] = r'''import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'comms/local_ws_server.dart';
import 'core/virtual_esp32_core.dart';
import 'screens/internals_screen.dart';
import 'screens/provisioning_screen.dart';
import 'screens/raw_sensor_bench_screen.dart';
import 'screens/serial_monitor_screen.dart';
import 'theme/bench_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
  ]);
  runApp(const VirtualEsp32App());
}

class VirtualEsp32App extends StatefulWidget {
  const VirtualEsp32App({super.key, this.autoStartServer = true});
  final bool autoStartServer;

  @override
  State<VirtualEsp32App> createState() => _VirtualEsp32AppState();
}

class _VirtualEsp32AppState extends State<VirtualEsp32App> {
  late final VirtualEsp32Core _core;
  late final LocalWsServer _wsServer;

  @override
  void initState() {
    super.initState();
    _core = VirtualEsp32Core();
    _wsServer = LocalWsServer(core: _core);
    _core.init().then((_) {
      if (widget.autoStartServer && mounted) {
        _wsServer.start();
      }
    });
  }

  @override
  void dispose() {
    _wsServer.stop();
    _core.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <ChangeNotifierProvider<VirtualEsp32Core>>[
        ChangeNotifierProvider<VirtualEsp32Core>.value(value: _core),
      ],
      child: Provider<LocalWsServer>.value(
        value: _wsServer,
        child: MaterialApp(
          title: 'Virtual ESP32-S3',
          debugShowCheckedModeBanner: false,
          theme: buildBenchTheme(),
          home: const _BenchShell(),
        ),
      ),
    );
  }
}

class _BenchShell extends StatefulWidget {
  const _BenchShell();

  @override
  State<_BenchShell> createState() => _BenchShellState();
}

class _BenchShellState extends State<_BenchShell> {
  int _tab = 0;

  static const List<Widget> _pages = <Widget>[
    ProvisioningScreen(),
    RawSensorBenchScreen(),
    SerialMonitorScreen(),
    InternalsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            const _TopHardwareStrip(),
            Expanded(child: IndexedStack(index: _tab, children: _pages)),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.qr_code_2), label: 'Provision'),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Sensors'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Serial'),
          NavigationDestination(icon: Icon(Icons.memory), label: 'Internals'),
        ],
      ),
    );
  }
}

class _TopHardwareStrip extends StatelessWidget {
  const _TopHardwareStrip();

  @override
  Widget build(BuildContext context) {
    final VirtualEsp32Core core = context.watch<VirtualEsp32Core>();
    final Color relayColor = core.safetyLock
        ? BenchColors.rose
        : (core.isMotorRunning ? BenchColors.emerald : BenchColors.slate);
    final String relayLabel =
        core.safetyLock ? 'LOCK' : (core.isMotorRunning ? 'RELAY' : 'OFF');
    final Color wifiColor = core.connectedClientCount > 0
        ? BenchColors.emerald
        : (core.wsServerRunning ? BenchColors.amber : BenchColors.slate);

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: const BoxDecoration(
        color: BenchColors.surface,
        border: Border(bottom: BorderSide(color: BenchColors.border)),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              _HwBtn(label: 'EN', onTap: () => core.softRebootEn()),
              const SizedBox(width: 6),
              _HwBtn(
                label: 'BOOT',
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Long-press BOOT for Factory Reset')),
                  );
                },
                onLongPress: () => core.factoryResetBoot(),
              ),
              const Spacer(),
              _LedDot('PWR', BenchColors.emerald),
              const SizedBox(width: 8),
              _LedDot(relayLabel, relayColor),
              const SizedBox(width: 8),
              _LedDot('BLE', BenchColors.slate),
              const SizedBox(width: 8),
              _LedDot('Wi-Fi', wifiColor),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Text(
                'LiFePO4 ${core.batteryVoltage.toStringAsFixed(2)}V (${core.batteryPercent}%)',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: core.batteryPercent < 30 ? BenchColors.rose : BenchColors.textMuted,
                ),
              ),
              Expanded(
                child: Slider(
                  value: core.batteryVoltage.clamp(2.50, 3.65),
                  min: 2.50,
                  max: 3.65,
                  onChanged: (double v) { core.batteryVoltage = v; core.triggerRefresh(); },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HwBtn extends StatelessWidget {
  const _HwBtn({required this.label, required this.onTap, this.onLongPress});
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: BenchColors.surfaceAlt,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: BenchColors.border),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
      ),
    );
  }
}

class _LedDot extends StatelessWidget {
  const _LedDot(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 5)],
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700)),
      ],
    );
  }
}
'''

FILES["test/widget_test.dart"] = r'''import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtual_esp32_app/main.dart';

void main() {
  testWidgets('Virtual ESP32-S3 shell renders', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const VirtualEsp32App(autoStartServer: false));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('ESP32-NEX-8842'), findsOneWidget);
  });
}
'''

def patch_android_manifest() -> None:
    path = BASE / "android/app/src/main/AndroidManifest.xml"
    if not path.exists():
        print("[SKIP] AndroidManifest.xml not found")
        return
    txt = path.read_text(encoding="utf-8")
    perms = [
        '    <uses-permission android:name="android.permission.INTERNET" />',
        '    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />',
        '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />',
        '    <uses-permission android:name="android.permission.WAKE_LOCK" />',
    ]
    missing = [p for p in perms if p.strip() not in txt]
    if missing:
        txt = re.sub(r"(<manifest[^>]*>\s*)", r"\1" + "\n".join(missing) + "\n", txt, count=1)
    txt = re.sub(r'android:label="[^"]*"', 'android:label="Virtual ESP32-S3"', txt, count=1)
    if "usesCleartextTraffic" not in txt:
        txt = re.sub(
            r"(<application\b[^>]*)(>)",
            r'\1\n        android:usesCleartextTraffic="true"\2',
            txt,
            count=1,
            flags=re.S,
        )
    path.write_text(txt, encoding="utf-8")
    print(f"[PATCHED] {path}")

def patch_gradle() -> None:
    kts = BASE / "android/app/build.gradle.kts"
    groovy = BASE / "android/app/build.gradle"
    if kts.exists():
        txt = kts.read_text(encoding="utf-8")
        if "arm64-v8a" not in txt:
            txt = re.sub(
                r"(defaultConfig\s*\{)",
                r'\1\n        ndk {\n            abiFilters += listOf("arm64-v8a")\n        }',
                txt,
                count=1,
            )
            kts.write_text(txt, encoding="utf-8")
            print(f"[PATCHED] {kts}")
    elif groovy.exists():
        txt = groovy.read_text(encoding="utf-8")
        if "arm64-v8a" not in txt:
            txt = re.sub(
                r"(defaultConfig\s*\{)",
                r'\1\n        ndk {\n            abiFilters "arm64-v8a"\n        }',
                txt,
                count=1,
            )
            groovy.write_text(txt, encoding="utf-8")
            print(f"[PATCHED] {groovy}")

def main() -> None:
    for rel, content in FILES.items():
        dest = BASE / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(content, encoding="utf-8")
        print(f"[WROTE] {dest}")
    patch_android_manifest()
    patch_gradle()
    print("[DONE] Phase-1 Virtual ESP32-S3 files ready.")

if __name__ == "__main__":
    main()

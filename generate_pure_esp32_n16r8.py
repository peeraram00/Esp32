#!/usr/bin/env python3
"""
Pure ESP32-S3-WROOM-1-N16R8 Hardware Replica (Black-Box Chip, ZERO sensor sliders).
- Port 82: Virtual Wire Tunnel (ws://127.0.0.1:82/ws + GET /pins) for external Chrome Sensor Bench.
- Port 81: NexMotor Offline Wi-Fi WebSocket Server (exact telemetry JSON keys).
"""
from pathlib import Path
import shutil

BASE = Path("virtual_esp32_app")
FILES: dict[str, str] = {}

FILES["lib/theme/chip_theme.dart"] = r'''import 'package:flutter/material.dart';

class ChipColors {
  static const Color bg = Color(0xFF070A0F);
  static const Color surface = Color(0xFF0F151E);
  static const Color surfaceAlt = Color(0xFF151E2B);
  static const Color border = Color(0xFF223044);
  static const Color textPrimary = Color(0xFFE6EDF3);
  static const Color textMuted = Color(0xFF8899AE);
  static const Color cyan = Color(0xFF06B6D4);
  static const Color emerald = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color rose = Color(0xFFF43F5E);
  static const Color violet = Color(0xFFA78BFA);
  static const Color slate = Color(0xFF475569);
}

ThemeData buildChipTheme() {
  const ColorScheme scheme = ColorScheme.dark(
    primary: ChipColors.cyan,
    secondary: ChipColors.emerald,
    error: ChipColors.rose,
    surface: ChipColors.surface,
    onPrimary: Color(0xFF041318),
    onSecondary: Color(0xFF051A13),
    onError: Colors.white,
    onSurface: ChipColors.textPrimary,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: ChipColors.bg,
    dividerColor: ChipColors.border,
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: ChipColors.surface,
      indicatorColor: Color(0xFF132E3A),
      surfaceTintColor: Colors.transparent,
      height: 62,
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
  String get modeLabel => 'PLAIN_JSON (Phase 2 AES-256-GCM ready)';

  @override
  String encryptFrame(Map<String, dynamic> payload) => jsonEncode(payload);

  @override
  Map<String, dynamic>? decryptFrame(String rawMessage) {
    try {
      final Object? decoded = jsonDecode(rawMessage);
      if (decoded is Map) {
        final Map<String, dynamic> out = <String, dynamic>{};
        decoded.forEach((Object? k, Object? v) {
          if (k != null) out[k.toString()] = v;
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

FILES["lib/hardware/esp32_s3_n16r8_pins.dart"] = r'''enum PinCategory {
  adc1In,
  gpioIn,
  gpioOut,
  flashLocked,
  psramLocked,
  system,
  spare,
}

class Esp32PinSpec {
  const Esp32PinSpec({
    required this.gpio,
    required this.hwName,
    required this.netLabel,
    required this.category,
  });

  final int gpio;
  final String hwName;
  final String netLabel;
  final PinCategory category;

  bool get isLocked =>
      category == PinCategory.flashLocked || category == PinCategory.psramLocked;
}

/// Complete real ESP32-S3-WROOM-1-N16R8 GPIO map (GPIO0..GPIO48).
/// GPIO26..32 = Internal 16MB SPI Flash; GPIO33..37 = Internal 8MB Octal (OPI) PSRAM.
const List<Esp32PinSpec> kEsp32S3N16R8Pins = <Esp32PinSpec>[
  Esp32PinSpec(gpio: 0, hwName: 'GPIO0 / BOOT', netLabel: 'STRAPPING_BOOT', category: PinCategory.system),
  Esp32PinSpec(gpio: 1, hwName: 'ADC1_CH0', netLabel: 'ZMPT_PHASE_R', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 2, hwName: 'ADC1_CH1', netLabel: 'ZMPT_PHASE_Y', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 3, hwName: 'ADC1_CH2', netLabel: 'ZMPT_PHASE_B', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 4, hwName: 'ADC1_CH3', netLabel: 'CT_MOTOR_AMPS', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 5, hwName: 'ADC1_CH4', netLabel: 'WATER_PSI_ADC', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 6, hwName: 'ADC1_CH5', netLabel: 'NTC_MUX_SIG', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 7, hwName: 'ADC1_CH6', netLabel: 'LIFEPO4_VBAT', category: PinCategory.adc1In),
  Esp32PinSpec(gpio: 8, hwName: 'GPIO8', netLabel: 'LID_SCREW_1', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 9, hwName: 'GPIO9', netLabel: 'LID_SCREW_2', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 10, hwName: 'GPIO10', netLabel: 'LID_SCREW_3', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 11, hwName: 'GPIO11', netLabel: 'LID_SCREW_4', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 12, hwName: 'GPIO12', netLabel: 'COPPER_MESH', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 13, hwName: 'GPIO13', netLabel: 'SUB_CABLE_OK', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 14, hwName: 'GPIO14', netLabel: 'MAIN_ISOLATOR', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 15, hwName: 'GPIO15', netLabel: 'FUSE_R_SENSE', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 16, hwName: 'GPIO16', netLabel: 'FUSE_Y_SENSE', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 17, hwName: 'GPIO17', netLabel: 'FUSE_B_SENSE', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 18, hwName: 'GPIO18', netLabel: 'HW_ESTOP_BTN', category: PinCategory.gpioIn),
  Esp32PinSpec(gpio: 19, hwName: 'USB_D-', netLabel: 'USB_OTG_DM', category: PinCategory.system),
  Esp32PinSpec(gpio: 20, hwName: 'USB_D+', netLabel: 'USB_OTG_DP', category: PinCategory.system),
  Esp32PinSpec(gpio: 21, hwName: 'GPIO21', netLabel: 'RELAY_COIL_OUT', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 26, hwName: 'SPICS1', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 27, hwName: 'SPIHD', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 28, hwName: 'SPIWP', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 29, hwName: 'SPICS0', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 30, hwName: 'SPICLK', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 31, hwName: 'SPIQ', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 32, hwName: 'SPID', netLabel: 'FLASH_16MB', category: PinCategory.flashLocked),
  Esp32PinSpec(gpio: 33, hwName: 'SPIIO4', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 34, hwName: 'SPIIO5', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 35, hwName: 'SPIIO6', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 36, hwName: 'SPIIO7', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 37, hwName: 'SPIDQS', netLabel: 'OPI_PSRAM_8MB', category: PinCategory.psramLocked),
  Esp32PinSpec(gpio: 38, hwName: 'GPIO38', netLabel: 'FAULT_LOCK_LED', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 39, hwName: 'GPIO39', netLabel: 'NTC_MUX_S0', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 40, hwName: 'GPIO40', netLabel: 'NTC_MUX_S1', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 41, hwName: 'GPIO41', netLabel: 'NTC_MUX_S2', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 42, hwName: 'GPIO42', netLabel: 'NTC_MUX_S3', category: PinCategory.gpioOut),
  Esp32PinSpec(gpio: 43, hwName: 'U0TXD', netLabel: 'UART0_SERIAL_TX', category: PinCategory.system),
  Esp32PinSpec(gpio: 44, hwName: 'U0RXD', netLabel: 'UART0_SERIAL_RX', category: PinCategory.system),
  Esp32PinSpec(gpio: 45, hwName: 'GPIO45', netLabel: 'SPARE_IO45', category: PinCategory.spare),
  Esp32PinSpec(gpio: 46, hwName: 'GPIO46', netLabel: 'SPARE_IO46', category: PinCategory.spare),
  Esp32PinSpec(gpio: 47, hwName: 'GPIO47', netLabel: 'LORA_DIO1_IRQ', category: PinCategory.spare),
  Esp32PinSpec(gpio: 48, hwName: 'RGB_LED', netLabel: 'NEOPIXEL_STATUS', category: PinCategory.gpioOut),
];
'''

FILES["lib/core/signal_dsp.dart"] = r'''import 'dart:math' as math;

const int kAdcMax = 4095;
const int kAdcMid = 2048;
const int kSamplesPerCycle = 40; // 50 Hz = 20 ms cycle @ 500 us/sample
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

double ctAdcToAmps(int adc) => (adc.clamp(0, kAdcMax) / kAdcMax) * kCtMaxAmps;

double pressureAdcToPsi(int adc) =>
    (adc.clamp(0, kAdcMax) / kAdcMax) * kPressureMaxPsi;

int tempCToNtcAdc(double tempC) {
  final double tK = tempC + 273.15;
  final double rNtc =
      kNtcR0Ohms * math.exp(kNtcBeta * ((1.0 / tK) - (1.0 / kNtcT0Kelvin)));
  return clampAdc((rNtc / (kNtcSeriesOhms + rNtc)) * kAdcMax);
}

double ntcAdcToTempC(int adc) {
  final int safe = adc.clamp(8, kAdcMax - 8);
  final double ratio = safe / kAdcMax;
  final double rNtc = kNtcSeriesOhms * (ratio / (1.0 - ratio));
  final double invT =
      (1.0 / kNtcT0Kelvin) + (math.log(rNtc / kNtcR0Ohms) / kNtcBeta);
  return (1.0 / invT) - 273.15;
}

/// Battery ADC on GPIO7 (2.50V..3.65V mapped linearly onto 0..4095 for virtual wire)
double battAdcToVoltage(int adc) =>
    2.50 + ((adc.clamp(0, kAdcMax) / kAdcMax) * (3.65 - 2.50));

int battVoltageToAdc(double v) =>
    clampAdc(((v.clamp(2.50, 3.65) - 2.50) / (3.65 - 2.50)) * kAdcMax);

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

class ZmptDspResult {
  const ZmptDspResult({
    required this.vrLn,
    required this.vyLn,
    required this.vbLn,
    required this.vrLL,
    required this.vyLL,
    required this.vbLL,
    required this.sequenceFactor,
    required this.isGridHealthy,
    required this.isPhaseHealthy,
    required this.reverseSequence,
    required this.unbalancePct,
    required this.voltageFaultType,
    required this.voltageWarningText,
  });

  final double vrLn;
  final double vyLn;
  final double vbLn;
  final double vrLL;
  final double vyLL;
  final double vbLL;
  final int sequenceFactor;
  final bool isGridHealthy;
  final bool isPhaseHealthy;
  final bool reverseSequence;
  final double unbalancePct;
  final String voltageFaultType;
  final String voltageWarningText;
}

ZmptDspResult processZmptRawBuffer(List<int> rawR, List<int> rawY, List<int> rawB) {
  final int n = math.min(rawR.length, math.min(rawY.length, rawB.length));
  if (n < 4) {
    return const ZmptDspResult(
      vrLn: 0,
      vyLn: 0,
      vbLn: 0,
      vrLL: 0,
      vyLL: 0,
      vbLL: 0,
      sequenceFactor: 0,
      isGridHealthy: false,
      isPhaseHealthy: false,
      reverseSequence: false,
      unbalancePct: 0,
      voltageFaultType: 'GRID_OUTAGE',
      voltageWarningText: 'NO ADC SAMPLES',
    );
  }

  double sumR = 0.0, sumY = 0.0, sumB = 0.0;
  for (int i = 0; i < n; i++) {
    sumR += rawR[i];
    sumY += rawY[i];
    sumB += rawB[i];
  }
  final double dcR = sumR / n;
  final double dcY = sumY / n;
  final double dcB = sumB / n;

  double sqR = 0.0, sqY = 0.0, sqB = 0.0, crossSum = 0.0;
  double vRPrev = rawR[n - 1] - dcR;
  double vYPrev = rawY[n - 1] - dcY;

  for (int i = 0; i < n; i++) {
    final double vR = rawR[i] - dcR;
    final double vY = rawY[i] - dcY;
    final double vB = rawB[i] - dcB;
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
    vFault = 'OVER_VOLT';
    vWarn = 'OVER VOLTAGE (${maxLL.toStringAsFixed(0)}V L-L)';
  } else if (minLL < kUnderVoltLL) {
    isGridHealthy = false;
    vFault = 'UNDER_VOLT';
    vWarn = 'UNDER VOLTAGE (${minLL.toStringAsFixed(0)}V L-L)';
  } else if (unbalancePct >= kUnbalanceWarnPct) {
    isGridHealthy = false;
    vFault = 'UNBALANCE';
    vWarn = 'VOLTAGE UNBALANCE (${unbalancePct.toStringAsFixed(1)}%)';
  }

  final double rawSeq = crossSum / n;
  final int seqFactor = isPhaseHealthy ? rawSeq.round() : 0;
  final bool reverseSeq = isPhaseHealthy && rawSeq < -kSequenceDeadband;

  return ZmptDspResult(
    vrLn: vrLn,
    vyLn: vyLn,
    vbLn: vbLn,
    vrLL: vrLL,
    vyLL: vyLL,
    vbLL: vbLL,
    sequenceFactor: seqFactor,
    isGridHealthy: isGridHealthy,
    isPhaseHealthy: isPhaseHealthy,
    reverseSequence: reverseSeq,
    unbalancePct: unbalancePct,
    voltageFaultType: vFault,
    voltageWarningText: vWarn,
  );
}
'''

FILES["lib/core/esp32_s3_chip.dart"] = r'''import 'dart:async';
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
'''

FILES["lib/comms/radio_ws_server.dart"] = r'''import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/esp32_s3_chip.dart';
import 'cipher_hook.dart';

/// Port 81: Offline Wi-Fi Radio Server for the main NexMotor App.
class RadioWsServer {
  RadioWsServer({required this.chip, CipherHook? cipherHook})
      : cipherHook = cipherHook ?? PlainJsonCipherHook();

  static const int port = 81;
  final Esp32S3Chip chip;
  final CipherHook cipherHook;

  HttpServer? _server;
  final Set<WebSocket> _clients = <WebSocket>{};

  Future<String> detectLocalIp() async {
    try {
      final List<NetworkInterface> list = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final NetworkInterface iface in list) {
        final String name = iface.name.toLowerCase();
        for (final InternetAddress addr in iface.addresses) {
          final String ip = addr.address;
          fallback ??= ip;
          if (name.contains('wlan') || name.contains('ap') || name.contains('swlan') || ip.startsWith('192.168.')) {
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
      final HttpServer srv = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
      _server = srv;
      chip.onRadioBroadcast = broadcast;
      chip.setRadioState(running: true, ip: ip, clients: 0);
      chip.addLog(LogCategory.radio, 'ok', 'Radio WS online: ws://$ip:$port');
      unawaited(_listen(srv));
    } catch (e) {
      chip.addLog(LogCategory.radio, 'error', 'Port $port bind failed: $e');
      chip.setRadioState(running: false, clients: 0);
    }
  }

  Future<void> _listen(HttpServer srv) async {
    await for (final HttpRequest req in srv) {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try {
          _attach(await WebSocketTransformer.upgrade(req));
        } catch (e) {
          chip.addLog(LogCategory.radio, 'error', 'Radio WS upgrade error: $e');
        }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'module': Esp32S3Chip.moduleName,
          'serial': Esp32S3Chip.serialNumber,
          'mac': Esp32S3Chip.efuseMac,
          'radio_port': port,
        }));
        await req.response.close();
      }
    }
  }

  void _attach(WebSocket ws) {
    _clients.add(ws);
    chip.setRadioState(clients: _clients.length);
    chip.addLog(LogCategory.radio, 'ok', 'NexMotor App linked (clients=${_clients.length})');
    try {
      ws.add(cipherHook.encryptFrame(chip.latestTelemetry));
    } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String
            ? data
            : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        final Map<String, dynamic>? decoded = cipherHook.decryptFrame(raw);
        if (decoded != null) chip.handleRadioCommand(decoded);
      },
      onDone: () {
        _clients.remove(ws);
        chip.setRadioState(clients: _clients.length);
        chip.addLog(LogCategory.radio, 'info', 'NexMotor App disconnected');
      },
      onError: (_) {
        _clients.remove(ws);
        chip.setRadioState(clients: _clients.length);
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
  }

  Future<void> refreshIp() async => chip.setRadioState(ip: await detectLocalIp());

  Future<void> stop() async {
    chip.onRadioBroadcast = null;
    for (final WebSocket ws in _clients.toList()) {
      try { await ws.close(); } catch (_) {}
    }
    _clients.clear();
    final HttpServer? s = _server;
    _server = null;
    if (s != null) {
      try { await s.close(force: true); } catch (_) {}
    }
    chip.setRadioState(running: false, clients: 0);
  }
}
'''

FILES["lib/comms/pin_tunnel_server.dart"] = r'''import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/esp32_s3_chip.dart';

/// Port 82: Virtual Wire Hardware Pin Tunnel.
/// Offline Chrome Sensor Bench connects to ws://127.0.0.1:82/ws to inject raw ADC & GPIO signals.
class PinTunnelServer {
  PinTunnelServer({required this.chip});

  static const int port = 82;
  final Esp32S3Chip chip;

  HttpServer? _server;
  final Set<WebSocket> _benchClients = <WebSocket>{};

  Future<void> start() async {
    if (_server != null) return;
    try {
      final HttpServer srv = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
      _server = srv;
      chip.onWireOutputSync = broadcastOutputs;
      chip.setWireState(running: true, clients: 0);
      chip.addLog(LogCategory.wire, 'ok', 'Virtual Wire Tunnel ready: ws://127.0.0.1:$port/ws');
      unawaited(_listen(srv));
    } catch (e) {
      chip.addLog(LogCategory.wire, 'error', 'Tunnel Port $port bind failed: $e');
      chip.setWireState(running: false, clients: 0);
    }
  }

  Future<void> _listen(HttpServer srv) async {
    await for (final HttpRequest req in srv) {
      req.response.headers.set('Access-Control-Allow-Origin', '*');
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        try {
          _attachBench(await WebSocketTransformer.upgrade(req));
        } catch (e) {
          chip.addLog(LogCategory.wire, 'error', 'Tunnel WS upgrade error: $e');
        }
      } else {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, Object>{
          'tunnel': 'ESP32_S3_N16R8_VIRTUAL_WIRE',
          'ws_url': 'ws://127.0.0.1:$port/ws',
          'module': Esp32S3Chip.moduleName,
          'serial': Esp32S3Chip.serialNumber,
          'mac': Esp32S3Chip.efuseMac,
          'outputs': chip.buildWireOutputSnapshot(),
        }));
        await req.response.close();
      }
    }
  }

  void _attachBench(WebSocket ws) {
    _benchClients.add(ws);
    chip.setWireState(clients: _benchClients.length);
    chip.addLog(LogCategory.wire, 'ok', 'External Sensor Bench wired (links=${_benchClients.length})');
    try {
      ws.add(jsonEncode(chip.buildWireOutputSnapshot()));
    } catch (_) {}

    ws.listen(
      (Object? data) {
        final String raw = data is String
            ? data
            : (data is List<int> ? utf8.decode(data, allowMalformed: true) : '');
        if (raw.isEmpty) return;
        try {
          final Object? decoded = jsonDecode(raw);
          if (decoded is Map) {
            final Map<String, dynamic> map = <String, dynamic>{};
            decoded.forEach((Object? k, Object? v) {
              if (k != null) map[k.toString()] = v;
            });
            chip.ingestVirtualWireFrame(map);
          }
        } catch (_) {}
      },
      onDone: () {
        _benchClients.remove(ws);
        chip.setWireState(clients: _benchClients.length);
        chip.addLog(LogCategory.wire, 'warn', 'Sensor Bench wire unplugged');
      },
      onError: (_) {
        _benchClients.remove(ws);
        chip.setWireState(clients: _benchClients.length);
      },
      cancelOnError: true,
    );
  }

  void broadcastOutputs(Map<String, dynamic> outputState) {
    if (_benchClients.isEmpty) return;
    final String frame = jsonEncode(outputState);
    for (final WebSocket ws in _benchClients.toList()) {
      try {
        if (ws.readyState == WebSocket.open) {
          ws.add(frame);
        } else {
          _benchClients.remove(ws);
        }
      } catch (_) {
        _benchClients.remove(ws);
      }
    }
  }

  Future<void> stop() async {
    chip.onWireOutputSync = null;
    for (final WebSocket ws in _benchClients.toList()) {
      try { await ws.close(); } catch (_) {}
    }
    _benchClients.clear();
    final HttpServer? s = _server;
    _server = null;
    if (s != null) {
      try { await s.close(force: true); } catch (_) {}
    }
    chip.setWireState(running: false, clients: 0);
  }
}
'''

FILES["lib/screens/board_pins_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/esp32_s3_chip.dart';
import '../hardware/esp32_s3_n16r8_pins.dart';
import '../theme/chip_theme.dart';

class BoardPinsScreen extends StatelessWidget {
  const BoardPinsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final Esp32S3Chip chip = context.watch<Esp32S3Chip>();

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _ChipCard(
          title: 'SILICON IDENTITY — REAL N16R8 PROFILE',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                Esp32S3Chip.moduleName,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: ChipColors.cyan),
              ),
              const SizedBox(height: 2),
              const Text(
                '${Esp32S3Chip.chipSilicon} • 240 MHz Dual-Core LX7',
                style: TextStyle(fontSize: 11, color: ChipColors.textMuted),
              ),
              const SizedBox(height: 8),
              _kv('Serial Number', Esp32S3Chip.serialNumber),
              _kv('eFuse Base MAC', Esp32S3Chip.efuseMac),
              _kv('Flash / PSRAM', '16 MB Quad Flash • 8 MB Octal OPI PSRAM'),
              _kv('Virtual Wire RX', '${chip.wirePacketsRx} frames (Port 82)'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ChipCard(
          title: 'LIVE COMPUTED DSP OUTPUT (READ-ONLY CHIP STATE)',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _StatPill('L-L Volts',
                  '${chip.latestZmpt.vrLL.toStringAsFixed(0)}/${chip.latestZmpt.vyLL.toStringAsFixed(0)}/${chip.latestZmpt.vbLL.toStringAsFixed(0)}V'),
              _StatPill('Seq Factor', '${chip.latestZmpt.sequenceFactor}'),
              _StatPill('Current', '${chip.currentAmps.toStringAsFixed(2)} A'),
              _StatPill('Pressure', '${chip.pressurePsi.toStringAsFixed(1)} PSI'),
              _StatPill('Max Temp', '${chip.maxPanelTemp.toStringAsFixed(1)}°C'),
              _StatPill('Relay IO21', chip.isMotorRunning ? 'HIGH' : 'LOW'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ChipCard(
          title: 'ESP32-S3-N16R8 COMPLETE GPIO PIN MATRIX (GPIO0–48)',
          child: Column(
            children: kEsp32S3N16R8Pins.map((Esp32PinSpec pin) {
              return _PinRow(pin: pin, chip: chip);
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(k, style: const TextStyle(fontSize: 11, color: ChipColors.textMuted)),
          Text(v, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, fontFamily: 'monospace')),
        ],
      ),
    );
  }
}

class _PinRow extends StatelessWidget {
  const _PinRow({required this.pin, required this.chip});
  final Esp32PinSpec pin;
  final Esp32S3Chip chip;

  @override
  Widget build(BuildContext context) {
    String stateText = 'IDLE';
    Color badgeColor = ChipColors.slate;

    switch (pin.category) {
      case PinCategory.adc1In:
        final int raw = chip.adcRegisters[pin.gpio] ?? 0;
        stateText = 'ADC $raw';
        badgeColor = ChipColors.cyan;
      case PinCategory.gpioIn:
        final bool hi = chip.gpioInputRegisters[pin.gpio] ?? true;
        stateText = hi ? 'IN HIGH' : 'IN LOW';
        badgeColor = hi ? ChipColors.emerald : ChipColors.rose;
      case PinCategory.gpioOut:
        final bool hi = chip.gpioOutputRegisters[pin.gpio] ?? false;
        stateText = hi ? 'OUT HIGH' : 'OUT LOW';
        badgeColor = hi ? ChipColors.amber : ChipColors.slate;
      case PinCategory.flashLocked:
        stateText = 'LOCKED FLASH';
        badgeColor = ChipColors.violet;
      case PinCategory.psramLocked:
        stateText = 'LOCKED OPI';
        badgeColor = ChipColors.violet;
      case PinCategory.system:
        stateText = 'SYSTEM';
        badgeColor = ChipColors.slate;
      case PinCategory.spare:
        stateText = 'FLOAT';
        badgeColor = ChipColors.slate;
    }

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: ChipColors.border, width: 0.6)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 52,
            child: Text(
              'IO${pin.gpio.toString().padLeft(2, '0')}',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, fontFamily: 'monospace'),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(pin.netLabel, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                Text(pin.hwName, style: const TextStyle(fontSize: 9.5, color: ChipColors.textMuted)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: badgeColor),
            ),
            child: Text(
              stateText,
              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: badgeColor, fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill(this.label, this.val);
  final String label;
  final String val;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: ChipColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: ChipColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: const TextStyle(fontSize: 9.5, color: ChipColors.textMuted)),
          Text(val, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _ChipCard extends StatelessWidget {
  const _ChipCard({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ChipColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ChipColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: ChipColors.textMuted)),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
'''

FILES["lib/screens/radio_tunnel_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../comms/pin_tunnel_server.dart';
import '../comms/radio_ws_server.dart';
import '../core/esp32_s3_chip.dart';
import '../theme/chip_theme.dart';

class RadioTunnelScreen extends StatelessWidget {
  const RadioTunnelScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final Esp32S3Chip chip = context.watch<Esp32S3Chip>();
    final RadioWsServer radio = context.read<RadioWsServer>();
    final PinTunnelServer wire = context.read<PinTunnelServer>();
    final String radioUrl = 'ws://${chip.localIp}:${RadioWsServer.port}';
    final String qrData =
        '{"id":"${Esp32S3Chip.hardwareId}","sn":"${Esp32S3Chip.serialNumber}","ws":"$radioUrl"}';

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _Box(
          title: 'VIRTUAL WIRE TUNNEL (PORT 82 — FOR CHROME SENSOR BENCH)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'ws://127.0.0.1:82/ws',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ChipColors.emerald, fontFamily: 'monospace'),
              ),
              const SizedBox(height: 4),
              Text(
                chip.wireServerRunning
                    ? 'External Sensor Bench links: ${chip.wireClientCount} • RX frames: ${chip.wirePacketsRx}'
                    : 'Tunnel offline',
                style: const TextStyle(fontSize: 11.5, color: ChipColors.textMuted),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => chip.wireServerRunning ? wire.stop() : wire.start(),
                icon: Icon(chip.wireServerRunning ? Icons.cable : Icons.play_arrow, size: 18),
                label: Text(chip.wireServerRunning ? 'Stop Wire Tunnel' : 'Start Wire Tunnel'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Box(
          title: 'OFFLINE WI-FI RADIO (PORT 81 — FOR NEXMOTOR APP)',
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      radioUrl,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ChipColors.cyan, fontFamily: 'monospace'),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      chip.radioServerRunning
                          ? 'NexMotor clients: ${chip.radioClientCount} • ${chip.paired ? "PAIRED" : "UNPROVISIONED"}'
                          : 'Radio stopped',
                      style: const TextStyle(fontSize: 11.5, color: ChipColors.textMuted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: <Widget>[
                        FilledButton(
                          onPressed: () => chip.radioServerRunning ? radio.stop() : radio.start(),
                          child: Text(chip.radioServerRunning ? 'Stop Radio' : 'Start Radio'),
                        ),
                        OutlinedButton(onPressed: radio.refreshIp, child: const Text('Refresh IP')),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                child: QrImageView(data: qrData, version: QrVersions.auto, size: 84, backgroundColor: Colors.white),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Box(
          title: 'BLE / LORA GATT ROLE (PHASE 2 NATIVE READY)',
          child: SegmentedButton<RadioTargetMode>(
            segments: const <ButtonSegment<RadioTargetMode>>[
              ButtonSegment<RadioTargetMode>(value: RadioTargetMode.bleA001, label: Text('Direct BLE (A001)')),
              ButtonSegment<RadioTargetMode>(value: RadioTargetMode.loraA002, label: Text('LoRa Bridge (A002)')),
            ],
            selected: <RadioTargetMode>{chip.radioMode},
            onSelectionChanged: (Set<RadioTargetMode> s) => chip.setRadioMode(s.first),
          ),
        ),
        const SizedBox(height: 10),
        _Box(
          title: 'FACTORY NVS FLASH WIPE',
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Erase NVS flash & reset chip to UNPROVISIONED state.',
                  style: TextStyle(fontSize: 11.5, color: ChipColors.textMuted),
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: ChipColors.rose),
                onPressed: chip.factoryResetBoot,
                child: const Text('Wipe NVS'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ChipColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ChipColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: ChipColors.textMuted)),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
'''

FILES["lib/screens/serial_uart_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/esp32_s3_chip.dart';
import '../theme/chip_theme.dart';

class SerialUartScreen extends StatefulWidget {
  const SerialUartScreen({super.key});

  @override
  State<SerialUartScreen> createState() => _SerialUartScreenState();
}

class _SerialUartScreenState extends State<SerialUartScreen> {
  LogCategory? _filter;
  bool _paused = false;
  List<SerialLogEntry> _frozen = <SerialLogEntry>[];

  Color _colorFor(LogCategory c) {
    switch (c) {
      case LogCategory.boot:
        return ChipColors.textPrimary;
      case LogCategory.safety:
        return ChipColors.rose;
      case LogCategory.zmpt:
        return ChipColors.cyan;
      case LogCategory.wire:
        return ChipColors.emerald;
      case LogCategory.radio:
        return ChipColors.emerald;
      case LogCategory.nvs:
        return ChipColors.amber;
      case LogCategory.crypto:
        return ChipColors.violet;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Esp32S3Chip chip = context.watch<Esp32S3Chip>();
    final List<SerialLogEntry> src = _paused ? _frozen : chip.logs;
    final List<SerialLogEntry> list = _filter == null
        ? src
        : src.where((SerialLogEntry e) => e.category == _filter).toList();

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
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
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _paused = !_paused;
                    if (_paused) _frozen = List<SerialLogEntry>.from(chip.logs);
                  });
                },
                icon: Icon(_paused ? Icons.play_arrow : Icons.pause, size: 16),
                label: Text(_paused ? 'Resume' : 'Pause', style: const TextStyle(fontSize: 11.5)),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final String txt = list
                      .map((SerialLogEntry e) => '[${e.timestamp}][${e.category.name.toUpperCase()}] ${e.message}')
                      .join('\n');
                  Clipboard.setData(ClipboardData(text: txt));
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy', style: const TextStyle(fontSize: 11.5)),
              ),
              const Spacer(),
              TextButton(onPressed: chip.clearLogs, child: const Text('Clear')),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFF040609),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ChipColors.border),
            ),
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (BuildContext ctx, int idx) {
                final SerialLogEntry e = list[idx];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '[${e.timestamp}] [${e.category.name.toUpperCase()}] ${e.message}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      color: e.severity == 'error' ? ChipColors.rose : _colorFor(e.category),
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

FILES["lib/screens/memory_ota_screen.dart"] = r'''import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/esp32_s3_chip.dart';
import '../theme/chip_theme.dart';

class MemoryOtaScreen extends StatelessWidget {
  const MemoryOtaScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final Esp32S3Chip chip = context.watch<Esp32S3Chip>();
    final Map<String, double> sram = chip.sramBreakdownKb;
    final double usedKb = 512.0 - (sram['free'] ?? 0.0);

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _MemCard(
          title: 'MEMORY ARCHITECTURE (512 KB SRAM + 8 MB OPI PSRAM + 16 MB FLASH)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Core 0 (Radio/Tunnel): ${chip.core0LoopUs} µs • Core 1 (ADC/DSP): ${chip.core1LoopUs} µs',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ChipColors.cyan)),
              const SizedBox(height: 8),
              Text('Internal SRAM: ${usedKb.toStringAsFixed(1)} / 512.0 KB used (Free: ${sram['free']} KB)',
                  style: const TextStyle(fontSize: 11, color: ChipColors.textMuted)),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: (usedKb / 512.0).clamp(0.0, 1.0), minHeight: 8),
              const SizedBox(height: 8),
              const Text('External Octal PSRAM: 128 KB / 8192 KB (Ring Buffers & OTA Staging)',
                  style: TextStyle(fontSize: 11, color: ChipColors.textMuted)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _MemCard(
          title: 'NVS FLASH PARTITION (WEAR COUNTER: ${chip.nvsWriteCount} WRITES)',
          child: Column(
            children: <Widget>[
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: chip.commitRuntimeCountersToNvs, child: const Text('Flush Counters')),
              ),
              ...chip.nvsSnapshot.entries.map((MapEntry<String, Object> e) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(e.key, style: const TextStyle(fontSize: 11, color: ChipColors.textMuted)),
                        Text(e.value.toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  )),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _MemCard(
          title: '16 MB FLASH DUAL-PARTITION OTA (ota_0 / ota_1)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Active: ${chip.activePartition} • Status: ${chip.otaStatus}',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: chip.otaChunksReceived / chip.otaTotalChunks, minHeight: 8),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Inject Boot Failure (Test 30s Watchdog Rollback)', style: TextStyle(fontSize: 11.5)),
                value: chip.injectBootFailure,
                onChanged: (bool v) { chip.injectBootFailure = v; chip.triggerRefresh(); },
              ),
              FilledButton(
                onPressed: chip.otaRunning ? chip.pauseOta : chip.startOrResumeOta,
                child: Text(chip.otaRunning ? 'Pause OTA' : 'Start / Resume OTA'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MemCard extends StatelessWidget {
  const _MemCard({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ChipColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ChipColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: ChipColors.textMuted)),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}
'''

FILES["lib/main.dart"] = r'''import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'comms/pin_tunnel_server.dart';
import 'comms/radio_ws_server.dart';
import 'core/esp32_s3_chip.dart';
import 'screens/board_pins_screen.dart';
import 'screens/memory_ota_screen.dart';
import 'screens/radio_tunnel_screen.dart';
import 'screens/serial_uart_screen.dart';
import 'theme/chip_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
  ]);
  runApp(const PureEsp32N16R8App());
}

class PureEsp32N16R8App extends StatefulWidget {
  const PureEsp32N16R8App({super.key, this.autoStartServers = true});
  final bool autoStartServers;

  @override
  State<PureEsp32N16R8App> createState() => _PureEsp32N16R8AppState();
}

class _PureEsp32N16R8AppState extends State<PureEsp32N16R8App> {
  late final Esp32S3Chip _chip;
  late final RadioWsServer _radioServer;
  late final PinTunnelServer _wireServer;

  @override
  void initState() {
    super.initState();
    _chip = Esp32S3Chip();
    _radioServer = RadioWsServer(chip: _chip);
    _wireServer = PinTunnelServer(chip: _chip);
    _chip.init().then((_) {
      if (widget.autoStartServers && mounted) {
        _wireServer.start();
        _radioServer.start();
      }
    });
  }

  @override
  void dispose() {
    _wireServer.stop();
    _radioServer.stop();
    _chip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <Provider<Object>>[
        Provider<RadioWsServer>.value(value: _radioServer),
        Provider<PinTunnelServer>.value(value: _wireServer),
      ],
      child: ChangeNotifierProvider<Esp32S3Chip>.value(
        value: _chip,
        child: MaterialApp(
          title: 'ESP32-S3-N16R8',
          debugShowCheckedModeBanner: false,
          theme: buildChipTheme(),
          home: const _ChipShell(),
        ),
      ),
    );
  }
}

class _ChipShell extends StatefulWidget {
  const _ChipShell();

  @override
  State<_ChipShell> createState() => _ChipShellState();
}

class _ChipShellState extends State<_ChipShell> {
  int _tab = 0;
  static const List<Widget> _tabs = <Widget>[
    BoardPinsScreen(),
    RadioTunnelScreen(),
    SerialUartScreen(),
    MemoryOtaScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            const _HardwareTopBar(),
            Expanded(child: IndexedStack(index: _tab, children: _tabs)),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.developer_board), label: 'N16R8 Pins'),
          NavigationDestination(icon: Icon(Icons.settings_input_hdmi), label: 'Tunnel/WiFi'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'UART0'),
          NavigationDestination(icon: Icon(Icons.memory), label: 'Flash/OTA'),
        ],
      ),
    );
  }
}

class _HardwareTopBar extends StatelessWidget {
  const _HardwareTopBar();

  @override
  Widget build(BuildContext context) {
    final Esp32S3Chip chip = context.watch<Esp32S3Chip>();
    final Color relayColor = chip.safetyLock
        ? ChipColors.rose
        : (chip.isMotorRunning ? ChipColors.emerald : ChipColors.slate);
    final Color wireColor = chip.wireClientCount > 0
        ? ChipColors.emerald
        : (chip.wireServerRunning ? ChipColors.amber : ChipColors.slate);
    final Color wifiColor = chip.radioClientCount > 0
        ? ChipColors.emerald
        : (chip.radioServerRunning ? ChipColors.cyan : ChipColors.slate);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: const BoxDecoration(
        color: ChipColors.surface,
        border: Border(bottom: BorderSide(color: ChipColors.border)),
      ),
      child: Row(
        children: <Widget>[
          _Btn('EN', onTap: chip.softRebootEn),
          const SizedBox(width: 6),
          _Btn(
            'BOOT',
            onTap: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Long-press BOOT to wipe NVS flash')),
            ),
            onLongPress: chip.factoryResetBoot,
          ),
          const Spacer(),
          const _Led('PWR', ChipColors.emerald),
          const SizedBox(width: 8),
          _Led(chip.safetyLock ? 'LOCK' : 'IO21', relayColor),
          const SizedBox(width: 8),
          _Led('WIRE', wireColor),
          const SizedBox(width: 8),
          _Led('WIFI', wifiColor),
        ],
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn(this.label, {required this.onTap, this.onLongPress});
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
          color: ChipColors.surfaceAlt,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ChipColors.border),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
      ),
    );
  }
}

class _Led extends StatelessWidget {
  const _Led(this.label, this.color);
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

FILES["test/widget_test.dart"] = r'''import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtual_esp32_app/main.dart';

void main() {
  testWidgets('Pure ESP32-S3-N16R8 chip app boots cleanly', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const PureEsp32N16R8App(autoStartServers: false));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('ESP32-S3-WROOM-1-N16R8'), findsOneWidget);
    expect(find.text('NX32S3-N16R8-8842A9'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
'''

def main() -> None:
    # Remove old all-in-one simulator lib/ files so zero simulator clutter remains
    lib_dir = BASE / "lib"
    if lib_dir.exists():
        shutil.rmtree(lib_dir)
    for rel, content in FILES.items():
        dest = BASE / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(content, encoding="utf-8")
        print(f"[WROTE] {dest}")
    print("[DONE] Pure ESP32-S3-N16R8 black-box app ready.")

if __name__ == "__main__":
    main()

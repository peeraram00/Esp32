import 'dart:math' as math;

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

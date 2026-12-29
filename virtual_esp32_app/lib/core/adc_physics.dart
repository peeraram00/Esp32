import 'dart:math' as math;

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

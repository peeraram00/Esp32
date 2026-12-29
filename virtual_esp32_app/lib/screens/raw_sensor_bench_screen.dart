import 'dart:math' as math;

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
    return Material(
      color: BenchColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BenchColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              title,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: BenchColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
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

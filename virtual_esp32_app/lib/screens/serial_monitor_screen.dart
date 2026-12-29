import 'package:flutter/material.dart';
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

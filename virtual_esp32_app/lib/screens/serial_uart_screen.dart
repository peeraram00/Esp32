import 'package:flutter/material.dart';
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

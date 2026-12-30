import 'package:flutter/material.dart';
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

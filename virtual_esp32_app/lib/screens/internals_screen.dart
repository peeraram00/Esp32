import 'package:flutter/material.dart';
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

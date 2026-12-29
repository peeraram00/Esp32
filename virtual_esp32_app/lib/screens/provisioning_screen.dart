import 'package:flutter/material.dart';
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

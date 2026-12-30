import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../comms/modem_tunnel_server.dart';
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
    final ModemTunnelServer modem = context.read<ModemTunnelServer>();
    final String radioUrl = 'ws://${chip.localIp}:${RadioWsServer.port}';
    final String qrData = '{"id":"${Esp32S3Chip.hardwareId}","sn":"${Esp32S3Chip.serialNumber}","ws":"$radioUrl"}';

    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        _Box(
          title: 'PORT 8082 — VIRTUAL WIRE TUNNEL (RAW SENSORS)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('ws://127.0.0.1:8082/ws',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ChipColors.emerald, fontFamily: 'monospace')),
              const SizedBox(height: 4),
              Text(
                chip.wireServerRunning
                    ? 'Bench links: ${chip.wireClientCount} • RX frames: ${chip.wirePacketsRx}'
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
          title: 'PORT 8083 — 4G + GPS MODEM UART1 & AUTO-FAILOVER',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('ws://127.0.0.1:8083/ws',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: ChipColors.amber, fontFamily: 'monospace')),
              const SizedBox(height: 4),
              Text(
                chip.commLinkMode == CommLinkMode.online4g
                    ? 'ACTIVE: ONLINE_4G (${chip.modemOperator} CSQ:${chip.modemCsq}) • MQTT TX: ${chip.modemMqttTxCount}'
                    : 'ACTIVE: OFFLINE_LOCAL (Failover to Port 8081 / BLE) • Links: ${chip.modemClientCount}',
                style: const TextStyle(fontSize: 11.5, color: ChipColors.textMuted),
              ),
              if (chip.modemImei.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text('IMEI: ${chip.modemImei} • GPS: ${chip.modemLat.toStringAsFixed(4)}, ${chip.modemLon.toStringAsFixed(4)} (${chip.modemSats} sats)',
                      style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: ChipColors.cyan)),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => chip.modemServerRunning ? modem.stop() : modem.start(),
                icon: Icon(chip.modemServerRunning ? Icons.cell_tower : Icons.play_arrow, size: 18),
                label: Text(chip.modemServerRunning ? 'Stop 4G Tunnel' : 'Start 4G Tunnel'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Box(
          title: 'PORT 8081 — OFFLINE WI-FI RADIO (NEXMOTOR APP)',
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(radioUrl,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: ChipColors.cyan, fontFamily: 'monospace')),
                    const SizedBox(height: 4),
                    Text(
                      chip.radioServerRunning
                          ? 'NexMotor clients: ${chip.radioClientCount} • ${chip.paired ? "PAIRED" : "UNPROVISIONED"}'
                          : 'Radio stopped',
                      style: const TextStyle(fontSize: 11.5, color: ChipColors.textMuted),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8, runSpacing: 6,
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
                child: QrImageView(data: qrData, version: QrVersions.auto, size: 80, backgroundColor: Colors.white),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Box(
          title: 'FACTORY NVS FLASH WIPE',
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text('Erase NVS flash & reset chip to UNPROVISIONED state.',
                    style: TextStyle(fontSize: 11.5, color: ChipColors.textMuted)),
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

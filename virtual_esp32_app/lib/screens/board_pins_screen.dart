import 'package:flutter/material.dart';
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
              _kv('Memory', '16MB Flash • 8MB OPI PSRAM'),
              _kv('Comm Path', chip.commLinkMode == CommLinkMode.online4g ? 'ONLINE 4G (Port 8083)' : 'OFFLINE LOCAL (Port 8081)'),
              _kv('Virtual Wire RX', '${chip.wirePacketsRx} frames (Port 8082)'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ChipCard(
          title: 'LIVE COMPUTED DSP & SAFETY STATE',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _StatPill('L-L Volts', '${chip.latestZmpt.vrLL.toStringAsFixed(0)}/${chip.latestZmpt.vyLL.toStringAsFixed(0)}/${chip.latestZmpt.vbLL.toStringAsFixed(0)}V'),
              _StatPill('Stability', chip.stabilityCountdown > 0 ? '${chip.stabilityCountdown}s WAIT' : 'READY'),
              _StatPill('Current', '${chip.currentAmps.toStringAsFixed(2)} A'),
              _StatPill('Pressure', '${chip.pressurePsi.toStringAsFixed(1)} PSI'),
              _StatPill('Max Temp', '${chip.maxPanelTemp.toStringAsFixed(1)}°C (+${chip.maxThermalRiseRateCPerMin}/m)'),
              _StatPill('Relay IO21', chip.isMotorRunning ? 'HIGH (${chip.runSource.name})' : 'LOW'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _ChipCard(
          title: 'ESP32-S3-N16R8 COMPLETE GPIO PIN MATRIX (GPIO0–48)',
          child: Column(
            children: kEsp32S3N16R8Pins.map((Esp32PinSpec pin) => _PinRow(pin: pin, chip: chip)).toList(),
          ),
        ),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Text(k, style: const TextStyle(fontSize: 11, color: ChipColors.textMuted)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, fontFamily: 'monospace'),
            ),
          ),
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
        stateText = 'ADC ${chip.adcRegisters[pin.gpio] ?? 0}';
        badgeColor = ChipColors.cyan;
      case PinCategory.gpioIn:
        final bool hi = chip.gpioInputRegisters[pin.gpio] ?? true;
        stateText = hi ? 'IN HIGH' : 'IN LOW';
        badgeColor = hi ? ChipColors.emerald : ChipColors.rose;
      case PinCategory.gpioOut:
        final bool hi = chip.gpioOutputRegisters[pin.gpio] ?? false;
        stateText = hi ? 'OUT HIGH' : 'OUT LOW';
        badgeColor = hi ? ChipColors.amber : ChipColors.slate;
      case PinCategory.uartModem:
        stateText = chip.modemOnline ? '4G LINK' : 'UART1';
        badgeColor = chip.modemOnline ? ChipColors.emerald : ChipColors.amber;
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
            width: 48,
            child: Text('IO${pin.gpio.toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, fontFamily: 'monospace')),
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
            child: Text(stateText,
                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: badgeColor, fontFamily: 'monospace')),
          ),
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill(this.label, this.val);
  final String label, val;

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
          Text(val, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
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

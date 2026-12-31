import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'comms/modem_tunnel_server.dart';
import 'comms/pin_tunnel_server.dart';
import 'comms/ble_gatt_server.dart';
import 'comms/radio_ws_server.dart';
import 'core/esp32_s3_chip.dart';
import 'screens/board_pins_screen.dart';
import 'screens/memory_ota_screen.dart';
import 'screens/radio_tunnel_screen.dart';
import 'screens/serial_uart_screen.dart';
import 'theme/chip_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations(<DeviceOrientation>[DeviceOrientation.portraitUp]);
  runApp(const PureEsp32N16R8App());
}

class PureEsp32N16R8App extends StatefulWidget {
  const PureEsp32N16R8App({super.key, this.autoStartServers = true});
  final bool autoStartServers;

  @override
  State<PureEsp32N16R8App> createState() => _PureEsp32N16R8AppState();
}

class _PureEsp32N16R8AppState extends State<PureEsp32N16R8App> {
  late final Esp32S3Chip _chip;
  late final RadioWsServer _radioServer;
  late final PinTunnelServer _wireServer;
  late final ModemTunnelServer _modemServer;
  late final BleGattServer _bleServer;

  @override
  void initState() {
    super.initState();
    _chip = Esp32S3Chip();
    _radioServer = RadioWsServer(chip: _chip);
    _wireServer = PinTunnelServer(chip: _chip);
    _modemServer = ModemTunnelServer(chip: _chip);
    _bleServer = BleGattServer(chip: _chip);
    _chip.init().then((_) {
      if (widget.autoStartServers && mounted) {
        _wireServer.start();
        _modemServer.start();
        _radioServer.start();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          Future<void>.delayed(const Duration(milliseconds: 900), () {
            if (mounted) _bleServer.start();
          });
        });
      }
    });
  }

  @override
  void dispose() {
    _wireServer.stop();
    _modemServer.stop();
    _radioServer.stop();
    _bleServer.stop();
    _chip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <Provider<Object>>[
        Provider<RadioWsServer>.value(value: _radioServer),
        Provider<PinTunnelServer>.value(value: _wireServer),
        Provider<ModemTunnelServer>.value(value: _modemServer),
        Provider<BleGattServer>.value(value: _bleServer),
      ],
      child: ChangeNotifierProvider<Esp32S3Chip>.value(
        value: _chip,
        child: MaterialApp(
          title: 'ESP32-S3-N16R8',
          debugShowCheckedModeBanner: false,
          theme: buildChipTheme(),
          home: const _ChipShell(),
        ),
      ),
    );
  }
}

class _ChipShell extends StatefulWidget {
  const _ChipShell();

  @override
  State<_ChipShell> createState() => _ChipShellState();
}

class _ChipShellState extends State<_ChipShell> {
  int _tab = 0;
  static const List<Widget> _tabs = <Widget>[
    BoardPinsScreen(),
    RadioTunnelScreen(),
    SerialUartScreen(),
    MemoryOtaScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            const _HardwareTopBar(),
            Expanded(child: IndexedStack(index: _tab, children: _tabs)),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.developer_board), label: 'N16R8 Pins'),
          NavigationDestination(icon: Icon(Icons.settings_input_hdmi), label: 'Tunnels'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'UART0'),
          NavigationDestination(icon: Icon(Icons.memory), label: 'NVS/OTA'),
        ],
      ),
    );
  }
}

class _HardwareTopBar extends StatelessWidget {
  const _HardwareTopBar();

  @override
  Widget build(BuildContext context) {
    final Esp32S3Chip chip = context.watch<Esp32S3Chip>();
    final Color relayColor = (chip.safetyLock || chip.emergencyActive)
        ? ChipColors.rose
        : (chip.isMotorRunning ? ChipColors.emerald : ChipColors.slate);
    final Color wireColor = chip.wireClientCount > 0
        ? ChipColors.emerald
        : (chip.wireServerRunning ? ChipColors.amber : ChipColors.slate);
    final bool is4g = chip.commLinkMode == CommLinkMode.online4g;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: const BoxDecoration(
        color: ChipColors.surface,
        border: Border(bottom: BorderSide(color: ChipColors.border)),
      ),
      child: Row(
        children: <Widget>[
          _Btn('EN', onTap: chip.softRebootEn),
          const SizedBox(width: 6),
          _Btn(
            'BOOT',
            onTap: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Long-press BOOT to wipe NVS flash')),
            ),
            onLongPress: chip.factoryResetBoot,
          ),
          const Spacer(),
          _Led(chip.safetyLock ? 'LOCK' : 'IO21', relayColor),
          const SizedBox(width: 8),
          _Led('WIRE', wireColor),
          const SizedBox(width: 8),
          _Led(is4g ? '4G' : 'LOCAL', is4g ? ChipColors.emerald : ChipColors.cyan),
        ],
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn(this.label, {required this.onTap, this.onLongPress});
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap, onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: ChipColors.surfaceAlt,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ChipColors.border),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
      ),
    );
  }
}

class _Led extends StatelessWidget {
  const _Led(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8, height: 8,
          decoration: BoxDecoration(
            color: color, shape: BoxShape.circle,
            boxShadow: <BoxShadow>[BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 5)],
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

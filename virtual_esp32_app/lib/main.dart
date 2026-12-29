import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'comms/local_ws_server.dart';
import 'core/virtual_esp32_core.dart';
import 'screens/internals_screen.dart';
import 'screens/provisioning_screen.dart';
import 'screens/raw_sensor_bench_screen.dart';
import 'screens/serial_monitor_screen.dart';
import 'theme/bench_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
  ]);
  runApp(const VirtualEsp32App());
}

class VirtualEsp32App extends StatefulWidget {
  const VirtualEsp32App({super.key, this.autoStartServer = true});
  final bool autoStartServer;

  @override
  State<VirtualEsp32App> createState() => _VirtualEsp32AppState();
}

class _VirtualEsp32AppState extends State<VirtualEsp32App> {
  late final VirtualEsp32Core _core;
  late final LocalWsServer _wsServer;

  @override
  void initState() {
    super.initState();
    _core = VirtualEsp32Core();
    _wsServer = LocalWsServer(core: _core);
    _core.init().then((_) {
      if (widget.autoStartServer && mounted) {
        _wsServer.start();
      }
    });
  }

  @override
  void dispose() {
    _wsServer.stop();
    _core.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: <ChangeNotifierProvider<VirtualEsp32Core>>[
        ChangeNotifierProvider<VirtualEsp32Core>.value(value: _core),
      ],
      child: Provider<LocalWsServer>.value(
        value: _wsServer,
        child: MaterialApp(
          title: 'Virtual ESP32-S3',
          debugShowCheckedModeBanner: false,
          theme: buildBenchTheme(),
          home: const _BenchShell(),
        ),
      ),
    );
  }
}

class _BenchShell extends StatefulWidget {
  const _BenchShell();

  @override
  State<_BenchShell> createState() => _BenchShellState();
}

class _BenchShellState extends State<_BenchShell> {
  int _tab = 0;

  static const List<Widget> _pages = <Widget>[
    ProvisioningScreen(),
    RawSensorBenchScreen(),
    SerialMonitorScreen(),
    InternalsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            const _TopHardwareStrip(),
            Expanded(child: IndexedStack(index: _tab, children: _pages)),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.qr_code_2), label: 'Provision'),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Sensors'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Serial'),
          NavigationDestination(icon: Icon(Icons.memory), label: 'Internals'),
        ],
      ),
    );
  }
}

class _TopHardwareStrip extends StatelessWidget {
  const _TopHardwareStrip();

  @override
  Widget build(BuildContext context) {
    final VirtualEsp32Core core = context.watch<VirtualEsp32Core>();
    final Color relayColor = core.safetyLock
        ? BenchColors.rose
        : (core.isMotorRunning ? BenchColors.emerald : BenchColors.slate);
    final String relayLabel =
        core.safetyLock ? 'LOCK' : (core.isMotorRunning ? 'RELAY' : 'OFF');
    final Color wifiColor = core.connectedClientCount > 0
        ? BenchColors.emerald
        : (core.wsServerRunning ? BenchColors.amber : BenchColors.slate);

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: const BoxDecoration(
        color: BenchColors.surface,
        border: Border(bottom: BorderSide(color: BenchColors.border)),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              _HwBtn(label: 'EN', onTap: () => core.softRebootEn()),
              const SizedBox(width: 6),
              _HwBtn(
                label: 'BOOT',
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Long-press BOOT for Factory Reset')),
                  );
                },
                onLongPress: () => core.factoryResetBoot(),
              ),
              const Spacer(),
              _LedDot('PWR', BenchColors.emerald),
              const SizedBox(width: 8),
              _LedDot(relayLabel, relayColor),
              const SizedBox(width: 8),
              _LedDot('BLE', BenchColors.slate),
              const SizedBox(width: 8),
              _LedDot('Wi-Fi', wifiColor),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Text(
                'LiFePO4 ${core.batteryVoltage.toStringAsFixed(2)}V (${core.batteryPercent}%)',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: core.batteryPercent < 30 ? BenchColors.rose : BenchColors.textMuted,
                ),
              ),
              Expanded(
                child: Slider(
                  value: core.batteryVoltage.clamp(2.50, 3.65),
                  min: 2.50,
                  max: 3.65,
                  onChanged: (double v) { core.batteryVoltage = v; core.triggerRefresh(); },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HwBtn extends StatelessWidget {
  const _HwBtn({required this.label, required this.onTap, this.onLongPress});
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: BenchColors.surfaceAlt,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: BenchColors.border),
        ),
        child: Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800)),
      ),
    );
  }
}

class _LedDot extends StatelessWidget {
  const _LedDot(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 5)],
          ),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

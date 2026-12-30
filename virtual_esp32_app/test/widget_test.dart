import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtual_esp32_app/core/esp32_s3_chip.dart';
import 'package:virtual_esp32_app/main.dart';

void main() {
  testWidgets('Pure ESP32-S3-N16R8 app boots cleanly with 8081/8082/8083 architecture', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const PureEsp32N16R8App(autoStartServers: false));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('ESP32-S3-WROOM-1-N16R8'), findsOneWidget);
    expect(find.text('NX32S3-N16R8-8842A9'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  test('25s stability guard blocks immediate start & 4G failover switches mode', () {
    final Esp32S3Chip chip = Esp32S3Chip();
    expect(chip.stabilityCountdown, 25);
    expect(chip.tryStartMotor(source: MotorRunSource.manual), isFalse);

    chip.setModemServerState(running: true, clients: 1);
    chip.ingestModemFrame(<String, dynamic>{
      'cmd': 'MODEM_STATUS', 'power_on': true, 'online': true, 'csq': 24, 'operator': 'Jio 4G', 'imei': '864291058842109',
    });
    expect(chip.commLinkMode, CommLinkMode.online4g);

    chip.ingestModemFrame(<String, dynamic>{'cmd': 'MODEM_STATUS', 'power_on': false, 'online': false});
    expect(chip.commLinkMode, CommLinkMode.offlineLocal);
    chip.dispose();
  });
}

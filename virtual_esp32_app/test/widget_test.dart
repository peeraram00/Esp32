import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtual_esp32_app/main.dart';

void main() {
  testWidgets('Pure ESP32-S3-N16R8 chip app boots cleanly', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const PureEsp32N16R8App(autoStartServers: false));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('ESP32-S3-WROOM-1-N16R8'), findsOneWidget);
    expect(find.text('NX32S3-N16R8-8842A9'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

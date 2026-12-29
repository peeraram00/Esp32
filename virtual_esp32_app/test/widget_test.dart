import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virtual_esp32_app/main.dart';

void main() {
  testWidgets('Virtual ESP32-S3 shell renders', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const VirtualEsp32App(autoStartServer: false));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('ESP32-NEX-8842'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

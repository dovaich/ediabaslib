import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tcu_diag/main.dart';

void main() {
  testWidgets('all tabs render without a vehicle', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(TcuDiagApp(prefs: prefs));
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
    expect(find.text('ATF temp'), findsOneWidget);

    for (final tab in ['Routines', 'Flash', 'Terminal', 'Log', 'Settings', 'Dashboard']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('Routines'));
    await tester.pumpAndSettle();
    expect(find.text('Reset Transmission Adaptations'), findsOneWidget);
    expect(find.text('Read TCU Status'), findsOneWidget);
    expect(find.text('Initialize TCU Parameters'), findsOneWidget);

    await tester.tap(find.text('Flash').last);
    await tester.pumpAndSettle();
    expect(find.text('Scan ECU & Auto-Select Files'), findsOneWidget);
    expect(find.text('Not connected to the vehicle'), findsOneWidget);
    expect(find.text('No firmware repository folder selected'), findsOneWidget);
    final start = tester.widget<ButtonStyleButton>(
        find.ancestor(of: find.text('Start Automatic Flash'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
    expect(start.onPressed, isNull);
  });
}

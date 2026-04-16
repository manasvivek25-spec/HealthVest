import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_vest_app/screens/dashboard_screen.dart';

void main() {
  testWidgets('demo dashboard renders core sections', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DashboardScreen(),
      ),
    );

    await tester.pump();

    expect(find.text('Ready to Get Started'), findsOneWidget);
  });
}

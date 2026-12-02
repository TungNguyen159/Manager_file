// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:files_image/injection_container.dart';
import 'package:files_image/main.dart';

void main() {
  testWidgets('App opens the single home dashboard without tab navigation', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    configureDependencies();
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();

    expect(find.text('Categories'), findsOneWidget);
    expect(find.text('Recent'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Storage'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Storage'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });
}

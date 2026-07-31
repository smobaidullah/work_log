import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';

import 'package:work_log/main.dart';

void main() {
  testWidgets('Shows the role selection screen when logged out', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      MaterialApp(home: AuthCheck(auth: MockFirebaseAuth())),
    );
    await tester.pumpAndSettle();

    expect(find.text('Work Log App'), findsOneWidget);
    expect(find.text('I am an Employee'), findsOneWidget);
    expect(find.text('I am an Admin'), findsOneWidget);
  });
}

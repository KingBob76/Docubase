import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finance_document_tracker/core/app.dart';

void main() {
  testWidgets('shows Supabase setup guidance when not configured', (tester) async {
    await tester.pumpWidget(const FinanceTrackerApp());
    expect(find.text('Finance Document Tracker'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'arya@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'password123');
    await tester.tap(find.text('Masuk'));
    await tester.pump();
    expect(find.textContaining('Supabase belum dikonfigurasi'), findsOneWidget);
  });

  testWidgets('renders the wide-screen auth layout without layout errors', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const FinanceTrackerApp());
    expect(find.text('Selamat datang kembali'), findsOneWidget);
  });
}

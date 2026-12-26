import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/custom_widgets/rolling_balance_text.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    CurrencyService.currencyNotifier.value = 'INR (₹)';
  });

  String visibleOdometerText(WidgetTester tester) {
    final row = tester.widget<Row>(
      find.descendant(
        of: find.byType(RollingBalanceText),
        matching: find.byType(Row),
      ),
    );
    final buffer = StringBuffer();
    for (final child in row.children) {
      if (child is Text) {
        buffer.write(child.data ?? '');
      } else {
        final texts = find.descendant(
          of: find.byWidget(child),
          matching: find.byType(Text),
        );
        if (texts.evaluate().isNotEmpty) {
          buffer.write(tester.widget<Text>(texts.last).data ?? '');
        }
      }
    }
    return buffer.toString();
  }

  testWidgets(
      'Initial display shows exact balance without animating; increases and decreases roll smoothly to final value',
      (WidgetTester tester) async {
    double balance = 100.0;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                hostSetState = setState;
                return RollingBalanceText(
                  value: balance,
                  style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(visibleOdometerText(tester), equals('₹100.00'));
    expect(find.text('₹100.00'), findsOneWidget);

    // Balance increases: 100 -> 1500
    hostSetState(() => balance = 1500.0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Mid-animation value should be between 100 and 1500
    final midText = visibleOdometerText(tester);
    expect(midText, isNot(equals('₹100.00')));
    expect(midText, isNot(equals('₹1,500.00')));

    await tester.pumpAndSettle();
    expect(visibleOdometerText(tester), equals('₹1,500.00'));
    expect(find.text('₹1,500.00'), findsOneWidget);

    // Balance decreases into negative: 1500 -> -250.50
    hostSetState(() => balance = -250.50);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(visibleOdometerText(tester), isNot(equals('-₹250.50')));

    await tester.pumpAndSettle();
    expect(visibleOdometerText(tester), equals('-₹250.50'));
    expect(find.text('-₹250.50'), findsOneWidget);
  });

  testWidgets(
      'Rapid consecutive balance updates settle accurately on final balance without conflicts',
      (WidgetTester tester) async {
    double balance = 0.0;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                hostSetState = setState;
                return RollingBalanceText(
                  value: balance,
                  style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    hostSetState(() => balance = 1000.0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    hostSetState(() => balance = 450.0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    hostSetState(() => balance = 2250.75);
    await tester.pumpAndSettle();

    expect(visibleOdometerText(tester), equals('₹2,250.75'));
    expect(find.text('₹2,250.75'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Respects disableAnimations accessibility setting',
      (WidgetTester tester) async {
    double balance = 50.0;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  hostSetState = setState;
                  return RollingBalanceText(
                    value: balance,
                    style: const TextStyle(fontSize: 36),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    hostSetState(() => balance = 999.0);
    await tester.pump();
    expect(visibleOdometerText(tester), equals('₹999.00'));
  });
}

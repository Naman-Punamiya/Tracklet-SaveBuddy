import 'package:expense_tracker/custom_widgets/rubber_band_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Transform findTransformFor(WidgetTester tester, String label) {
    return tester.widget<Transform>(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(Transform),
      ).first,
    );
  }

  testWidgets(
      'RubberBandSelector squashes horizontally and stretches vertically on selection, overshoots, and settles',
      (WidgetTester tester) async {
    int selected = 0;
    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                hostSetState = setState;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in [(0, 'Month'), (1, 'Year')])
                      RubberBandSelector(
                        isSelected: selected == entry.$1,
                        child: GestureDetector(
                          onTap: () => setState(() => selected = entry.$1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Text(entry.$2),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Initially settled at (1.0, 1.0)
    final initTransform = findTransformFor(tester, 'Year');
    expect(initTransform.transform.storage[0], closeTo(1.0, 0.001));
    expect(initTransform.transform.storage[5], closeTo(1.0, 0.001));

    // Tap 'Year' -> transitions false -> true
    await tester.tap(find.text('Year'));
    await tester.pump();

    // Squash & stretch phase (~70ms): scaleX compresses (~0.92), scaleY stretches (~1.06)
    await tester.pump(const Duration(milliseconds: 70));
    final squashTransform = findTransformFor(tester, 'Year');
    final sx1 = squashTransform.transform.storage[0];
    final sy1 = squashTransform.transform.storage[5];
    expect(sx1, lessThan(0.96));
    expect(sx1, greaterThanOrEqualTo(0.90));
    expect(sy1, greaterThan(1.02));
    expect(sy1, lessThanOrEqualTo(1.08));

    // Previous selection 'Month' remains at normal scale (1.0, 1.0)
    final prevTransform = findTransformFor(tester, 'Month');
    expect(prevTransform.transform.storage[0], closeTo(1.0, 0.001));
    expect(prevTransform.transform.storage[5], closeTo(1.0, 0.001));

    // Opposite overshoot phase (~190ms): scaleX > 1.0, scaleY < 1.0
    await tester.pump(const Duration(milliseconds: 120));
    final overshootTransform = findTransformFor(tester, 'Year');
    expect(overshootTransform.transform.storage[0], greaterThan(1.0));
    expect(overshootTransform.transform.storage[5], lessThan(1.0));

    // Settle phase (420ms total)
    await tester.pumpAndSettle();
    final settledTransform = findTransformFor(tester, 'Year');
    expect(settledTransform.transform.storage[0], closeTo(1.0, 0.001));
    expect(settledTransform.transform.storage[5], closeTo(1.0, 0.001));

    // Tapping already-selected 'Year' does NOT re-trigger animation
    await tester.tap(find.text('Year'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final reselectTransform = findTransformFor(tester, 'Year');
    expect(reselectTransform.transform.storage[0], closeTo(1.0, 0.001));
    expect(reselectTransform.transform.storage[5], closeTo(1.0, 0.001));

    // Rapid repeated switching settles cleanly
    hostSetState(() => selected = 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    hostSetState(() => selected = 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    hostSetState(() => selected = 0);
    await tester.pumpAndSettle();

    expect(findTransformFor(tester, 'Month').transform.storage[0], closeTo(1.0, 0.001));
    expect(findTransformFor(tester, 'Year').transform.storage[0], closeTo(1.0, 0.001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('RubberBandSelector respects disableAnimations',
      (WidgetTester tester) async {
    int selected = 0;

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  return RubberBandSelector(
                    isSelected: selected == 1,
                    child: GestureDetector(
                      onTap: () => setState(() => selected = 1),
                      child: const Text('Select'),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Select'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final t = findTransformFor(tester, 'Select');
    expect(t.transform.storage[0], closeTo(1.0, 0.001));
    expect(t.transform.storage[5], closeTo(1.0, 0.001));
  });
}

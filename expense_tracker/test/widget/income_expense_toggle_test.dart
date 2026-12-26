import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_icons.dart';
import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/custom_widgets/income_expense_toggle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrapToggle({
    required bool initialIsCredit,
    ThemeData? theme,
    bool disableAnimations = false,
    ValueChanged<bool>? onModeChanged,
  }) {
    return MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) {
                return _ToggleHost(
                  initialIsCredit: initialIsCredit,
                  onModeChanged: onModeChanged,
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Positioned findIndicatorPositioned(WidgetTester tester) {
    return tester.widget<Positioned>(
      find.descendant(
        of: find.byType(IncomeExpenseToggle),
        matching: find.byType(Positioned),
      ),
    );
  }

  Transform findIndicatorTransform(WidgetTester tester) {
    return tester.widget<Transform>(
      find.descendant(
        of: find.descendant(
          of: find.byType(IncomeExpenseToggle),
          matching: find.byType(Positioned),
        ),
        matching: find.byType(Transform),
      ),
    );
  }

  DecoratedBox findIndicatorBox(WidgetTester tester) {
    return tester.widget<DecoratedBox>(
      find.descendant(
        of: find.descendant(
          of: find.byType(IncomeExpenseToggle),
          matching: find.byType(Positioned),
        ),
        matching: find.byType(DecoratedBox),
      ),
    );
  }

  testWidgets(
      'Expense -> Income animates with compression, spring overshoot, color transition, and settles',
      (WidgetTester tester) async {
    await tester.pumpWidget(wrapToggle(initialIsCredit: false));
    await tester.pump();

    final initialPos = findIndicatorPositioned(tester);
    expect(initialPos.left, equals(0.0));
    final initialWidth = initialPos.width!;
    final initialBox = findIndicatorBox(tester);
    expect((initialBox.decoration as BoxDecoration).color, AppColors.expense);
    expect(find.byIcon(AppIcons.expense), findsOneWidget);
    expect(find.byIcon(AppIcons.income), findsOneWidget);

    // Tap Income
    await tester.tap(find.text('Income'));
    await tester.pump();

    // Early phase (~50ms): indicator slightly compresses (scale < 1.0) as it launches
    await tester.pump(const Duration(milliseconds: 50));
    final earlyTransform = findIndicatorTransform(tester);
    final earlyScaleX = earlyTransform.transform.storage[0];
    expect(earlyScaleX, lessThan(1.0));
    expect(earlyScaleX, greaterThanOrEqualTo(0.88));

    // Mid-flight (~120ms): color should be interpolating between Expense red and Income green
    await tester.pump(const Duration(milliseconds: 70));
    final midBox = findIndicatorBox(tester);
    final midColor = (midBox.decoration as BoxDecoration).color!;
    expect(midColor, isNot(AppColors.expense));
    expect(midColor, isNot(AppColors.income));

    // Overshoot check across frames between 150ms and 300ms
    double maxLeft = 0.0;
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final left = findIndicatorPositioned(tester).left!;
      if (left > maxLeft) maxLeft = left;
    }
    expect(maxLeft, greaterThan(initialWidth));

    // Settle completely
    await tester.pump(const Duration(milliseconds: 500));
    final settledPos = findIndicatorPositioned(tester);
    expect(settledPos.left!, closeTo(initialWidth, 0.5));
    final settledTransform = findIndicatorTransform(tester);
    expect(settledTransform.transform.storage[0], closeTo(1.0, 0.01));
    final settledBox = findIndicatorBox(tester);
    expect(
      (settledBox.decoration as BoxDecoration).color,
      AppColors.income,
    );
  });

  testWidgets(
      'Income -> Expense applies the same spring compression and bounce in reverse',
      (WidgetTester tester) async {
    await tester.pumpWidget(wrapToggle(initialIsCredit: true));
    await tester.pump();

    final initialPos = findIndicatorPositioned(tester);
    final tabWidth = initialPos.width!;
    expect(initialPos.left!, closeTo(tabWidth, 0.1));
    expect(
      (findIndicatorBox(tester).decoration as BoxDecoration).color,
      AppColors.income,
    );

    // Tap Expense
    await tester.tap(find.text('Expense'));
    await tester.pump();

    // Early compression
    await tester.pump(const Duration(milliseconds: 50));
    final earlyScaleX = findIndicatorTransform(tester).transform.storage[0];
    expect(earlyScaleX, lessThan(1.0));

    // Reverse overshoot (< 0.0) before settling at 0.0
    double minLeft = tabWidth;
    for (int i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final left = findIndicatorPositioned(tester).left!;
      if (left < minLeft) minLeft = left;
    }
    expect(minLeft, lessThan(0.0));

    await tester.pump(const Duration(milliseconds: 500));
    expect(findIndicatorPositioned(tester).left!, closeTo(0.0, 0.5));
    expect(
      (findIndicatorBox(tester).decoration as BoxDecoration).color,
      AppColors.expense,
    );
  });

  testWidgets('Rapid repeated taps remain responsive and settle without glitches',
      (WidgetTester tester) async {
    bool latestMode = false;
    await tester.pumpWidget(
      wrapToggle(
        initialIsCredit: false,
        onModeChanged: (v) => latestMode = v,
      ),
    );
    await tester.pump();

    final tabWidth = findIndicatorPositioned(tester).width!;

    // Rapid alternating taps mid-animation
    await tester.tap(find.text('Income'));
    await tester.pump(const Duration(milliseconds: 45));
    await tester.tap(find.text('Expense'));
    await tester.pump(const Duration(milliseconds: 45));
    await tester.tap(find.text('Income'));
    await tester.pump(const Duration(milliseconds: 45));
    await tester.tap(find.text('Expense'));
    await tester.pump(const Duration(milliseconds: 45));
    await tester.tap(find.text('Income'));

    expect(latestMode, isTrue);

    await tester.pumpAndSettle();

    final settledPos = findIndicatorPositioned(tester);
    expect(settledPos.left!, closeTo(tabWidth, 0.5));
    expect(
      findIndicatorTransform(tester).transform.storage[0],
      closeTo(1.0, 0.01),
    );
    expect(
      (findIndicatorBox(tester).decoration as BoxDecoration).color,
      AppColors.income,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Dark mode uses dark-accessible Income/Expense accent colors',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      wrapToggle(initialIsCredit: false, theme: AppTheme.darkTheme),
    );
    await tester.pump();

    expect(
      (findIndicatorBox(tester).decoration as BoxDecoration).color,
      AppColors.expense,
    );

    await tester.tap(find.text('Income'));
    await tester.pumpAndSettle();

    expect(
      (findIndicatorBox(tester).decoration as BoxDecoration).color,
      AppColors.primaryButtonDark,
    );
  });

  testWidgets('Respects disableAnimations accessibility setting',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      wrapToggle(initialIsCredit: false, disableAnimations: true),
    );
    await tester.pump();

    final tabWidth = findIndicatorPositioned(tester).width!;

    await tester.tap(find.text('Income'));
    await tester.pump();

    // Immediately snapped without waiting for spring duration
    expect(findIndicatorPositioned(tester).left!, closeTo(tabWidth, 0.01));
    expect(
      (findIndicatorBox(tester).decoration as BoxDecoration).color,
      AppColors.income,
    );
  });
}

class _ToggleHost extends StatefulWidget {
  final bool initialIsCredit;
  final ValueChanged<bool>? onModeChanged;

  const _ToggleHost({
    required this.initialIsCredit,
    this.onModeChanged,
  });

  @override
  State<_ToggleHost> createState() => _ToggleHostState();
}

class _ToggleHostState extends State<_ToggleHost> {
  late bool _isCredit;

  @override
  void initState() {
    super.initState();
    _isCredit = widget.initialIsCredit;
  }

  @override
  Widget build(BuildContext context) {
    return IncomeExpenseToggle(
      isCredit: _isCredit,
      onChanged: (value) {
        setState(() => _isCredit = value);
        widget.onModeChanged?.call(value);
      },
    );
  }
}

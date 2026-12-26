import 'dart:async';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/custom_widgets/animated_save_button.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/add_edit_expense_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  testWidgets(
      'Sequential 3-phase Save button: morphing (480ms, no tick/loader) -> successTick (400ms+350ms) -> saving -> idle',
      (WidgetTester tester) async {
    int saveCallCount = 0;
    Completer<bool>? saveCompleter;
    final buttonKey = GlobalKey<AnimatedSaveButtonState>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Center(
              child: AnimatedSaveButton(
                key: buttonKey,
                buttonKey: const Key('test_save_btn'),
                label: 'Save Expense',
                height: 52,
                idleBorderRadius: 14,
                onSave: () {
                  saveCallCount++;
                  saveCompleter = Completer<bool>();
                  return saveCompleter!.future;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final idleSize = tester.getSize(find.byType(AnimatedContainer));
    expect(idleSize.height, equals(52));
    expect(idleSize.width, greaterThan(200));
    expect(buttonKey.currentState!.state, SaveButtonState.idle);
    expect(find.text('Save Expense'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Tap Save -> enters PHASE 1 (morphing)
    await tester.tap(find.byKey(const Key('test_save_btn')));
    await tester.pump();
    expect(buttonKey.currentState!.state, SaveButtonState.morphing);

    // Rapid duplicate taps during morphing must be ignored
    await tester.tap(find.byKey(const Key('test_save_btn')));
    await tester.tap(find.byKey(const Key('test_save_btn')));
    expect(saveCallCount, equals(0));

    // Mid-morphing (240ms): no loader, no checkmark, original color preserved
    await tester.pump(const Duration(milliseconds: 240));
    expect(buttonKey.currentState!.state, SaveButtonState.morphing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('save_btn_tick')), findsNothing);
    expect(saveCallCount, equals(0));
    final morphBtn = tester.widget<ElevatedButton>(
      find.byKey(const Key('test_save_btn')),
    );
    expect(
      morphBtn.style?.backgroundColor?.resolve({}),
      equals(AppColors.primary),
    );

    // Complete Phase 1 (total 480ms): button is now a circle and transitions to PHASE 2 (successTick)
    await tester.pump(const Duration(milliseconds: 240));
    await tester.pump();
    final circleSize = tester.getSize(find.byType(AnimatedContainer));
    expect(circleSize.width, closeTo(52, 0.5));
    expect(circleSize.height, equals(52));
    expect(buttonKey.currentState!.state, SaveButtonState.successTick);
    expect(find.byKey(const ValueKey('save_btn_tick')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(saveCallCount, equals(0));

    // During tick draw + hold (750ms total): save STILL has not executed
    await tester.pump(const Duration(milliseconds: 500));
    expect(buttonKey.currentState!.state, SaveButtonState.successTick);
    expect(saveCallCount, equals(0));

    // Complete Phase 2 (remaining 250ms): transitions to PHASE 3 (saving) and executes onSave()
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(buttonKey.currentState!.state, SaveButtonState.saving);
    expect(saveCallCount, equals(1));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Complete actual save operation -> restores to idle
    saveCompleter!.complete(true);
    await tester.pumpAndSettle();
    expect(buttonKey.currentState!.state, SaveButtonState.idle);
    expect(
      tester.getSize(find.byType(AnimatedContainer)).width,
      closeTo(idleSize.width, 0.5),
    );
  });

  testWidgets(
      'Save failure in Phase 3 transitions to error, restores button, and allows retry',
      (WidgetTester tester) async {
    int saveCallCount = 0;
    bool shouldFail = true;
    final buttonKey = GlobalKey<AnimatedSaveButtonState>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Center(
              child: AnimatedSaveButton(
                key: buttonKey,
                buttonKey: const Key('test_save_btn'),
                label: 'Save Expense',
                height: 52,
                idleBorderRadius: 14,
                onSave: () async {
                  saveCallCount++;
                  return !shouldFail;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final idleWidth = tester.getSize(find.byType(AnimatedContainer)).width;

    // Tap Save and advance through Phase 1 (480ms) + Phase 2 (750ms)
    await tester.tap(find.byKey(const Key('test_save_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 480));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pump();

    expect(saveCallCount, equals(1));
    expect(buttonKey.currentState!.state, SaveButtonState.error);

    // Wait for width restore animation
    await tester.pump(const Duration(milliseconds: 480));
    expect(
      tester.getSize(find.byType(AnimatedContainer)).width,
      closeTo(idleWidth, 0.5),
    );
    expect(find.text('Save Expense'), findsOneWidget);
    final errorBtn = tester.widget<ElevatedButton>(
      find.byKey(const Key('test_save_btn')),
    );
    expect(
      errorBtn.style?.backgroundColor?.resolve({}),
      equals(AppColors.expense),
    );

    // Retry succeeds
    shouldFail = false;
    await tester.tap(find.byKey(const Key('test_save_btn')));
    await tester.pump();
    expect(buttonKey.currentState!.state, SaveButtonState.morphing);

    await tester.pump(const Duration(milliseconds: 480));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pump();
    expect(saveCallCount, equals(2));
    expect(buttonKey.currentState!.state, SaveButtonState.idle);

    // Flush any remaining animations cleanly
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Disabled Save button is greyed out, ignores taps, and active submission is not interrupted if enabled flips false',
      (WidgetTester tester) async {
    int saveCallCount = 0;
    bool enabled = false;
    late StateSetter hostSetState;
    final buttonKey = GlobalKey<AnimatedSaveButtonState>();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  hostSetState = setState;
                  return AnimatedSaveButton(
                    key: buttonKey,
                    buttonKey: const Key('test_save_btn'),
                    enabled: enabled,
                    label: 'Save Expense',
                    height: 52,
                    idleBorderRadius: 14,
                    backgroundColor: AppColors.expense,
                    foregroundColor: Colors.white,
                    onSave: () async {
                      saveCallCount++;
                      return true;
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Disabled initially: greyed out, onPressed is null, taps do nothing
    final disabledBtn = tester.widget<ElevatedButton>(
      find.byKey(const Key('test_save_btn')),
    );
    expect(disabledBtn.onPressed, isNull);
    expect(
      disabledBtn.style?.backgroundColor?.resolve({}),
      equals(const Color(0xFFD5D1C8)),
    );
    await tester.tap(find.byKey(const Key('test_save_btn')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(buttonKey.currentState!.state, SaveButtonState.idle);
    expect(saveCallCount, equals(0));

    // Enable -> switches to Expense red color and becomes tappable
    hostSetState(() => enabled = true);
    await tester.pumpAndSettle();
    final enabledBtn = tester.widget<ElevatedButton>(
      find.byKey(const Key('test_save_btn')),
    );
    expect(enabledBtn.onPressed, isNotNull);
    expect(
      enabledBtn.style?.backgroundColor?.resolve({}),
      equals(AppColors.expense),
    );

    // Start submission, then flip enabled to false mid-morph -> must still complete save
    await tester.tap(find.byKey(const Key('test_save_btn')));
    await tester.pump();
    expect(buttonKey.currentState!.state, SaveButtonState.morphing);

    hostSetState(() => enabled = false);
    await tester.pump(const Duration(milliseconds: 480));
    await tester.pump();
    expect(buttonKey.currentState!.state, SaveButtonState.successTick);

    await tester.pump(const Duration(milliseconds: 750));
    await tester.pump();
    expect(saveCallCount, equals(1));
  });

  testWidgets(
      'AddEditExpenseSheet dynamically enables/disables Save and updates Income/Expense theme color',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: AddEditExpenseSheet(
            bookId: '1',
            basicAuth: 'test',
            categories: const [
              {'id': 1, 'name': 'Food', 'icon': 'Food'},
              {'id': 2, 'name': 'Cash', 'icon': 'Money'},
            ],
            onExpenseSaved: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final saveEntryFinder = find.widgetWithText(ElevatedButton, 'Save entry');

    // Initial state: disabled & greyed out
    expect(tester.widget<ElevatedButton>(saveEntryFinder).onPressed, isNull);
    expect(
      tester
          .widget<ElevatedButton>(saveEntryFinder)
          .style
          ?.backgroundColor
          ?.resolve({}),
      equals(const Color(0xFFD5D1C8)),
    );

    // Enter description only -> still disabled
    await tester.enterText(
        find.widgetWithText(TextField, 'Description'), 'Groceries');
    await tester.pump();
    expect(tester.widget<ElevatedButton>(saveEntryFinder).onPressed, isNull);

    // Enter valid amount -> enabled with Expense red color
    await tester.tap(find.text('5').last);
    await tester.tap(find.text('0').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<ElevatedButton>(saveEntryFinder).onPressed, isNotNull);
    expect(
      tester
          .widget<ElevatedButton>(saveEntryFinder)
          .style
          ?.backgroundColor
          ?.resolve({}),
      equals(AppColors.expense),
    );

    // Switch to Income -> enabled with Income green color
    await tester.tap(find.text('Income'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.widget<ElevatedButton>(saveEntryFinder).onPressed, isNotNull);
    expect(
      tester
          .widget<ElevatedButton>(saveEntryFinder)
          .style
          ?.backgroundColor
          ?.resolve({}),
      equals(AppColors.income),
    );

    // Clear description -> immediately disabled & greyed out again
    await tester.enterText(find.widgetWithText(TextField, 'Description'), '');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<ElevatedButton>(saveEntryFinder).onPressed, isNull);
    expect(
      tester
          .widget<ElevatedButton>(saveEntryFinder)
          .style
          ?.backgroundColor
          ?.resolve({}),
      equals(const Color(0xFFD5D1C8)),
    );
  });
}

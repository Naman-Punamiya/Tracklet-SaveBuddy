import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/custom_widgets/custom_textfield.dart';
import 'package:expense_tracker/custom_widgets/password_peek_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'CustomTextfield reveals only the latest typed character for 1 second, restarts on rapid typing, and preserves plaintext controller value',
      (WidgetTester tester) async {
    final externalController = TextEditingController();
    addTearDown(externalController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: CustomTextfield(
              textEditingController: externalController,
              hintText: 'Password',
              icon: Icons.lock_outline,
              isPassword: true,
            ),
          ),
        ),
      ),
    );

    TextField findTextField() => tester.widget<TextField>(find.byType(TextField));

    String renderedSpanText() {
      final tf = findTextField();
      final ctx = tester.element(find.byType(TextField));
      return tf.controller!
          .buildTextSpan(context: ctx, withComposing: false)
          .toPlainText();
    }

    // Initially obscured
    expect(findTextField().obscureText, isTrue);

    // Type 'a'
    await tester.enterText(find.byType(TextField), 'a');
    await tester.pump();
    expect(externalController.text, equals('a'));
    expect(findTextField().obscureText, isFalse);
    expect(renderedSpanText(), equals('a'));

    // Rapidly type 'b' after 300ms -> 'a' masked immediately, 'b' visible
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField), 'ab');
    await tester.pump();
    expect(externalController.text, equals('ab'));
    expect(findTextField().obscureText, isFalse);
    expect(renderedSpanText(), equals('•b'));

    // Type 'c' after 800ms (past 1s from 'a', <1s from 'b') -> timer restarts for 'c'
    await tester.pump(const Duration(milliseconds: 800));
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.pump();
    expect(externalController.text, equals('abc'));
    expect(findTextField().obscureText, isFalse);
    expect(renderedSpanText(), equals('••c'));

    // 500ms later: 'c' is STILL visible because timer restarted
    await tester.pump(const Duration(milliseconds: 500));
    expect(findTextField().obscureText, isFalse);
    expect(renderedSpanText(), equals('••c'));

    // Remaining 500ms passes (1s total after 'c'): masked again
    await tester.pump(const Duration(milliseconds: 500));
    expect(findTextField().obscureText, isTrue);
    expect(externalController.text, equals('abc'));
  });

  testWidgets(
      'Deletion, multi-char paste, and cursor movement mask immediately; eye toggle shows/hides full password',
      (WidgetTester tester) async {
    final externalController = TextEditingController();
    addTearDown(externalController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: CustomTextfield(
              textEditingController: externalController,
              hintText: 'Password',
              icon: Icons.lock_outline,
              isPassword: true,
            ),
          ),
        ),
      ),
    );

    TextField findTextField() => tester.widget<TextField>(find.byType(TextField));

    // Type 'x' -> peeks
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    expect(findTextField().obscureText, isFalse);

    // Move cursor -> hides peek immediately
    findTextField().controller!.selection =
        const TextSelection.collapsed(offset: 0);
    await tester.pump();
    expect(findTextField().obscureText, isTrue);

    // Paste multiple characters -> stays masked
    await tester.enterText(find.byType(TextField), 'x1234');
    await tester.pump();
    expect(findTextField().obscureText, isTrue);

    // Type '5' -> peeks '5'
    await tester.enterText(find.byType(TextField), 'x12345');
    await tester.pump();
    expect(findTextField().obscureText, isFalse);

    // Delete '5' -> masks immediately
    await tester.enterText(find.byType(TextField), 'x1234');
    await tester.pump();
    expect(findTextField().obscureText, isTrue);

    // Eye toggle ON -> shows full plaintext
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(findTextField().obscureText, isFalse);
    final ctx = tester.element(find.byType(TextField));
    expect(
      findTextField()
          .controller!
          .buildTextSpan(context: ctx, withComposing: false)
          .toPlainText(),
      equals('x1234'),
    );

    // Eye toggle OFF -> masks again
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(findTextField().obscureText, isTrue);
  });

  testWidgets('PasswordDialogField peeks latest character for 1 second',
      (WidgetTester tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PasswordDialogField(
              controller: controller,
              labelText: 'New Password',
              prefixIcon: Icons.lock_reset_rounded,
            ),
          ),
        ),
      ),
    );

    TextField findTextField() => tester.widget<TextField>(find.byType(TextField));

    await tester.enterText(find.byType(TextField), 'p');
    await tester.pump();
    expect(findTextField().obscureText, isFalse);

    await tester.pump(const Duration(seconds: 1));
    expect(findTextField().obscureText, isTrue);
    expect(controller.text, equals('p'));
  });
}

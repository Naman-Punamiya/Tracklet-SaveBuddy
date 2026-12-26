import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const expectedBarrier = Color(0x9E000000);

  test('Light and dark themes configure ~62% modal barrier and elevation', () {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      expect(theme.dialogTheme.barrierColor, equals(expectedBarrier));
      expect(theme.dialogTheme.elevation, equals(12));
      expect(theme.dialogTheme.surfaceTintColor, equals(Colors.transparent));
      expect(
        theme.bottomSheetTheme.modalBarrierColor,
        equals(expectedBarrier),
      );
      expect(theme.bottomSheetTheme.modalElevation, equals(12));
      expect(
        theme.bottomSheetTheme.surfaceTintColor,
        equals(Colors.transparent),
      );
    }
  });

  testWidgets(
      'showDialog dims entire background with 62% barrier, blocks background taps, and keeps dialog bright in light and dark mode',
      (WidgetTester tester) async {
    for (final isDark in [false, true]) {
      int backgroundTapCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: isDark ? AppTheme.darkTheme : AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => backgroundTapCount++,
                    child: const Text('Background Action'),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Confirm'),
                          content: const Text('Are you sure?'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                    },
                    child: const Text('Open Dialog'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      expect(find.text('Confirm'), findsOneWidget);

      // Verify ModalBarrier uses the ~62% dimmed overlay
      final barriers = tester.widgetList<ModalBarrier>(
        find.byType(ModalBarrier),
      );
      expect(
        barriers.any((b) => b.color == expectedBarrier),
        isTrue,
      );

      // Verify dialog surface remains bright/unaffected
      final dialogMaterial = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('Confirm'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(
        dialogMaterial.color,
        equals(isDark ? AppColors.darkSurface : AppColors.lightSurface),
      );
      expect(dialogMaterial.elevation, equals(12));

      // Background button is blocked while dialog is open
      await tester.tap(find.text('Background Action'), warnIfMissed: false);
      await tester.pump();
      expect(backgroundTapCount, equals(0));

      // Dismiss dialog cleanly
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm'), findsNothing);
    }
  });

  testWidgets('showModalBottomSheet dims background with 62% modalBarrierColor',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    builder: (_) => const SizedBox(
                      height: 160,
                      child: Center(child: Text('Bottom Sheet Content')),
                    ),
                  );
                },
                child: const Text('Open Sheet'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Sheet'));
    await tester.pumpAndSettle();

    expect(find.text('Bottom Sheet Content'), findsOneWidget);
    final barriers = tester.widgetList<ModalBarrier>(
      find.byType(ModalBarrier),
    );
    expect(
      barriers.any((b) => b.color == expectedBarrier),
      isTrue,
    );
  });
}

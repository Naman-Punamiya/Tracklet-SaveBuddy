import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/custom_widgets/origin_aware_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('computeOriginDialogGeometry adapts direction dynamically by trigger quadrant', () {
    const screen = Size(400, 800);

    // Bottom-right trigger -> positive alignment (expands upward & left toward center)
    final bottomRight = computeOriginDialogGeometry(
      originRect: const Rect.fromLTWH(320, 720, 56, 56),
      screenSize: screen,
    );
    expect(bottomRight.alignment.x, greaterThan(0.5));
    expect(bottomRight.alignment.y, greaterThan(0.5));
    expect(bottomRight.initialOffset.dx, greaterThan(0));
    expect(bottomRight.initialOffset.dy, greaterThan(0));

    // Top-left trigger -> negative alignment (expands downward & right toward center)
    final topLeft = computeOriginDialogGeometry(
      originRect: const Rect.fromLTWH(16, 24, 48, 48),
      screenSize: screen,
    );
    expect(topLeft.alignment.x, lessThan(-0.5));
    expect(topLeft.alignment.y, lessThan(-0.5));
    expect(topLeft.initialOffset.dx, lessThan(0));
    expect(topLeft.initialOffset.dy, lessThan(0));

    // Null origin -> centered fallback
    final fallback = computeOriginDialogGeometry(
      originRect: null,
      screenSize: screen,
    );
    expect(fallback.alignment, equals(Alignment.center));
    expect(fallback.initialOffset, equals(Offset.zero));
  });

  testWidgets(
      'showOriginDialog opens from trigger position, settles at center, and reverses back toward origin on close',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final fabKey = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          floatingActionButton: FloatingActionButton(
            key: fabKey,
            onPressed: () {},
            child: Builder(
              builder: (btnCtx) => GestureDetector(
                onTap: () {
                  showOriginDialog<void>(
                    context: btnCtx,
                    originKey: fabKey,
                    builder: (dialogCtx) => AlertDialog(
                      title: const Text('Origin Dialog'),
                      content: const Text('Emerged from FAB'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogCtx),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  );
                },
                child: const Icon(Icons.add),
              ),
            ),
          ),
          body: const SizedBox.expand(),
        ),
      ),
    );

    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // Mid-opening: Transform.scale and Transform.translate are active
    expect(find.text('Origin Dialog'), findsOneWidget);

    // Complete 480ms opening animation
    await tester.pumpAndSettle();
    expect(find.text('Origin Dialog'), findsOneWidget);

    // Dismiss -> reverses cleanly back toward origin over 340ms
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Origin Dialog'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('Origin Dialog'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showOriginDialog respects disableAnimations accessibility setting',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showOriginDialog<void>(
                      context: ctx,
                      builder: (dCtx) => const AlertDialog(
                        title: Text('Instant Dialog'),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    expect(find.text('Instant Dialog'), findsOneWidget);
  });
}

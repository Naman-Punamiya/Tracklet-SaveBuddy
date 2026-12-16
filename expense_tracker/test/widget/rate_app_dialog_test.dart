import 'package:expense_tracker/custom_widgets/rate_app_dialog.dart';
import 'package:expense_tracker/services/review_prompt_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildHost({required ReviewPromptService service}) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => RateAppDialog.showIfEligible(
                context,
                service: service,
              ),
              child: const Text('Trigger'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('does not open dialog below 10 entries', (tester) async {
    final service = ReviewPromptService(
      totalExpenseCountProvider: () async => 9,
      openStoreHandler: () async => true,
    );

    await tester.pumpWidget(buildHost(service: service));
    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    expect(find.text('Rate Tracklet SaveBuddy'), findsNothing);
  });

  testWidgets('renders all elements and handles star selection + Play Store tap',
      (tester) async {
    bool openedStore = false;
    final service = ReviewPromptService(
      totalExpenseCountProvider: () async => 10,
      openStoreHandler: () async {
        openedStore = true;
        return true;
      },
    );

    await tester.pumpWidget(buildHost(service: service));
    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    expect(find.text('Enjoying your notebook?'), findsOneWidget);
    expect(find.text('Rate Tracklet SaveBuddy'), findsOneWidget);
    expect(
      find.text(
        'A quick rating helps others find the app and helps us keep making it better.',
      ),
      findsOneWidget,
    );
    expect(find.text('Tap a star to rate'), findsOneWidget);
    expect(find.text('Rate on Play Store'), findsOneWidget);
    expect(find.text('Maybe later'), findsOneWidget);
    expect(find.text("Don't ask again"), findsOneWidget);

    await tester.tap(find.byKey(const Key('rate_dialog_star_4')));
    await tester.pump();
    expect(find.text('You rated 4 of 5 stars'), findsOneWidget);

    await tester.tap(find.byKey(const Key('rate_dialog_play_store_button')));
    await tester.pumpAndSettle();

    expect(openedStore, isTrue);
    expect(find.text('Rate Tracklet SaveBuddy'), findsNothing);
    expect(await service.getStatus(), ReviewPromptStatus.rated);
  });

  testWidgets('Maybe later snoozes and closes dialog', (tester) async {
    final service = ReviewPromptService(
      totalExpenseCountProvider: () async => 10,
      openStoreHandler: () async => true,
    );

    await tester.pumpWidget(buildHost(service: service));
    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('rate_dialog_maybe_later_button')));
    await tester.pumpAndSettle();

    expect(find.text('Rate Tracklet SaveBuddy'), findsNothing);
    expect(await service.getStatus(), ReviewPromptStatus.snoozed);
    expect(await service.shouldShowPrompt(), isFalse);
  });

  testWidgets("Don't ask again opts out permanently", (tester) async {
    final service = ReviewPromptService(
      totalExpenseCountProvider: () async => 10,
      openStoreHandler: () async => true,
    );

    await tester.pumpWidget(buildHost(service: service));
    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('rate_dialog_dont_ask_button')));
    await tester.pumpAndSettle();

    expect(find.text('Rate Tracklet SaveBuddy'), findsNothing);
    expect(await service.getStatus(), ReviewPromptStatus.optedOut);
    expect(await service.shouldShowPrompt(), isFalse);
  });
}

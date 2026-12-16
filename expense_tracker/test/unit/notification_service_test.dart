import 'package:expense_tracker/services/notification_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('expense_tracker/notifications');
  final List<MethodCall> recordedCalls = [];

  setUp(() {
    recordedCalls.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      recordedCalls.add(call);
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('AppNotificationService.nextReminderTimes', () {
    test('schedules both noon and night today when called in the morning', () {
      final now = DateTime(2026, 12, 16, 9, 15);
      final times = AppNotificationService.nextReminderTimes(now);

      expect(times.noon, DateTime(2026, 12, 16, 12, 0));
      expect(times.night, DateTime(2026, 12, 16, 22, 30));
    });

    test('rolls noon to tomorrow when already past noon', () {
      final now = DateTime(2026, 12, 16, 12, 0);
      final times = AppNotificationService.nextReminderTimes(now);

      expect(times.noon, DateTime(2026, 12, 17, 12, 0));
      expect(times.night, DateTime(2026, 12, 16, 22, 30));
    });

    test('rolls both slots to tomorrow when late at night', () {
      final now = DateTime(2026, 12, 16, 23, 0);
      final times = AppNotificationService.nextReminderTimes(now);

      expect(times.noon, DateTime(2026, 12, 17, 12, 0));
      expect(times.night, DateTime(2026, 12, 17, 22, 30));
    });
  });

  group('AppNotificationService MethodChannel integration', () {
    test('scheduleDailyReminder and stopDailyReminder invoke native channel',
        () async {
      final granted = await AppNotificationService.instance
          .scheduleDailyReminder(requestPermission: true);
      expect(granted, isTrue);

      await AppNotificationService.instance.stopDailyReminder();

      expect(recordedCalls.length, 2);
      expect(recordedCalls[0].method, 'scheduleDailyReminders');
      expect(recordedCalls[0].arguments, {'requestPermission': true});
      expect(recordedCalls[1].method, 'cancelDailyReminders');
    });

    test('init schedules reminders when enabled and skips when disabled',
        () async {
      SharedPreferences.setMockInitialValues({'daily_reminder_enabled': false});
      await AppNotificationService.instance.init();
      await Future<void>.delayed(Duration.zero);
      expect(recordedCalls, isEmpty);

      SharedPreferences.setMockInitialValues({'daily_reminder_enabled': true});
      await AppNotificationService.instance.init();
      await Future<void>.delayed(Duration.zero);
      expect(recordedCalls.length, 1);
      expect(recordedCalls.first.method, 'scheduleDailyReminders');
    });
  });
}

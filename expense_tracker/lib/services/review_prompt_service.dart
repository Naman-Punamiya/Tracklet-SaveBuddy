import 'package:expense_tracker/database/database_helper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ReviewPromptStatus {
  none,
  snoozed,
  rated,
  optedOut,
}

/// Manages eligibility and persistence for the in-app Play Store review dialog.
///
/// The prompt is shown once the user has recorded at least [entryThreshold]
/// entries across all books (active and archived), unless they have already
/// rated the app, opted out ("Don't ask again"), or snoozed ("Maybe later").
class ReviewPromptService {
  static const int entryThreshold = 10;
  static const int snoozeEntryDelta = 10;

  static const String _statusKey = 'review_prompt_status_v1';
  static const String _snoozeUntilCountKey = 'review_prompt_snooze_until_count_v1';
  static const String _selectedRatingKey = 'review_prompt_selected_rating_v1';

  static const MethodChannel _channel = MethodChannel('expense_tracker/review');

  static final ReviewPromptService instance = ReviewPromptService();

  final Future<int> Function() _totalExpenseCountProvider;
  final Future<SharedPreferences> Function() _prefsProvider;
  final Future<bool> Function() _openStoreHandler;

  bool _isDialogShowing = false;

  ReviewPromptService({
    Future<int> Function()? totalExpenseCountProvider,
    Future<SharedPreferences> Function()? prefsProvider,
    Future<bool> Function()? openStoreHandler,
  })  : _totalExpenseCountProvider = totalExpenseCountProvider ??
            (() => DatabaseHelper.instance.getTotalExpenseCount()),
        _prefsProvider = prefsProvider ?? SharedPreferences.getInstance,
        _openStoreHandler = openStoreHandler ?? _defaultOpenPlayStore;

  bool get isDialogShowing => _isDialogShowing;

  void setDialogShowing(bool showing) {
    _isDialogShowing = showing;
  }

  static Future<bool> _defaultOpenPlayStore() async {
    try {
      final result = await _channel.invokeMethod<bool>('openPlayStore');
      return result ?? false;
    } catch (e) {
      debugPrint('Failed to open Play Store: $e');
      return false;
    }
  }

  Future<ReviewPromptStatus> getStatus() async {
    final prefs = await _prefsProvider();
    final raw = prefs.getString(_statusKey);
    return ReviewPromptStatus.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => ReviewPromptStatus.none,
    );
  }

  /// Returns `true` when the review dialog should be presented to the user.
  Future<bool> shouldShowPrompt() async {
    if (_isDialogShowing) return false;

    final prefs = await _prefsProvider();
    final raw = prefs.getString(_statusKey);
    final status = ReviewPromptStatus.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => ReviewPromptStatus.none,
    );

    if (status == ReviewPromptStatus.rated ||
        status == ReviewPromptStatus.optedOut) {
      return false;
    }

    final int totalCount = await _totalExpenseCountProvider();
    if (totalCount < entryThreshold) {
      return false;
    }

    if (status == ReviewPromptStatus.snoozed) {
      final int snoozeUntil =
          prefs.getInt(_snoozeUntilCountKey) ?? (entryThreshold + snoozeEntryDelta);
      return totalCount >= snoozeUntil;
    }

    return true;
  }

  Future<void> markRated({int? stars}) async {
    final prefs = await _prefsProvider();
    await prefs.setString(_statusKey, ReviewPromptStatus.rated.name);
    if (stars != null && stars >= 1 && stars <= 5) {
      await prefs.setInt(_selectedRatingKey, stars);
    }
  }

  Future<void> markOptedOut() async {
    final prefs = await _prefsProvider();
    await prefs.setString(_statusKey, ReviewPromptStatus.optedOut.name);
  }

  Future<void> markMaybeLater() async {
    final prefs = await _prefsProvider();
    final int currentCount = await _totalExpenseCountProvider();
    final int nextThreshold =
        (currentCount < entryThreshold ? entryThreshold : currentCount) +
            snoozeEntryDelta;
    await prefs.setString(_statusKey, ReviewPromptStatus.snoozed.name);
    await prefs.setInt(_snoozeUntilCountKey, nextThreshold);
  }

  Future<bool> openPlayStore() => _openStoreHandler();
}

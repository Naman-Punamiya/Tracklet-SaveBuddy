import 'dart:async';
import 'dart:convert';

import 'package:expense_tracker/database/database_helper.dart';
import 'package:expense_tracker/repositories/repository.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/money_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Abstraction over native home widget platform calls for unit/widget testing.
abstract class HomeWidgetAdapter {
  Future<bool> isPlatformSupported();
  Future<bool?> saveWidgetData<T>(String id, T? data);
  Future<T?> getWidgetData<T>(String id, {T? defaultValue});
  Future<bool?> updateWidget({
    String? androidName,
    String? qualifiedAndroidName,
  });
  Future<Uri?> initiallyLaunchedFromHomeWidget();
  Stream<Uri?> get widgetClicked;
  Future<List<int>> getInstalledWidgetIds();
  Future<void> openMainApp();
  Future<void> closePopup();
  Future<bool> requestPinWidget({
    String? androidName,
    String? qualifiedAndroidName,
  });
}

class DefaultHomeWidgetAdapter implements HomeWidgetAdapter {
  static const MethodChannel _channel =
      MethodChannel('expense_tracker/home_widget');
  static const EventChannel _eventChannel =
      EventChannel('expense_tracker/home_widget_updates');

  const DefaultHomeWidgetAdapter();

  @override
  Future<bool> isPlatformSupported() async {
    try {
      await _channel.invokeMethod<dynamic>('getWidgetData', {
        'id': '__ping__',
        'defaultValue': null,
      });
      return true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<bool?> saveWidgetData<T>(String id, T? data) =>
      _channel.invokeMethod<bool>('saveWidgetData', {
        'id': id,
        'data': data,
      });

  @override
  Future<T?> getWidgetData<T>(String id, {T? defaultValue}) =>
      _channel.invokeMethod<T>('getWidgetData', {
        'id': id,
        'defaultValue': defaultValue,
      });

  @override
  Future<bool?> updateWidget({
    String? androidName,
    String? qualifiedAndroidName,
  }) =>
      _channel.invokeMethod<bool>('updateWidget', {
        'android': androidName,
        'qualifiedAndroidName': qualifiedAndroidName,
      });

  @override
  Future<Uri?> initiallyLaunchedFromHomeWidget() async {
    final raw = await _channel.invokeMethod<String>(
      'initiallyLaunchedFromHomeWidget',
    );
    if (raw == null || raw.isEmpty) return null;
    return Uri.tryParse(raw);
  }

  @override
  Stream<Uri?> get widgetClicked =>
      _eventChannel.receiveBroadcastStream().map((event) {
        if (event is String && event.isNotEmpty) {
          return Uri.tryParse(event);
        }
        return null;
      });

  @override
  Future<List<int>> getInstalledWidgetIds() async {
    try {
      final raw = await _channel.invokeListMethod<int>('getInstalledWidgetIds');
      return raw ?? const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> openMainApp() async {
    try {
      await _channel.invokeMethod<bool>('openMainApp');
    } catch (_) {}
  }

  @override
  Future<void> closePopup() async {
    try {
      await _channel.invokeMethod<bool>('closePopup');
    } catch (_) {}
  }

  @override
  Future<bool> requestPinWidget({
    String? androidName,
    String? qualifiedAndroidName,
  }) async {
    try {
      final result = await _channel.invokeMethod<bool>('requestPinWidget', {
        'android': androidName,
        'qualifiedAndroidName': qualifiedAndroidName,
      });
      return result ?? false;
    } catch (_) {
      return false;
    }
  }
}

class WidgetBookResolution {
  final List<Map<String, dynamic>> availableBooks;
  final Map<String, dynamic>? selectedBook;
  final int? configuredBookId;
  final bool configuredBookWasDeleted;

  const WidgetBookResolution({
    required this.availableBooks,
    required this.selectedBook,
    required this.configuredBookId,
    required this.configuredBookWasDeleted,
  });

  bool get hasBooks => availableBooks.isNotEmpty;
}

/// Manages Android Home Screen Widget configuration, default book persistence,
/// recent expense snapshots, and deep-link routing without touching SQLite
/// directly from native Android code.
class HomeWidgetService {
  HomeWidgetService._({
    HomeWidgetAdapter? adapter,
    DatabaseHelper? dbHelper,
  })  : _adapter = adapter ?? const DefaultHomeWidgetAdapter(),
        _dbHelper = dbHelper ?? DatabaseHelper.instance;

  @visibleForTesting
  HomeWidgetService.forTesting({
    required HomeWidgetAdapter adapter,
    DatabaseHelper? dbHelper,
  })  : _adapter = adapter,
        _dbHelper = dbHelper ?? DatabaseHelper.instance;

  static final HomeWidgetService instance = HomeWidgetService._();

  static const String androidPackage = 'com.ndevstudios.trackletsavebuddy';
  static const String smallWidgetQualifiedName =
      '$androidPackage.QuickExpenseSmallWidgetProvider';
  static const String mediumWidgetQualifiedName =
      '$androidPackage.QuickExpenseMediumWidgetProvider';
  static const String spentThisMonthWidgetQualifiedName =
      '$androidPackage.SpentThisMonthWidgetProvider';
  static const String quickActionsWidgetQualifiedName =
      '$androidPackage.QuickActionsWidgetProvider';
  static const String recentEntriesWidgetQualifiedName =
      '$androidPackage.RecentEntriesWidgetProvider';

  static const String launchScheme = 'tracklet';
  static const String quickExpenseHost = 'quick-expense';

  // Shared widget data keys read by Android RemoteViews via HomeWidgetPlugin.getData(context)
  static const String keyDefaultBookId = 'widget_default_book_id';
  static const String keyDefaultBookName = 'widget_default_book_name';
  static const String keyCurrencySymbol = 'widget_currency_symbol';
  static const String keyRecentDesc = 'widget_recent_expense_desc';
  static const String keyRecentAmount = 'widget_recent_expense_amount';
  static const String keyRecentMeta = 'widget_recent_expense_meta';
  static const String keyHasBooks = 'widget_has_books';
  static const String keyOwnerScope = 'widget_owner_scope';
  static const String keyTotalBalance = 'widget_total_balance';
  static const String keyTotalIncome = 'widget_total_income';
  static const String keyTotalSpent = 'widget_total_spent';
  static const String keyMonthSpent = 'widget_month_spent';
  static const String keyMonthSegments = 'widget_month_segments';
  static const String keyBookBalance = 'widget_book_balance';
  static const String keyRecentEntriesJson = 'widget_recent_entries_json';

  static String instanceBookIdKey(int widgetId) => 'widget_book_id_$widgetId';
  static String instanceBookNameKey(int widgetId) =>
      'widget_book_name_$widgetId';
  static String instanceRecentDescKey(int widgetId) =>
      'widget_recent_desc_$widgetId';
  static String instanceRecentAmountKey(int widgetId) =>
      'widget_recent_amount_$widgetId';
  static String instanceRecentMetaKey(int widgetId) =>
      'widget_recent_meta_$widgetId';
  static String instanceBookBalanceKey(int widgetId) =>
      'widget_book_balance_$widgetId';
  static String instanceRecentEntriesJsonKey(int widgetId) =>
      'widget_recent_entries_json_$widgetId';

  static String _prefsScopeBookKey(String ownerScope) =>
      'home_widget_default_book_$ownerScope';
  static String _prefsInstanceBookKey(String ownerScope, int widgetId) =>
      'home_widget_instance_book_${ownerScope}_$widgetId';

  HomeWidgetAdapter _adapter;
  final DatabaseHelper _dbHelper;
  StreamSubscription<DatabaseChangeEvent>? _dataSub;
  StreamSubscription<Uri?>? _clickSub;
  bool _isListening = false;
  bool _isRefreshing = false;
  bool _pendingRefresh = false;

  @visibleForTesting
  void setAdapterForTesting(HomeWidgetAdapter adapter) {
    _adapter = adapter;
  }

  static bool isQuickExpenseUri(Uri? uri) {
    if (uri == null) return false;
    return uri.scheme == launchScheme && uri.host == quickExpenseHost;
  }

  static int? extractWidgetId(Uri? uri) {
    if (uri == null) return null;
    final raw = uri.queryParameters['widgetId'];
    if (raw == null || raw.trim().isEmpty) return null;
    return int.tryParse(raw.trim());
  }

  static bool? extractIsCredit(Uri? uri) {
    if (uri == null) return null;
    final mode = uri.queryParameters['mode']?.trim().toLowerCase();
    if (mode == 'income') return true;
    if (mode == 'expense') return false;
    return null;
  }

  Future<Uri?> getInitialLaunchUri() async {
    try {
      final uri = await _adapter.initiallyLaunchedFromHomeWidget();
      return isQuickExpenseUri(uri) ? uri : null;
    } catch (e) {
      debugPrint('HomeWidgetService.getInitialLaunchUri error: $e');
      return null;
    }
  }

  Future<void> openMainApp() => _adapter.openMainApp();

  Future<void> closePopup() => _adapter.closePopup();

  void startDataSyncListeners() {
    if (_isListening) return;
    _isListening = true;

    CurrencyService.currencyNotifier.addListener(_onCurrencyChanged);
    _dataSub = AppDataEvents.stream.listen((event) {
      switch (event.type) {
        case DataChangeEvent.expenseAdded:
        case DataChangeEvent.expenseUpdated:
        case DataChangeEvent.expenseDeleted:
        case DataChangeEvent.bookAdded:
        case DataChangeEvent.bookUpdated:
        case DataChangeEvent.bookDeleted:
        case DataChangeEvent.bookArchived:
        case DataChangeEvent.bookRestored:
        case DataChangeEvent.syncCompleted:
          unawaited(refreshWidgetState());
          break;
        case DataChangeEvent.categoryAdded:
        case DataChangeEvent.categoryUpdated:
        case DataChangeEvent.categoryDeleted:
        default:
          break;
      }
    });
  }

  Future<void> listenToWidgetClicks(
    void Function(Uri uri) onQuickExpenseClick,
  ) async {
    await _clickSub?.cancel();
    _clickSub = null;
    if (!await _adapter.isPlatformSupported()) return;
    _clickSub = _adapter.widgetClicked.listen(
      (uri) {
        if (uri != null && isQuickExpenseUri(uri)) {
          onQuickExpenseClick(uri);
        }
      },
      onError: (e) {
        debugPrint('HomeWidgetService.widgetClicked error: $e');
      },
    );
  }

  void _onCurrencyChanged() {
    unawaited(refreshWidgetState());
  }

  Future<void> dispose() async {
    CurrencyService.currencyNotifier.removeListener(_onCurrencyChanged);
    await _dataSub?.cancel();
    await _clickSub?.cancel();
    _dataSub = null;
    _clickSub = null;
    _isListening = false;
  }

  String _currentScope([String? overrideScope]) {
    final trimmed = overrideScope?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return AuthSessionService.instance.activeOwnerScope;
  }

  Future<int?> getConfiguredBookId({
    String? ownerScope,
    int? widgetId,
    SharedPreferences? prefs,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final scope = _currentScope(ownerScope);
    if (widgetId != null) {
      final instanceId = sp.getInt(_prefsInstanceBookKey(scope, widgetId));
      if (instanceId != null && instanceId > 0) return instanceId;
    }
    final defaultId = sp.getInt(_prefsScopeBookKey(scope));
    return (defaultId != null && defaultId > 0) ? defaultId : null;
  }

  Future<void> setConfiguredBookId(
    int bookId, {
    String? ownerScope,
    int? widgetId,
    SharedPreferences? prefs,
    bool alsoUpdateGlobalDefault = true,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final scope = _currentScope(ownerScope);
    if (widgetId != null) {
      await sp.setInt(_prefsInstanceBookKey(scope, widgetId), bookId);
    }
    if (alsoUpdateGlobalDefault || widgetId == null) {
      await sp.setInt(_prefsScopeBookKey(scope), bookId);
    }
    await refreshWidgetState(ownerScope: scope, prefs: sp);
  }

  Future<void> clearConfiguredBook({
    String? ownerScope,
    int? widgetId,
    SharedPreferences? prefs,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final scope = _currentScope(ownerScope);
    if (widgetId != null) {
      await sp.remove(_prefsInstanceBookKey(scope, widgetId));
    } else {
      await sp.remove(_prefsScopeBookKey(scope));
    }
    await refreshWidgetState(ownerScope: scope, prefs: sp);
  }

  Future<WidgetBookResolution> resolveBookForQuickExpense({
    String? ownerScope,
    int? widgetId,
    SharedPreferences? prefs,
  }) async {
    final scope = _currentScope(ownerScope);
    final books = await _dbHelper.getLocalBooks(archived: 0, ownerScope: scope);
    final configuredId = await getConfiguredBookId(
      ownerScope: scope,
      widgetId: widgetId,
      prefs: prefs,
    );

    if (books.isEmpty) {
      return WidgetBookResolution(
        availableBooks: const [],
        selectedBook: null,
        configuredBookId: configuredId,
        configuredBookWasDeleted: configuredId != null,
      );
    }

    if (configuredId != null) {
      for (final book in books) {
        final id = int.tryParse(book['id']?.toString() ?? '');
        if (id == configuredId) {
          return WidgetBookResolution(
            availableBooks: books,
            selectedBook: book,
            configuredBookId: configuredId,
            configuredBookWasDeleted: false,
          );
        }
      }
      // Configured book was deleted or archived -> prompt user instead of guessing.
      return WidgetBookResolution(
        availableBooks: books,
        selectedBook: null,
        configuredBookId: configuredId,
        configuredBookWasDeleted: true,
      );
    }

    // No explicit preference saved yet: pick first book for convenience.
    return WidgetBookResolution(
      availableBooks: books,
      selectedBook: books.first,
      configuredBookId: null,
      configuredBookWasDeleted: false,
    );
  }

  Future<
      ({
        String desc,
        String amount,
        String meta,
        String recentEntriesJson,
      })> _buildBookExpenseSnapshot(
    int bookId,
    String scope,
  ) async {
    final expenses =
        await _dbHelper.getLocalExpensesByBook(bookId, ownerScope: scope);
    if (expenses.isEmpty) {
      return (desc: '', amount: '', meta: '', recentEntriesJson: '[]');
    }

    // Sort newest first by date, falling back to id.
    final sorted = List<Map<String, dynamic>>.from(expenses);
    sorted.sort((a, b) {
      final da = DateTime.tryParse(a['date']?.toString() ?? '');
      final db = DateTime.tryParse(b['date']?.toString() ?? '');
      if (da != null && db != null) {
        final cmp = db.compareTo(da);
        if (cmp != 0) return cmp;
      }
      final ia = int.tryParse(a['id']?.toString() ?? '') ?? 0;
      final ib = int.tryParse(b['id']?.toString() ?? '') ?? 0;
      return ib.compareTo(ia);
    });

    final List<Map<String, dynamic>> recentList = [];
    for (final row in sorted.take(3)) {
      final rowDesc = (row['description']?.toString() ?? '').trim();
      final rowMinor = MoneyUtils.rowMinorUnits(row);
      final rowVal = MoneyUtils.fromMinorUnits(rowMinor);
      final rowCredit = row['credit'] == 1 ||
          row['credit'] == true ||
          row['credit']?.toString().toLowerCase() == 'true';
      final rowFormatted = CurrencyService.formatCompact(rowVal);
      recentList.add({
        'desc': rowDesc.isNotEmpty ? rowDesc : (rowCredit ? 'Income' : 'Expense'),
        'amount': rowCredit ? '+$rowFormatted' : '-$rowFormatted',
        'isCredit': rowCredit,
      });
    }

    final latest = sorted.first;
    final desc = (latest['description']?.toString() ?? '').trim();
    final minor = MoneyUtils.rowMinorUnits(latest);
    final value = MoneyUtils.fromMinorUnits(minor);
    final isCredit = latest['credit'] == 1 ||
        latest['credit'] == true ||
        latest['credit']?.toString().toLowerCase() == 'true';
    final formatted = CurrencyService.formatCompact(value);
    final amountText = isCredit ? '+$formatted' : '-$formatted';

    final categoryName =
        (latest['category_name']?.toString() ?? '').trim();
    final parsedDate = DateTime.tryParse(latest['date']?.toString() ?? '');
    String dateLabel = '';
    if (parsedDate != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final target = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);
      if (target == today) {
        dateLabel = 'Today';
      } else if (target == today.subtract(const Duration(days: 1))) {
        dateLabel = 'Yesterday';
      } else {
        dateLabel = DateFormat('d MMM').format(parsedDate);
      }
    }

    final metaParts = <String>[
      if (categoryName.isNotEmpty) categoryName,
      if (dateLabel.isNotEmpty) dateLabel,
    ];
    return (
      desc: desc.isNotEmpty ? desc : 'Expense',
      amount: amountText,
      meta: metaParts.join(' · '),
      recentEntriesJson: jsonEncode(recentList),
    );
  }

  Future<
      ({
        String totalBalance,
        String totalIncome,
        String totalSpent,
        String monthSpent,
        String monthSegmentsJson,
      })> _buildPortfolioSummary(
    List<Map<String, dynamic>> books,
    String scope,
  ) async {
    int totalBalanceMinor = 0;
    int totalIncomeMinor = 0;
    int totalSpentMinor = 0;
    int monthSpentMinor = 0;
    final Map<String, int> monthCategoryMinor = {};

    final now = DateTime.now();

    for (final book in books) {
      totalBalanceMinor += MoneyUtils.toMinorUnits(book['balance']);
      final int? bookId = int.tryParse(book['id']?.toString() ?? '');
      if (bookId == null) continue;
      final expenses =
          await _dbHelper.getLocalExpensesByBook(bookId, ownerScope: scope);
      for (final row in expenses) {
        final int minor = MoneyUtils.rowMinorUnits(row).abs();
        final bool isCredit = row['credit'] == 1 ||
            row['credit'] == true ||
            row['credit']?.toString().toLowerCase() == 'true';
        if (isCredit) {
          totalIncomeMinor += minor;
        } else {
          totalSpentMinor += minor;
          final parsedDate = DateTime.tryParse(row['date']?.toString() ?? '');
          if (parsedDate != null &&
              parsedDate.year == now.year &&
              parsedDate.month == now.month) {
            monthSpentMinor += minor;
            final cat =
                (row['category_name']?.toString() ?? '').trim().isNotEmpty
                    ? row['category_name'].toString().trim()
                    : 'Other';
            monthCategoryMinor[cat] = (monthCategoryMinor[cat] ?? 0) + minor;
          }
        }
      }
    }

    final sortedCats = monthCategoryMinor.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final List<double> segments = [];
    if (sortedCats.isNotEmpty) {
      for (final entry in sortedCats.take(3)) {
        segments.add(entry.value.toDouble());
      }
      if (sortedCats.length > 3) {
        int rest = 0;
        for (final entry in sortedCats.skip(3)) {
          rest += entry.value;
        }
        if (rest > 0) segments.add(rest.toDouble());
      }
    }

    return (
      totalBalance:
          CurrencyService.format(MoneyUtils.fromMinorUnits(totalBalanceMinor)),
      totalIncome: CurrencyService.formatCompact(
          MoneyUtils.fromMinorUnits(totalIncomeMinor)),
      totalSpent: CurrencyService.formatCompact(
          MoneyUtils.fromMinorUnits(totalSpentMinor)),
      monthSpent: CurrencyService.formatCompact(
          MoneyUtils.fromMinorUnits(monthSpentMinor)),
      monthSegmentsJson: jsonEncode(segments),
    );
  }

  /// Syncs the active book, currency, and latest expense snapshot into Android's
  /// shared widget preferences and requests an explicit widget refresh.
  ///
  /// Never throws on platform/widget update failure so expense persistence is
  /// never rolled back or retried.
  Future<bool> refreshWidgetState({
    String? ownerScope,
    SharedPreferences? prefs,
  }) async {
    if (_isRefreshing) {
      _pendingRefresh = true;
      return true;
    }

    _isRefreshing = true;
    bool ok = true;
    try {
      while (true) {
        _pendingRefresh = false;
        ok = await _performRefresh(ownerScope: ownerScope, prefs: prefs);
        if (!_pendingRefresh) break;
      }
    } catch (e) {
      debugPrint('HomeWidgetService.refreshWidgetState error: $e');
      ok = false;
    } finally {
      _isRefreshing = false;
    }
    return ok;
  }

  Future<bool> _performRefresh({
    String? ownerScope,
    SharedPreferences? prefs,
  }) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final scope = _currentScope(ownerScope);
    final isUninitialized =
        ownerScope == null && AuthSessionService.instance.isUninitialized;

    try {
      await _adapter.saveWidgetData<String>(
        keyCurrencySymbol,
        CurrencyService.symbol,
      );
      await _adapter.saveWidgetData<String>(keyOwnerScope, scope);

      if (isUninitialized) {
        await _adapter.saveWidgetData<bool>(keyHasBooks, false);
        await _adapter.saveWidgetData<String>(keyDefaultBookId, '');
        await _adapter.saveWidgetData<String>(keyDefaultBookName, '');
        await _adapter.saveWidgetData<String>(keyRecentDesc, '');
        await _adapter.saveWidgetData<String>(keyRecentAmount, '');
        await _adapter.saveWidgetData<String>(keyRecentMeta, '');
        await _adapter.saveWidgetData<String>(
            keyTotalBalance, CurrencyService.format(0));
        await _adapter.saveWidgetData<String>(
            keyTotalIncome, CurrencyService.formatCompact(0));
        await _adapter.saveWidgetData<String>(
            keyTotalSpent, CurrencyService.formatCompact(0));
        await _adapter.saveWidgetData<String>(
            keyMonthSpent, CurrencyService.formatCompact(0));
        await _adapter.saveWidgetData<String>(keyMonthSegments, '[]');
        await _adapter.saveWidgetData<String>(
            keyBookBalance, CurrencyService.formatCompact(0));
        await _adapter.saveWidgetData<String>(keyRecentEntriesJson, '[]');
      } else {
        final resolution = await resolveBookForQuickExpense(
          ownerScope: scope,
          prefs: sp,
        );
        final selected = resolution.selectedBook;
        await _adapter.saveWidgetData<bool>(keyHasBooks, resolution.hasBooks);

        final portfolio = await _buildPortfolioSummary(
          resolution.availableBooks,
          scope,
        );
        await _adapter.saveWidgetData<String>(
            keyTotalBalance, portfolio.totalBalance);
        await _adapter.saveWidgetData<String>(
            keyTotalIncome, portfolio.totalIncome);
        await _adapter.saveWidgetData<String>(
            keyTotalSpent, portfolio.totalSpent);
        await _adapter.saveWidgetData<String>(
            keyMonthSpent, portfolio.monthSpent);
        await _adapter.saveWidgetData<String>(
            keyMonthSegments, portfolio.monthSegmentsJson);

        if (selected != null) {
          final selectedId = int.parse(selected['id'].toString());
          final selectedName = selected['name']?.toString() ?? 'Personal';
          final bookBalance = CurrencyService.formatCompact(
            MoneyUtils.fromMinorUnits(MoneyUtils.toMinorUnits(selected['balance'])),
          );
          final recent = await _buildBookExpenseSnapshot(selectedId, scope);
          await _adapter.saveWidgetData<String>(
            keyDefaultBookId,
            selectedId.toString(),
          );
          await _adapter.saveWidgetData<String>(
            keyDefaultBookName,
            selectedName,
          );
          await _adapter.saveWidgetData<String>(keyBookBalance, bookBalance);
          await _adapter.saveWidgetData<String>(keyRecentDesc, recent.desc);
          await _adapter.saveWidgetData<String>(keyRecentAmount, recent.amount);
          await _adapter.saveWidgetData<String>(keyRecentMeta, recent.meta);
          await _adapter.saveWidgetData<String>(
              keyRecentEntriesJson, recent.recentEntriesJson);
        } else {
          await _adapter.saveWidgetData<String>(keyDefaultBookId, '');
          await _adapter.saveWidgetData<String>(
            keyDefaultBookName,
            resolution.configuredBookWasDeleted ? 'Select book' : '',
          );
          await _adapter.saveWidgetData<String>(
              keyBookBalance, CurrencyService.formatCompact(0));
          await _adapter.saveWidgetData<String>(keyRecentDesc, '');
          await _adapter.saveWidgetData<String>(keyRecentAmount, '');
          await _adapter.saveWidgetData<String>(keyRecentMeta, '');
          await _adapter.saveWidgetData<String>(keyRecentEntriesJson, '[]');
        }

        // Refresh per-instance overrides for any installed widgets
        final installedIds = await _adapter.getInstalledWidgetIds();
        for (final widgetId in installedIds) {
          final instRes = await resolveBookForQuickExpense(
            ownerScope: scope,
            widgetId: widgetId,
            prefs: sp,
          );
          final instBook = instRes.selectedBook;
          if (instBook != null) {
            final instId = int.parse(instBook['id'].toString());
            final instBalance = CurrencyService.formatCompact(
              MoneyUtils.fromMinorUnits(
                  MoneyUtils.toMinorUnits(instBook['balance'])),
            );
            final instRecent = await _buildBookExpenseSnapshot(instId, scope);
            await _adapter.saveWidgetData<String>(
              instanceBookIdKey(widgetId),
              instId.toString(),
            );
            await _adapter.saveWidgetData<String>(
              instanceBookNameKey(widgetId),
              instBook['name']?.toString() ?? '',
            );
            await _adapter.saveWidgetData<String>(
              instanceBookBalanceKey(widgetId),
              instBalance,
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentDescKey(widgetId),
              instRecent.desc,
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentAmountKey(widgetId),
              instRecent.amount,
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentMetaKey(widgetId),
              instRecent.meta,
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentEntriesJsonKey(widgetId),
              instRecent.recentEntriesJson,
            );
          } else {
            await _adapter.saveWidgetData<String>(
              instanceBookIdKey(widgetId),
              '',
            );
            await _adapter.saveWidgetData<String>(
              instanceBookNameKey(widgetId),
              instRes.configuredBookWasDeleted ? 'Select book' : '',
            );
            await _adapter.saveWidgetData<String>(
              instanceBookBalanceKey(widgetId),
              CurrencyService.formatCompact(0),
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentDescKey(widgetId),
              '',
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentAmountKey(widgetId),
              '',
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentMetaKey(widgetId),
              '',
            );
            await _adapter.saveWidgetData<String>(
              instanceRecentEntriesJsonKey(widgetId),
              '[]',
            );
          }
        }
      }

      await _adapter.updateWidget(
        qualifiedAndroidName: smallWidgetQualifiedName,
      );
      await _adapter.updateWidget(
        qualifiedAndroidName: mediumWidgetQualifiedName,
      );
      await _adapter.updateWidget(
        qualifiedAndroidName: spentThisMonthWidgetQualifiedName,
      );
      await _adapter.updateWidget(
        qualifiedAndroidName: quickActionsWidgetQualifiedName,
      );
      await _adapter.updateWidget(
        qualifiedAndroidName: recentEntriesWidgetQualifiedName,
      );
      return true;
    } catch (e) {
      debugPrint('HomeWidgetService._performRefresh error: $e');
      return false;
    }
  }

  Future<bool> requestPinWidget(String qualifiedAndroidName) {
    return _adapter.requestPinWidget(
      qualifiedAndroidName: qualifiedAndroidName,
    );
  }
}

import 'dart:async';

import 'package:expense_tracker/core/theme/app_theme.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/quick_expense_page.dart';
import 'package:expense_tracker/pages/splash_screen.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/auth_storage_service.dart';
import 'package:expense_tracker/services/currency_service.dart';
import 'package:expense_tracker/services/deep_link_service.dart';
import 'package:expense_tracker/services/home_widget_service.dart';
import 'package:expense_tracker/services/notification_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.system);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await AppNotificationService.instance.init(); 

  SharedPreferences prefs = await SharedPreferences.getInstance();

  // Initialize secure credential storage and safely migrate legacy plaintext password if present
  await AuthStorageService.instance.init(prefs: prefs);

  // Initialize unified session state (authenticated vs uninitialized/guest)
  await AuthSessionService.instance.init(prefs: prefs);

  final bool isLoggedIn = AuthSessionService.instance.isAuthenticated;
  final bool isGuest = AuthSessionService.instance.isGuest;
  final String email = isLoggedIn ? AuthSessionService.instance.email : '';
  final int? userId = isLoggedIn ? AuthSessionService.instance.userId : null;

  String savedTheme = prefs.getString("user_theme") ?? "System Default";
  if (savedTheme == "Light") {
    themeNotifier.value = ThemeMode.light;
  } else if (savedTheme == "Dark") {
    themeNotifier.value = ThemeMode.dark;
  } else {
    themeNotifier.value = ThemeMode.system;
  }

  String savedCurrency = prefs.getString("user_currency") ?? "INR (₹)";
  CurrencyService.currencyNotifier.value = savedCurrency;

  HomeWidgetService.instance.startDataSyncListeners();
  unawaited(HomeWidgetService.instance.refreshWidgetState(prefs: prefs));

  final String initialRouteName =
      WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  final bool launchAsQuickExpensePopup =
      initialRouteName.startsWith('/quick-expense');
  final int? initialQuickExpenseWidgetId = launchAsQuickExpensePopup
      ? HomeWidgetService.extractWidgetId(Uri.tryParse(initialRouteName))
      : null;

  runApp(MyApp(
    isLoggedIn: isLoggedIn,
    isGuest: isGuest,
    email: email,
    userId: userId,
    launchAsQuickExpensePopup: launchAsQuickExpensePopup,
    initialQuickExpenseWidgetId: initialQuickExpenseWidgetId,
  ));
}

/// Lightweight Dart entrypoint used by Android's cached `QuickExpenseActivity`
/// engine so home screen widget popups skip notification/deep-link/full-app setup.
@pragma('vm:entry-point')
Future<void> quickExpenseMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final bool isLoggedIn = prefs.getBool('isLoggedIn') ?? false;
  if (isLoggedIn) {
    await AuthStorageService.instance.init(prefs: prefs);
  }
  await AuthSessionService.instance.init(prefs: prefs);

  final String savedTheme = prefs.getString("user_theme") ?? "System Default";
  if (savedTheme == "Light") {
    themeNotifier.value = ThemeMode.light;
  } else if (savedTheme == "Dark") {
    themeNotifier.value = ThemeMode.dark;
  } else {
    themeNotifier.value = ThemeMode.system;
  }
  CurrencyService.currencyNotifier.value =
      prefs.getString("user_currency") ?? "INR (₹)";

  final String initialRouteName =
      WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  final Uri? initialRouteUri = Uri.tryParse(initialRouteName);
  final int? initialWidgetId = HomeWidgetService.extractWidgetId(initialRouteUri);
  final bool initialIsCredit =
      HomeWidgetService.extractIsCredit(initialRouteUri) ?? false;

  runApp(_QuickExpensePopupApp(
    initialWidgetId: initialWidgetId,
    initialIsCredit: initialIsCredit,
  ));
}

class _QuickExpensePopupApp extends StatefulWidget {
  final int? initialWidgetId;
  final bool initialIsCredit;

  const _QuickExpensePopupApp({
    this.initialWidgetId,
    this.initialIsCredit = false,
  });

  @override
  State<_QuickExpensePopupApp> createState() => _QuickExpensePopupAppState();
}

class _QuickExpensePopupAppState extends State<_QuickExpensePopupApp> {
  int? _widgetId;
  bool _isCredit = false;
  int _popupEpoch = 0;

  @override
  void initState() {
    super.initState();
    _widgetId = widget.initialWidgetId;
    _isCredit = widget.initialIsCredit;
    unawaited(
      HomeWidgetService.instance.listenToWidgetClicks((uri) {
        if (!mounted) return;
        setState(() {
          _widgetId = HomeWidgetService.extractWidgetId(uri);
          _isCredit = HomeWidgetService.extractIsCredit(uri) ?? false;
          _popupEpoch++;
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, currentMode, _) {
        return MaterialApp(
          title: 'Quick Expense',
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: currentMode,
          debugShowCheckedModeBanner: false,
          home: QuickExpensePage(
            key: ValueKey(_popupEpoch),
            widgetId: _widgetId,
            isDialogMode: true,
            initialIsCredit: _isCredit,
            onOpenBooksRequested: () =>
                HomeWidgetService.instance.openMainApp(),
          ),
        );
      },
    );
  }
}

class MyApp extends StatefulWidget {
  final bool isLoggedIn;
  final bool isGuest;
  final String email;
  final String password;
  final int? userId;
  final bool launchAsQuickExpensePopup;
  final int? initialQuickExpenseWidgetId;
  const MyApp({
    super.key,
    required this.isLoggedIn,
    this.isGuest = false,
    required this.email,
    this.password = '',
    this.userId,
    this.launchAsQuickExpensePopup = false,
    this.initialQuickExpenseWidgetId,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool _isQuickExpenseOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DeepLinkService.instance.init(_navigatorKey);
      unawaited(
        HomeWidgetService.instance.listenToWidgetClicks(_openQuickExpenseFromUri),
      );
    });
  }

  void _openQuickExpenseFromUri(Uri uri) {
    if (_isQuickExpenseOpen) return;
    final nav = _navigatorKey.currentState;
    if (nav == null) return;

    _isQuickExpenseOpen = true;
    final widgetId = HomeWidgetService.extractWidgetId(uri);
    final isCredit = HomeWidgetService.extractIsCredit(uri) ?? false;
    nav
        .push(
      MaterialPageRoute<bool>(
        builder: (_) => QuickExpensePage(
          widgetId: widgetId,
          initialIsCredit: isCredit,
        ),
      ),
    )
        .whenComplete(() {
      _isQuickExpenseOpen = false;
    });
  }

  @override
  void dispose() {
    DeepLinkService.instance.dispose();
    unawaited(HomeWidgetService.instance.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, currentMode, _) {
        return MaterialApp(
          navigatorKey: _navigatorKey,
          scaffoldMessengerKey: AppNotificationService.instance.messengerKey,
          title: 'Apna Hisab',
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: currentMode,
          debugShowCheckedModeBanner: false,
          builder: (context, child) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: isDark
                  ? AppTheme.darkSystemUiOverlayStyle
                  : AppTheme.lightSystemUiOverlayStyle,
              child: child ?? const SizedBox.shrink(),
            );
          },
          onGenerateRoute: widget.launchAsQuickExpensePopup
              ? (settings) => MaterialPageRoute<void>(
                    settings: settings,
                    builder: (_) => QuickExpensePage(
                      widgetId: widget.initialQuickExpenseWidgetId,
                      isDialogMode: true,
                      onOpenBooksRequested: () =>
                          HomeWidgetService.instance.openMainApp(),
                    ),
                  )
              : null,
          home: widget.launchAsQuickExpensePopup
              ? null
              : SplashScreen(
                  isLoggedIn: widget.isLoggedIn,
                  isGuest: widget.isGuest,
                  email: widget.email,
                  password: widget.password,
                  userId: widget.userId,
                ),
        );
      },
    );
  }
}

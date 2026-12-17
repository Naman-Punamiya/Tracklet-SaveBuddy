import 'dart:async';

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/core/theme/app_radius.dart';
import 'package:expense_tracker/pages/Auth/welcome_page.dart';
import 'package:expense_tracker/pages/HomePage/Expenses/quick_expense_page.dart';
import 'package:expense_tracker/pages/home_page.dart';
import 'package:expense_tracker/services/auth_session_service.dart';
import 'package:expense_tracker/services/home_widget_service.dart';
import 'package:flutter/material.dart';

class SplashScreen extends StatefulWidget {
  final bool isLoggedIn;
  final bool isGuest;
  final String email;
  final String password;
  final int? userId;

  const SplashScreen({
    super.key,
    required this.isLoggedIn,
    this.isGuest = false,
    required this.email,
    this.password = '',
    this.userId,
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animationController;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeOut),
    );

    _scaleAnimation = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeOutBack),
    );

    _animationController.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && MediaQuery.disableAnimationsOf(context)) {
        _animationController.value = 1.0;
      }
    });
    _checkQuickExpenseLaunch();

    _timer = Timer(const Duration(seconds: 2), () {
      _navigateNormally();
    });
  }

  Future<void> _checkQuickExpenseLaunch() async {
    final launchUri = await HomeWidgetService.instance.getInitialLaunchUri();
    if (!mounted || launchUri == null) return;

    _timer?.cancel();
    final session = AuthSessionService.instance;
    final bool enterAuthenticated = session.isAuthenticated ||
        (widget.isLoggedIn &&
            (widget.userId ?? 0) > 0 &&
            widget.email.trim().isNotEmpty);
    if (!enterAuthenticated && !widget.isGuest && session.isUninitialized) {
      await session.startGuestSession();
    }
    if (!mounted) return;

    final Widget baseDestination = enterAuthenticated
        ? HomePage(
            userId: session.isAuthenticated ? session.userId : widget.userId,
            email: session.isAuthenticated ? session.email : widget.email,
            password: widget.password,
          )
        : const HomePage.guest();

    final widgetId = HomeWidgetService.extractWidgetId(launchUri);
    final nav = Navigator.of(context);
    nav.pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, _, _) => baseDestination,
        transitionDuration: Duration.zero,
      ),
    );
    nav.push(
      MaterialPageRoute<bool>(
        builder: (_) => QuickExpensePage(widgetId: widgetId),
      ),
    );
  }

  void _navigateNormally() {
    if (!mounted) return;
    final session = AuthSessionService.instance;
    final bool enterAuthenticated = session.isAuthenticated ||
        (widget.isLoggedIn &&
            (widget.userId ?? 0) > 0 &&
            widget.email.trim().isNotEmpty);
    final bool enterGuest =
        !enterAuthenticated && (widget.isGuest || session.isGuest);

    final Widget destination = enterAuthenticated
        ? HomePage(
            userId: session.isAuthenticated ? session.userId : widget.userId,
            email: session.isAuthenticated ? session.email : widget.email,
            password: widget.password,
          )
        : (enterGuest ? const HomePage.guest() : const WelcomePage());

    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => destination,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _animationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.primary,
      body: FadeTransition(
        opacity: _fadeAnimation,
        child: ScaleTransition(
          scale: _scaleAnimation,
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // Center Icon Card matching media_1787487193030.png
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.primary.withValues(alpha: 0.15)
                            : Colors.white.withValues(alpha: 0.2),
                        borderRadius: AppRadius.xLarge,
                        border: isDark
                            ? Border.all(
                                color: AppColors.primary.withValues(alpha: 0.3),
                                width: 1.5,
                              )
                            : null,
                      ),
                      child: Icon(
                        Icons.account_balance_wallet_rounded,
                        color: isDark ? AppColors.primaryAccent : Colors.white,
                        size: 42,
                      ),
                    ),
                    const SizedBox(height: 24),

                    // App Title
                    const Text(
                      "Apna Hisab",
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 6),

                    // Subtitle
                    Text(
                      "Precision financial agility",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: isDark
                            ? AppColors.textMuted
                            : Colors.white.withValues(alpha: 0.8),
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),

              // Bottom Loading Spinner matching media_1787487193030.png
              Positioned(
                bottom: 60,
                left: 0,
                right: 0,
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isDark
                            ? AppColors.primaryAccent
                            : Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

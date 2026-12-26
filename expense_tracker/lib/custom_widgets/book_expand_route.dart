import 'dart:math' as math;

import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Stable, unique Hero tag for a book card and its destination workspace.
String bookHeroTag(String bookId) => 'book-card-$bookId';

/// Smooth center-arc [RectTween] for expanding a book card into full screen.
RectTween createBookRectTween(Rect? begin, Rect? end) {
  return MaterialRectCenterArcTween(begin: begin, end: end);
}

/// Custom [PageRouteBuilder] that expands a selected book into its workspace
/// over 560ms with a gradual fade and subtle upward slide for destination content.
class BookExpandPageRoute<T> extends PageRouteBuilder<T> {
  BookExpandPageRoute({
    required WidgetBuilder builder,
    super.settings,
  }) : super(
          transitionDuration: const Duration(milliseconds: 560),
          reverseTransitionDuration: const Duration(milliseconds: 460),
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (MediaQuery.disableAnimationsOf(context)) {
              return child;
            }

            final contentFade = CurvedAnimation(
              parent: animation,
              curve: const Interval(0.28, 1.0, curve: Curves.easeOut),
              reverseCurve: const Interval(0.0, 0.55, curve: Curves.easeIn),
            );
            final contentSlide = Tween<Offset>(
              begin: const Offset(0, 0.025),
              end: Offset.zero,
            ).animate(
              CurvedAnimation(
                parent: animation,
                curve: const Interval(0.28, 1.0, curve: Curves.easeOutCubic),
                reverseCurve: const Interval(0.0, 0.55, curve: Curves.easeIn),
              ),
            );

            return FadeTransition(
              opacity: contentFade,
              child: SlideTransition(
                position: contentSlide,
                child: child,
              ),
            );
          },
        );
}

/// Shared [HeroFlightShuttleBuilder] that morphs the book card's rounded
/// surface, accent bar, and title smoothly into the destination background.
Widget buildBookFlightShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext, {
  required String bookName,
  Color? indicatorColor,
}) {
  final isDark = Theme.of(flightContext).brightness == Brightness.dark;
  final cardSurface = isDark ? AppColors.darkCard : Colors.white;
  final destBackground =
      isDark ? AppColors.darkBackground : AppColors.lightBackground;
  final accent = indicatorColor ??
      (isDark ? AppColors.primaryAccent : AppColors.primary);

  return AnimatedBuilder(
    animation: animation,
    builder: (context, _) {
      final t = Curves.easeInOutCubic.transform(animation.value);
      final radius = BorderRadius.circular(18.0 * (1.0 - t));
      final bg = Color.lerp(cardSurface, destBackground, t)!;
      final lift = math.sin(t * math.pi);
      final scale = 1.0 + (0.015 * lift);
      final titleOpacity = (1.0 - (t * 1.45)).clamp(0.0, 1.0);

      return Transform.scale(
        scale: scale,
        child: Material(
          color: bg,
          elevation: 8.0 * lift,
          shadowColor: Colors.black.withValues(alpha: 0.18 * lift),
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 20.0,
                vertical: 14.0 + (10.0 * t),
              ),
              child: Align(
                alignment: Alignment.topLeft,
                child: Opacity(
                  opacity: titleOpacity,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 3.5,
                        height: 32,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Flexible(
                        child: Text(
                          bookName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.newsreader(
                            fontSize: 20 + (10 * t),
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white : AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

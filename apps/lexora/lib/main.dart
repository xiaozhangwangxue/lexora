import 'dart:async';
import 'dart:ui';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/app_localizations.dart';
import 'screens/shell_screen.dart';
import 'services/developer_log_service.dart';
import 'services/notification_service.dart';
import 'services/update_service.dart';

void main() {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      final logs = DeveloperLogService.instance;
      await logs.initialize();
      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        logs.log(
          'flutter.error',
          error: details.exception,
          stackTrace: details.stack,
          data: {
            'library': details.library,
            'context': details.context?.toString(),
          },
        );
        unawaited(logs.flush());
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        logs.log('platform.error', error: error, stackTrace: stack);
        unawaited(logs.flush());
        return true;
      };
      await UpdateService.cleanupCachedInstallers();
      await NotificationService.instance.initialize();
      logs.log('app.ready');
      runApp(const LexoraApp());
    },
    (error, stack) {
      DeveloperLogService.instance.log(
        'zone.error',
        error: error,
        stackTrace: stack,
      );
      unawaited(DeveloperLogService.instance.flush());
    },
  );
}

class LexoraApp extends StatelessWidget {
  const LexoraApp({super.key, this.locale});

  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    final isMacOS = defaultTargetPlatform == TargetPlatform.macOS;
    final isIOS = defaultTargetPlatform == TargetPlatform.iOS;
    final isApple = isMacOS || isIOS;
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    // Unified Lexora deep-blue brand gene across all platforms.
    final seed = isWindows
        ? const Color(0xFF005FB8)
        : const Color(0xFF2444C8);
    return MaterialApp(
      title: 'Lexora',
      debugShowCheckedModeBanner: false,
      locale: locale,
      // Windows can report a system-wide dark preference even when the
      // desktop window is using the light Lexora surface. Keep the Windows
      // shell legible and consistent with its native light desktop chrome.
      themeMode: isWindows ? ThemeMode.light : ThemeMode.system,
      theme: _theme(
        seed,
        Brightness.light,
        transparent: isMacOS,
        appleTypography: isApple,
        windows: isWindows,
      ),
      darkTheme: _theme(
        seed,
        Brightness.dark,
        transparent: isMacOS,
        appleTypography: isApple,
        windows: isWindows,
      ),
      supportedLocales: const [Locale('en'), Locale('zh')],
      localizationsDelegates: const [
        AppLocalizationsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        fluent.FluentLocalizations.delegate,
      ],
      navigatorObservers: [_DeveloperNavigationObserver()],
      builder: (context, child) =>
          _InteractionLogger(child: child ?? const SizedBox.shrink()),
      home: const ShellScreen(),
    );
  }

  ThemeData _theme(
    Color seed,
    Brightness brightness, {
    required bool transparent,
    required bool windows,
    required bool appleTypography,
  }) {
    final isDark = brightness == Brightness.dark;
    final baseScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );
    final scheme = isDark
        ? baseScheme.copyWith(
            primary: const Color(0xFF7B9AFF),
            onPrimary: const Color(0xFF0A1438),
            primaryContainer: const Color(0xFF1A2D6E),
            onPrimaryContainer: const Color(0xFFDCE5FF),
            secondary: const Color(0xFF5CE0BD),
            surface: const Color(0xFF131A2A),
            surfaceContainerLow: const Color(0xFF111827),
            surfaceContainer: const Color(0xFF182135),
            surfaceContainerHigh: const Color(0xFF1F2A42),
            outlineVariant: const Color(0xFF28344E),
          )
        : baseScheme.copyWith(
            primary: const Color(0xFF2444C8),
            onPrimary: Colors.white,
            primaryContainer: const Color(0xFFE7EEFF),
            onPrimaryContainer: const Color(0xFF152873),
            secondary: const Color(0xFF13A88E),
            surface: const Color(0xFFFFFFFF),
            surfaceContainerLow: const Color(0xFFF4F7FD),
            surfaceContainer: const Color(0xFFEDF2FC),
            surfaceContainerHigh: const Color(0xFFE5ECF9),
            outlineVariant: const Color(0xFFDDE4F2),
          );
    final radius = transparent
        ? 14.0
        : windows
        ? 8.0
        : 18.0;
    final windowsTextTheme =
        (brightness == Brightness.light
                ? Typography.material2021(
                    platform: TargetPlatform.windows,
                  ).black
                : Typography.material2021(
                    platform: TargetPlatform.windows,
                  ).white)
            .apply(
              fontFamily: 'Segoe UI Variable',
              fontFamilyFallback: const [
                'Microsoft YaHei UI',
                'Microsoft YaHei',
                'Segoe UI',
                'Arial',
              ],
            );
    final cardBg = transparent
        ? (isDark
              ? const Color(0xFF161F34).withValues(alpha: .60)
              : Colors.white.withValues(alpha: .68))
        : windows
        ? const Color(0xFFFBFBFB)
        : scheme.surface;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: appleTypography
          ? 'SF Pro Text'
          : windows
          ? 'Segoe UI Variable'
          : 'Manrope',
      textTheme: windows ? windowsTextTheme : null,
      primaryTextTheme: windows ? windowsTextTheme : null,
      visualDensity: transparent
          ? VisualDensity.compact
          : windows
          ? VisualDensity.compact
          : VisualDensity.standard,
      scaffoldBackgroundColor: transparent
          ? Colors.transparent
          : windows
          ? const Color(0xFFF3F3F3)
          : isDark
          ? const Color(0xFF0B0F1A)
          : const Color(0xFFF5F7FC),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: isDark ? .45 : .72),
        thickness: 0.8,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: transparent
            ? (isDark
                  ? const Color(0xFF161F34).withValues(alpha: .70)
                  : Colors.white.withValues(alpha: .78))
            : windows
            ? const Color(0xFFFFFFFF)
            : scheme.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: isDark ? .55 : .85),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: isDark ? .55 : .85),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            transparent
                ? 16
                : windows
                ? 8
                : 18,
          ),
          side: BorderSide(
            color: transparent
                ? (isDark
                      ? Colors.white.withValues(alpha: .14)
                      : Colors.white.withValues(alpha: .82))
                : scheme.outlineVariant.withValues(alpha: isDark ? .5 : .78),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: isDark ? .5 : .75),
        ),
        backgroundColor: scheme.surfaceContainerLow,
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              transparent
                  ? 12
                  : windows
                  ? 6
                  : 14,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: isDark ? .65 : .9),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              transparent
                  ? 12
                  : windows
                  ? 6
                  : 14,
            ),
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: scheme.outlineVariant.withValues(alpha: isDark ? .55 : .8),
            ),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        backgroundColor: scheme.surface,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
        indicatorColor: scheme.primary.withValues(alpha: isDark ? .24 : .13),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      pageTransitionsTheme: windows
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(
                  backgroundColor: Color(0xFFF3F3F3),
                ),
              },
            )
          : null,
    );
  }
}

class _InteractionLogger extends StatelessWidget {
  const _InteractionLogger({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (event) {
      final logs = DeveloperLogService.instance;
      if (!logs.enabled) return;
      logs.log(
        'input.pointer_down',
        data: {
          'pointer': event.pointer,
          'kind': event.kind.name,
          'x': event.position.dx,
          'y': event.position.dy,
          'buttons': event.buttons,
        },
      );
    },
    onPointerUp: (event) {
      final logs = DeveloperLogService.instance;
      if (!logs.enabled) return;
      logs.log(
        'input.pointer_up',
        data: {
          'pointer': event.pointer,
          'kind': event.kind.name,
          'x': event.position.dx,
          'y': event.position.dy,
          'buttons': event.buttons,
        },
      );
    },
    onPointerCancel: (event) {
      final logs = DeveloperLogService.instance;
      if (!logs.enabled) return;
      logs.log(
        'input.pointer_cancel',
        data: {'pointer': event.pointer, 'kind': event.kind.name},
      );
    },
    onPointerSignal: (event) {
      final logs = DeveloperLogService.instance;
      if (!logs.enabled) return;
      logs.logCoalesced(
        'input.pointer_signal',
        data: {
          'pointer': event.pointer,
          'kind': event.kind.name,
          'x': event.position.dx,
          'y': event.position.dy,
          'signal': event.runtimeType.toString(),
          if (event is PointerScrollEvent) ...{
            'deltaX': event.scrollDelta.dx,
            'deltaY': event.scrollDelta.dy,
          },
        },
      );
    },
    child: child,
  );
}

class _DeveloperNavigationObserver extends NavigatorObserver {
  String? _name(Route<dynamic>? route) =>
      route?.settings.name ?? route?.runtimeType.toString();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    DeveloperLogService.instance.log(
      'route.pushed',
      data: {'route': _name(route), 'previous': _name(previousRoute)},
    );
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    DeveloperLogService.instance.log(
      'route.popped',
      data: {'route': _name(route), 'revealed': _name(previousRoute)},
    );
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    DeveloperLogService.instance.log(
      'route.removed',
      data: {'route': _name(route), 'previous': _name(previousRoute)},
    );
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    DeveloperLogService.instance.log(
      'route.replaced',
      data: {'old': _name(oldRoute), 'new': _name(newRoute)},
    );
  }
}

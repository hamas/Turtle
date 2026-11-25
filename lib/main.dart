import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:io';
import 'package:turtle/core/theme/app_theme.dart';
import 'package:turtle/features/home/presentation/pages/main_scaffold.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:turtle/features/settings/presentation/providers/settings_providers.dart';

import 'package:permission_handler/permission_handler.dart';

import 'package:shared_preferences/shared_preferences.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize SharedPreferences
  final prefs = await SharedPreferences.getInstance();

  // Request storage permissions on startup
  await _requestPermissions();

  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const TurtleApp(),
    ),
  );
}

Future<void> _requestPermissions() async {
  if (Platform.isAndroid) {
    // For Android 13+ (API 33+), we need specific media permissions
    // but background_downloader handles much of this.
    // We request basic storage/media permissions to be safe and clear with the user.
    await [
      Permission.storage,
      Permission.videos,
      Permission.audio,
      Permission
          .manageExternalStorage, // Only if needed, but storage + media is usually enough
    ].request();
  }
}

ColorScheme? _toFlutterColorScheme(dynamic dynamicScheme) {
  if (dynamicScheme == null) return null;
  if (dynamicScheme is ColorScheme) return dynamicScheme;
  try {
    return ColorScheme(
      brightness: dynamicScheme.brightness as Brightness,
      primary: dynamicScheme.primary as Color,
      onPrimary: dynamicScheme.onPrimary as Color,
      primaryContainer: dynamicScheme.primaryContainer as Color?,
      onPrimaryContainer: dynamicScheme.onPrimaryContainer as Color?,
      secondary: dynamicScheme.secondary as Color,
      onSecondary: dynamicScheme.onSecondary as Color,
      secondaryContainer: dynamicScheme.secondaryContainer as Color?,
      onSecondaryContainer: dynamicScheme.onSecondaryContainer as Color?,
      tertiary: dynamicScheme.tertiary as Color?,
      onTertiary: dynamicScheme.onTertiary as Color?,
      tertiaryContainer: dynamicScheme.tertiaryContainer as Color?,
      onTertiaryContainer: dynamicScheme.onTertiaryContainer as Color?,
      error: dynamicScheme.error as Color,
      onError: dynamicScheme.onError as Color,
      errorContainer: dynamicScheme.errorContainer as Color?,
      onErrorContainer: dynamicScheme.onErrorContainer as Color?,
      surface: dynamicScheme.surface as Color,
      onSurface: dynamicScheme.onSurface as Color,
      surfaceContainerHighest: dynamicScheme.surfaceContainerHighest as Color?,
      onSurfaceVariant: dynamicScheme.onSurfaceVariant as Color?,
      outline: dynamicScheme.outline as Color?,
      outlineVariant: dynamicScheme.outlineVariant as Color?,
      shadow: dynamicScheme.shadow as Color?,
      scrim: dynamicScheme.scrim as Color?,
      inverseSurface: dynamicScheme.inverseSurface as Color?,
      onInverseSurface: dynamicScheme.onInverseSurface as Color?,
      inversePrimary: dynamicScheme.inversePrimary as Color?,
      surfaceTint: dynamicScheme.surfaceTint as Color?,
    );
  } catch (_) {
    return null;
  }
}

class TurtleApp extends ConsumerWidget {
  const TurtleApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        final lightColorScheme = _toFlutterColorScheme(lightDynamic);
        final darkColorScheme = _toFlutterColorScheme(darkDynamic);

        // Create themes using dynamic colors if available, otherwise fallback to default seed
        final lightTheme = lightColorScheme != null
            ? AppTheme.createTheme(lightColorScheme)
            : AppTheme.lightTheme;

        final darkTheme = darkColorScheme != null
            ? AppTheme.createTheme(darkColorScheme)
            : AppTheme.darkTheme;

        return MaterialApp(
          title: 'Turtle',
          debugShowCheckedModeBanner: false,
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: themeMode,
          home: const MainScaffold(),
        );
      },
    );
  }
}

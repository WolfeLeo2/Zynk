import 'package:flutter/material.dart' as flutter;
import 'package:material_ui/material_ui.dart';

/// Hands the app's colours to packages that still read Flutter's own theme,
/// such as the card lists and the button groups. Without this they fall back
/// to light purple, also in dark mode.
class PackageTheme extends StatelessWidget {
  final Widget child;

  const PackageTheme({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final app = Theme.of(context);
    final c = app.colorScheme;
    return flutter.Theme(
      data: flutter.ThemeData(
        fontFamily: app.textTheme.bodyMedium?.fontFamily,
        iconTheme: app.iconTheme,
        colorScheme: flutter.ColorScheme(
          brightness: c.brightness,
          primary: c.primary,
          onPrimary: c.onPrimary,
          primaryContainer: c.primaryContainer,
          onPrimaryContainer: c.onPrimaryContainer,
          secondary: c.secondary,
          onSecondary: c.onSecondary,
          secondaryContainer: c.secondaryContainer,
          onSecondaryContainer: c.onSecondaryContainer,
          tertiary: c.tertiary,
          onTertiary: c.onTertiary,
          tertiaryContainer: c.tertiaryContainer,
          onTertiaryContainer: c.onTertiaryContainer,
          error: c.error,
          onError: c.onError,
          errorContainer: c.errorContainer,
          onErrorContainer: c.onErrorContainer,
          surface: c.surface,
          onSurface: c.onSurface,
          surfaceDim: c.surfaceDim,
          surfaceBright: c.surfaceBright,
          surfaceContainerLowest: c.surfaceContainerLowest,
          surfaceContainerLow: c.surfaceContainerLow,
          surfaceContainer: c.surfaceContainer,
          surfaceContainerHigh: c.surfaceContainerHigh,
          surfaceContainerHighest: c.surfaceContainerHighest,
          onSurfaceVariant: c.onSurfaceVariant,
          outline: c.outline,
          outlineVariant: c.outlineVariant,
          shadow: c.shadow,
          scrim: c.scrim,
          inverseSurface: c.inverseSurface,
          onInverseSurface: c.onInverseSurface,
          inversePrimary: c.inversePrimary,
          surfaceTint: c.surfaceTint,
        ),
      ),
      child: child,
    );
  }
}

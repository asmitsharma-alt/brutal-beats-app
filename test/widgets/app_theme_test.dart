import 'package:brutal_beats/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppTheme contrast', () {
    for (final palette in AppTheme.palettes) {
      testWidgets('dark mode keeps default text readable for ${palette.name}', (
        tester,
      ) async {
        final theme = AppTheme.build(isDark: true, palette: palette);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              body: Text('Default foreground', key: ValueKey('text')),
            ),
          ),
        );

        final foreground = DefaultTextStyle.of(
          tester.element(find.byKey(const ValueKey('text'))),
        ).style.color!;
        expect(theme.scaffoldBackgroundColor, AppTheme.darkBackground);
        expect(
          _contrastRatio(foreground, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(4.5),
        );
      });

      testWidgets(
        'light mode preserves ${palette.name} canvas with readable text',
        (tester) async {
          final theme = AppTheme.build(isDark: false, palette: palette);

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: Text('Default foreground', key: ValueKey('text')),
              ),
            ),
          );

          final foreground = DefaultTextStyle.of(
            tester.element(find.byKey(const ValueKey('text'))),
          ).style.color!;
          expect(theme.scaffoldBackgroundColor, palette.background);
          expect(
            _contrastRatio(foreground, theme.scaffoldBackgroundColor),
            greaterThanOrEqualTo(4.5),
          );
        },
      );
    }
  });
}

double _contrastRatio(Color first, Color second) {
  final lighter = first.computeLuminance() >= second.computeLuminance()
      ? first
      : second;
  final darker = identical(lighter, first) ? second : first;
  return (lighter.computeLuminance() + 0.05) /
      (darker.computeLuminance() + 0.05);
}

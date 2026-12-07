import 'package:flutter_test/flutter_test.dart';
import 'package:keep/appearance.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('AM/PM colors support both theme blending and picker selection', () {
    final initial = keepTheme(KeepPalette.keep);
    for (final palette in KeepPalette.values) {
      final theme = keepTheme(palette);
      final label = theme.timePickerTheme.dayPeriodTextColor!;
      expect(
        ThemeData.lerp(initial, theme, .5).timePickerTheme.dayPeriodTextColor,
        Color.lerp(muted, muted, .5),
      );
      expect(WidgetStateProperty.resolveAs<Color>(label, {}), muted);
      expect(
        WidgetStateProperty.resolveAs<Color>(label, {WidgetState.selected}),
        palette.accent,
      );
    }
  });
}

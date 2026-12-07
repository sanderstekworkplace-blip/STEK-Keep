import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Help draws the same keys used by the room, editors and navigation.
enum KeepShortcut {
  tools('Find a tool or Figure', LogicalKeyboardKey.keyK, control: true),
  figures('Open Figures', LogicalKeyboardKey.keyO, control: true),
  create('Create a Figure', LogicalKeyboardKey.keyN, control: true),
  compose('Focus your draft', LogicalKeyboardKey.keyL, control: true),
  stop('Stop a reply in progress', LogicalKeyboardKey.escape),
  settings('Open Settings', LogicalKeyboardKey.comma, control: true),
  guide('Show keyboard shortcuts', LogicalKeyboardKey.slash, control: true),
  help('Open Help', LogicalKeyboardKey.f1),
  asterisk('Insert an asterisk', LogicalKeyboardKey.keyX, shift: true),
  director('Toggle Director mode', LogicalKeyboardKey.tab, shift: true),
  send('Send your message', LogicalKeyboardKey.enter, control: true),
  enter('Send on Windows', LogicalKeyboardKey.enter),
  line('Start a new line', LogicalKeyboardKey.enter, shift: true),
  save('Save your edits', LogicalKeyboardKey.keyS, control: true),
  back('Go back one screen', LogicalKeyboardKey.arrowLeft, alt: true);

  const KeepShortcut(
    this.label,
    this.key, {
    this.control = false,
    this.shift = false,
    this.alt = false,
  });

  final String label;
  final LogicalKeyboardKey key;
  final bool control, shift, alt;
  SingleActivator get binding => SingleActivator(
    key,
    control: control,
    shift: shift,
    alt: alt,
    includeRepeats: this == asterisk || this == director,
  );

  List<String> get keys => [
    if (control) 'Ctrl',
    if (shift) 'Shift',
    if (alt) 'Alt',
    key == LogicalKeyboardKey.arrowLeft ? '←' : key.keyLabel,
  ];
}

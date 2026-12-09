import 'dart:io' show Platform;
import 'package:flutter/gestures.dart'
    show
        GestureBinding,
        PointerDeviceKind,
        PointerDownEvent,
        PointerEvent,
        kBackMouseButton;
import 'package:material_ui/material_ui.dart';
import 'prompt_field.dart' show PromptInput;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'lab.dart' show recordLabError;
import 'keyboard_shortcuts.dart';

const ink = Color(0xff0d0d0e);
const panel = Color(0xff1c1b1a);
const paper = Color(0xfff1eade);
const muted = Color(0xffb8afa2);
const brass = Color(0xffdfb779);
const edge = Color(0xff393631);
const curve = BorderRadius.all(Radius.circular(14));
const portraitCorners = BorderRadius.all(Radius.circular(10));
const portraitAlignment = Alignment(0, -.35);
const portraitPhoneAspect = 1.22;
const controlGap = 12.0;

/// Vertical content for the app's forms and reading panels. Intrinsic groups
/// shrink to fit, scrolling sections keep the same alignment and rhythm.
Widget formSection(
  List<Widget> children, {
  double spacing = 0,
  CrossAxisAlignment align = CrossAxisAlignment.start,
  EdgeInsetsGeometry? padding,
  bool shrink = false,
  bool scroll = false,
}) {
  final column = Column(
    crossAxisAlignment: align,
    spacing: spacing,
    mainAxisSize: shrink ? MainAxisSize.min : MainAxisSize.max,
    children: children,
  );
  if (scroll) return SingleChildScrollView(padding: padding, child: column);
  return padding == null ? column : Padding(padding: padding, child: column);
}

Widget optionField(
  String? label,
  String? value,
  Iterable<String> values,
  ValueChanged<String> choose, {
  String Function(String)? display,
  bool expanded = false,
}) => DropdownButtonFormField<String>(
  key: ValueKey(value),
  initialValue: value,
  isExpanded: expanded,
  decoration: InputDecoration(labelText: label),
  items: [
    for (final v in values)
      DropdownMenuItem(value: v, child: Text(display?.call(v) ?? v)),
  ],
  onChanged: (v) {
    if (v != null && v != value) choose(v);
  },
);

Widget watchData<T>(Stream<T> stream, Widget Function(T) show) =>
    StreamBuilder<T>(
      stream: stream,
      builder: (_, snapshot) => snapshot.hasError
          ? Center(child: SelectableText(snapshot.error.toString()))
          : snapshot.hasData
          ? show(snapshot.requireData)
          : const Center(child: CircularProgressIndicator()),
    );

/// One vocabulary for actions in menus, settings, dialogs and the room toolbar.
/// Icon-only actions always carry the same accessible label as their menu entry.
Widget actionIcon(
  String label,
  IconData icon,
  VoidCallback? run, {
  double? size,
}) => IconButton(
  tooltip: label,
  icon: Icon(icon, size: size),
  onPressed: run,
);

Widget actionRow(
  String label,
  VoidCallback? run, {
  String? detail,
  IconData? icon,
  Widget? trailing,
  bool selected = false,
}) => ListTile(
  title: Text(label),
  subtitle: detail == null ? null : Text(detail),
  leading: icon == null ? null : Icon(icon),
  trailing: trailing,
  selected: selected,
  onTap: run,
);

/// Voice, authoring, help, and portrait tools select one option at a time.
Widget choiceBand<T>(
  Iterable<T> values,
  T current,
  String Function(T) label,
  ValueChanged<T> choose, {
  WrapAlignment alignment = WrapAlignment.start,
  bool compact = false,
  String Function(T)? identifier,
}) => Wrap(
  spacing: 6,
  runSpacing: 4,
  alignment: alignment,
  children: [
    for (final value in values)
      identifiedControl(
        identifier?.call(value),
        ChoiceChip(
          label: Text(label(value)),
          selected: value == current,
          showCheckmark: false,
          padding: compact ? const EdgeInsets.symmetric(horizontal: 2) : null,
          labelPadding: compact
              ? const EdgeInsets.symmetric(horizontal: 4)
              : null,
          onSelected: (_) => choose(value),
        ),
      ),
  ],
);

Widget switchRow(
  String label,
  bool value,
  ValueChanged<bool>? change, {
  String? detail,
  EdgeInsetsGeometry? padding,
}) => SwitchListTile(
  title: Text(label),
  subtitle: detail == null ? null : Text(detail),
  contentPadding: padding,
  value: value,
  onChanged: change,
);

Future<T?> openPage<T>(BuildContext context, Widget page, {String? name}) =>
    Navigator.push<T>(
      context,
      MaterialPageRoute(
        settings: RouteSettings(name: name),
        builder: (_) => page,
      ),
    );

typedef ActionButtonBuilder =
    Widget Function({
      required VoidCallback? onPressed,
      Widget? icon,
      required Widget label,
    });
Widget actionButton(
  String label,
  VoidCallback? run, {
  ActionButtonBuilder button = TextButton.icon,
  IconData? icon,
}) => button(
  onPressed: run,
  icon: icon == null ? null : Icon(icon),
  label: Text(label),
);

// Resolve the pop target in the route's builder. A gallery or editor can sit
// above another dialog and must return its result to the immediate caller.
Future<T?> dialog<T>(
  BuildContext context,
  WidgetBuilder build, {
  bool dismissible = true,
  String? name,
}) => showDialog<T>(
  routeSettings: RouteSettings(name: name),
  context: context,
  builder: build,
  barrierDismissible: dismissible,
);

// One confirmation surface for destructive and consequential actions. The
// detail stays selectable so identifiers and counts can be copied.
Future<bool> confirm(
  BuildContext context,
  String title, {
  String action = 'Delete',
  String? detail,
  bool destructive = true,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: detail == null ? null : SelectableText(detail),
        actions: [
          dialogButton(c, 'Cancel'),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(c).colorScheme.errorContainer,
                    foregroundColor: Theme.of(c).colorScheme.onErrorContainer,
                  )
                : null,
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

// The plain dialog actions close their route with a fixed result.
Widget dialogButton(BuildContext c, String label, [Object? result]) =>
    TextButton(onPressed: () => Navigator.pop(c, result), child: Text(label));
Widget dialogOption(BuildContext c, String label, [Object? result]) =>
    SimpleDialogOption(
      onPressed: () => Navigator.pop(c, result),
      child: Text(label),
    );

void notify(BuildContext c, Object e) {
  if (c.mounted) {
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text('$e')));
  }
}

Widget problemText(BuildContext context, String problem) => SelectableText(
  problem,
  style: TextStyle(color: Theme.of(context).colorScheme.error),
);

// Cancel stays unavailable while a save is running.
List<Widget> saveActions(
  BuildContext context,
  VoidCallback? save, {
  String label = 'Save',
  List<Widget> extra = const [],
}) => [
  identifiedControl(
    'keep.editor.cancel',
    TextButton(
      onPressed: save == null ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
  ),
  ...extra,
  identifiedControl(
    'keep.editor.save',
    FilledButton(onPressed: save, child: Text(label)),
  ),
];

// This attaches durable identity to the actual accessible control. Labels
// may change for copy, localization or layout, but a lab script should still
// reach the same action. Merge semantics so the label, identifier and actions
// describe the same element. Don't add an alternate event handler just for
// the lab, or make protected fields public for automation convenience.
Widget identifiedControl(String? id, Widget control) => id == null
    ? control
    : MergeSemantics(
        child: Semantics(identifier: id, child: control),
      );

/// An operation owns the page's busy indicator until its future settles.
/// All callers, including repeated taps before a rebuild, share this boundary.
mixin PageOperation<T extends StatefulWidget> on State<T> {
  String? working, problem;
  bool get busy => working != null;

  Future<void> run(String label, Future<void> Function() action) async {
    if (busy || !mounted) return;
    setState(() {
      working = label;
      problem = null;
    });
    try {
      await action();
    } catch (error) {
      problem = error.toString();
      if (kDebugMode) recordLabError(problem!);
    } finally {
      if (mounted) setState(() => working = null);
    }
  }

  VoidCallback? task(String label, Future<void> Function() action) =>
      busy ? null : () => run(label, action);

  // A successful editor closes with its saved result. A failed save retains the draft.
  Future<void> attempt(Future<Object?> Function() save) =>
      run('Saving', () async {
        final result = await save();
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context, result);
        }
      });
}

Widget editorDialog(
  BuildContext context, {
  required String title,
  String action = 'Save',
  List<Widget> extra = const [],
  double width = 540,
  double spacing = 0,
  String? problem,
  Widget? header,
  Key? fieldsKey,
  required VoidCallback? save,
  required List<Widget> fields,
}) {
  final actions = saveActions(context, save, label: action, extra: extra);
  final compact = MediaQuery.sizeOf(context).width < 600;
  final content = KeyedSubtree(
    key: fieldsKey,
    child: formSection(
      [
        if (!compact) ?header,
        ...fields,
        if (problem != null) problemText(context, problem),
      ],
      spacing: spacing,
      align: CrossAxisAlignment.stretch,
      scroll: true,
    ),
  );
  final editor = adaptiveDialog(
    context,
    title,
    content,
    actions,
    width: width,
    full: compact,
    header: header,
  );
  return CallbackShortcuts(
    bindings: {
      if (save != null && action == 'Save') KeepShortcut.save.binding: save,
    },
    child: editor,
  );
}

/// A narrow editor keeps its controls above the keyboard, with its title and
/// section picker still reachable as the fields scroll.
Widget adaptiveDialog(
  BuildContext context,
  String title,
  Widget body,
  List<Widget> actions, {
  required double width,
  required bool full,
  double? height,
  Widget? header,
  bool back = false,
}) {
  if (!full) {
    return AlertDialog(
      title: Text(title),
      content: SizedBox(width: width, height: height, child: body),
      actions: actions,
    );
  }
  return Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(title: Text(title), automaticallyImplyLeading: back),
      body: SafeArea(
        child: formSection(
          [?header, Expanded(child: body)],
          align: CrossAxisAlignment.stretch,
          padding: const EdgeInsets.symmetric(horizontal: 16),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: actions,
          ),
        ),
      ),
    ),
  );
}

Widget draftField(
  String? id,
  String label,
  String initial,
  ValueChanged<String> changed, {
  int minLines = 1,
  int maxLines = 1,
  bool autofocus = false,
  bool secret = false,
  String? helper,
}) => identifiedControl(
  secret ? null : id,
  TextFormField(
    initialValue: initial,
    autofocus: autofocus,
    obscureText: secret,
    enableSuggestions: !secret,
    autocorrect: !secret,
    minLines: minLines,
    maxLines: maxLines,
    onChanged: changed,
    decoration: InputDecoration(labelText: label, helperText: helper),
  ),
);

/// Short-lived editors retain their draft until the owner saves or cancels.
/// A null result keeps the draft open. Validation failures stay with the form.
Future<T?> editDraft<T>(
  BuildContext context,
  String title, {
  required List<Widget> Function(BuildContext, StateSetter, VoidCallback)
  fields,
  required T? Function() accept,
  String action = 'Save',
  double width = 420,
  bool barrierDismissible = true,
  List<Widget> Function(BuildContext, StateSetter)? extra,
}) {
  String? problem;
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (c) => StatefulBuilder(
      builder: (c, update) {
        void submit() {
          try {
            final value = accept();
            if (value != null) Navigator.pop(c, value);
          } catch (e) {
            update(() => problem = e.toString());
          }
        }

        return editorDialog(
          c,
          title: title,
          width: width,
          spacing: controlGap,
          save: submit,
          action: action,
          fields: fields(c, update, submit),
          problem: problem,
          extra: extra?.call(c, update) ?? const [],
        );
      },
    ),
  );
}

/// One multi-line text editor. [accept] returns the dialog result, null to
/// keep editing, or throws to show why the text cannot be accepted. [extra]
/// actions close with a fixed result. The field is the only thing to type
/// in, so it opens with the cursor in it. [enterSends] accepts a prompt with
/// the key that sends the room draft; leave it off where the text is a list
/// or a long prompt and Enter has to stay a new line.
Future<T?> editText<T>(
  BuildContext context,
  String title,
  String initial,
  T? Function(String) accept, {
  String action = 'Save',
  String? label,
  String? hint,
  bool barrierDismissible = true,
  TextStyle? style,
  int minLines = 3,
  int maxLines = 9,
  double? width,
  Map<String, T> extra = const {},
  bool prompt = false,
  bool enterSends = false,
  bool secret = false,
  String? restoreDefault,
  String? identifier = 'keep.editor.text',
  String? note,
}) {
  assert(prompt || !enterSends);
  var text = initial;
  var revision = 0;
  final decoration = InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: note,
    helperMaxLines: 4,
  );
  return editDraft<T>(
    context,
    title,
    width: width ?? 420,
    action: action,
    accept: () => accept(text),
    barrierDismissible: barrierDismissible,
    fields: (_, _, submit) => [
      identifiedControl(
        secret ? null : identifier,
        prompt
            ? PromptInput(
                // Resetting a prompt draft replaces its controller by key.
                // Ordinary keystrokes keep the same controller so selection and
                // IME composition survive a dialog rebuild.
                key: ValueKey(revision),
                initialValue: text,
                onChanged: (v) => text = v,
                minLines: minLines,
                maxLines: maxLines,
                decoration: decoration,
                autofocus: true,
                onSend: enterSends ? submit : null,
              )
            : TextFormField(
                initialValue: initial,
                autofocus: true,
                obscureText: secret,
                autocorrect: !secret,
                enableSuggestions: !secret,
                onChanged: (v) => text = v,
                minLines: minLines,
                maxLines: maxLines,
                style: style,
                onFieldSubmitted: maxLines == 1 ? (_) => submit() : null,
                decoration: decoration,
              ),
      ),
    ],
    extra: (c, update) => [
      if (restoreDefault != null)
        actionButton(
          'Restore default',
          () => update(() {
            text = restoreDefault;
            revision++;
          }),
        ),
      for (final entry in extra.entries)
        dialogButton(c, entry.key, entry.value),
    ],
  );
}

const technical = TextStyle(
  fontFamily: 'JetBrains Mono',
  fontSize: 12,
  color: muted,
  height: 1.45,
);
const reading = TextStyle(
  fontFamily: 'Plus Jakarta Sans',
  fontSize: 16,
  height: 1.52,
  color: paper,
);
const userWriting = TextStyle(
  fontFamily: 'JetBrains Mono',
  fontSize: 15,
  height: 1.45,
  color: paper,
);
const heading = TextStyle(
  fontFamily: 'Space Grotesk',
  color: paper,
  fontWeight: FontWeight.w500,
);

bool portraitHandset(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return Platform.isAndroid && size.width < 600 && size.height > size.width;
}

const balancedPortrait = .34;
const portraitSizes = {
  'Hidden': 0.0,
  'Compact': .22,
  'Balanced': balancedPortrait,
  'Large': .5,
};

String portraitSizeLabel(double value) =>
    portraitSizes.entries
        .where((e) => (value - e.value).abs() < .001)
        .firstOrNull
        ?.key ??
    'Custom';

enum KeepPalette {
  keep('Keep', Color(0xff483960), Color(0xffaa7ef4), Color(0xfff5efff)),
  fuji('Fuji', Color(0xff245896), Color(0xff77aef5), Color(0xffedf4ff)),
  robot('Robot', Color(0xff285b40), Color(0xff81c99a), Color(0xffe5f6ea)),
  electricSheep(
    'Electric Sheep',
    Color(0xff762f36),
    Color(0xffff757a),
    Color(0xffffe6e5),
  ),
  voldemort(
    'Voldemort',
    Color(0xff895245),
    Color(0xffcf8874),
    Color(0xfffff0e9),
  );

  final String label;
  final Color bubble, accent, text;
  const KeepPalette(this.label, this.bubble, this.accent, this.text);
}

// Shared Material styling keeps the room, secondary pages and dialogs on one
// palette contract. The palette's bubble/accent/text roles serve different
// contrast needs; use the measured colors rather than tinting every secondary
// surface independently. Changing inherited theme defaults affects dialogs
// and pickers even when the room widget itself is unchanged.
ThemeData keepTheme(KeepPalette palette) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: palette.accent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: palette.accent,
        primaryContainer: palette.bubble,
        onPrimaryContainer: palette.text,
        error: const Color(0xffffb4ab),
        errorContainer: const Color(0xff591810),
        onPrimary: ink,
        surface: panel,
        onSurface: paper,
        onSurfaceVariant: muted,
        outline: edge,
        secondary: const Color(0xffa4c6af),
        surfaceContainerLow: ink,
        surfaceContainerHigh: ink,
        surfaceTint: Colors.transparent,
        surfaceContainer: panel,
        surfaceContainerHighest: const Color(0xff292724),
      );
  final border = OutlineInputBorder(
    borderRadius: curve,
    borderSide: const BorderSide(color: edge),
  );
  // Give a thin desktop outline a little more coverage around its bend.
  // Material supplies the selected, focused and disabled state treatments.
  WidgetStateBorderSide? desktopOutline(Color color) => Platform.isWindows
      ? WidgetStateBorderSide.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ||
                  states.contains(WidgetState.focused) ||
                  states.contains(WidgetState.disabled)
              ? null
              : BorderSide(color: color, width: 1.5),
        )
      : null;
  return ThemeData(
    fontFamily: 'Geist',
    colorScheme: scheme,
    scaffoldBackgroundColor: ink,
    appBarTheme: AppBarThemeData(
      toolbarHeight: Platform.isWindows ? 36 : 48,
      backgroundColor: Colors.transparent,
      foregroundColor: paper,
      scrolledUnderElevation: 0,
      titleTextStyle: const TextStyle(
        fontFamily: 'Space Grotesk',
        color: paper,
        fontSize: 21,
      ),
    ),
    dividerTheme: const DividerThemeData(color: edge, thickness: 1, space: 1),
    chipTheme: ChipThemeData(side: desktopOutline(scheme.outlineVariant)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(side: desktopOutline(scheme.outline)),
    ),
    cardTheme: const CardThemeData(
      color: panel,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: curve,
        side: BorderSide(color: edge),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: const Color(0xff151515),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: palette.accent),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: muted,
      selectedColor: palette.accent,
      selectedTileColor: palette.accent.withValues(alpha: .11),
      shape: RoundedRectangleBorder(borderRadius: curve),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? palette.accent : edge,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? ink : muted,
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      dialBackgroundColor: Color(0xff1b1b1d),
      hourMinuteColor: Color(0xff202022),
      dayPeriodColor: Color(0xff202022),
      dayPeriodTextColor: WidgetStateColor.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? palette.accent : muted,
      ),
    ),
    // Dialogs, sheets, drawers and pickers take ink from the scheme's high
    // and low surface containers, untinted.
    popupMenuTheme: const PopupMenuThemeData(color: ink),
    dialogTheme: const DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: curve),
      // Keep useful space for labels inside modal forms on narrow screens.
      insetPadding: EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    ),
  );
}

class KeepBackdrop extends StatelessWidget {
  final Widget child;
  const KeepBackdrop({required this.child, super.key});

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      // The grain belongs to the room surface. Isolating it lets scrolling and
      // token reveals reuse a single backdrop without repainting the texture
      // for each frame.
      const RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color(0xff0f0e0f),
            image: DecorationImage(
              image: AssetImage('assets/room-light.webp'),
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              filterQuality: FilterQuality.low,
            ),
          ),
        ),
      ),
      child,
    ],
  );
}

class PageBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget title;
  final List<Widget>? actions;
  const PageBar({super.key, required this.title, this.actions});

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    title: title,
    actions: actions,
    leading:
        Platform.isWindows &&
            ModalRoute.of(context)?.impliesAppBarDismissal == true
        ? const MouseBackButton()
        : null,
  );
}

class MouseBackButton extends StatefulWidget {
  final String? tooltip;
  const MouseBackButton({super.key, this.tooltip});

  @override
  State<MouseBackButton> createState() => _MouseBackButtonState();
}

class _MouseBackButtonState extends State<MouseBackButton> {
  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_mouseBack);
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_mouseBack);
    }
    super.dispose();
  }

  void _mouseBack(PointerEvent event) {
    // A covered page can still have a mounted arrow. Only the current route
    // can handle the press, so a dialog without Back keeps its draft. Acting
    // on the down event gives one action per press and release.
    if (event is PointerDownEvent &&
        event.kind == PointerDeviceKind.mouse &&
        event.buttons == kBackMouseButton &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip:
        widget.tooltip ?? MaterialLocalizations.of(context).backButtonTooltip,
    // The mouse and arrow share the route's pop guard. Room tools go up a
    // level in place through it.
    onPressed: () => Navigator.maybePop(context),
    icon: const BackButtonIcon(),
  );
}

/// Keeps long-form tools readable on a wide monitor and full width on a phone.
class ReadingPage extends StatelessWidget {
  final PreferredSizeWidget appBar;
  final Widget body;
  final Widget? floatingActionButton;
  final double maxWidth;
  const ReadingPage({
    super.key,
    required this.appBar,
    required this.body,
    this.floatingActionButton,
    this.maxWidth = 840,
  });
  @override
  Widget build(BuildContext context) => KeepBackdrop(
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: appBar,
          floatingActionButton: floatingActionButton,
          body: SafeArea(top: false, child: body),
        ),
      ),
    ),
  );
}

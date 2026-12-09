import 'navigation.dart' show KeepDestinations;
import 'dart:io';
import 'package:flutter/services.dart'
    show BasicMessageChannel, PlatformException, StringCodec;
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'editors.dart' show editPrompt;
import 'recollection.dart' show afterDarkDirection;
import 'updates.dart';

Widget _settingsSwitch(
  String label,
  bool value,
  ValueChanged<bool>? change, {
  String? detail,
}) {
  if (!Platform.isWindows) {
    return switchRow(label, value, change, detail: detail);
  }
  // The whole desktop row owns one click, including clicks on the thumb.
  return MergeSemantics(
    child: Semantics(
      toggled: value,
      enabled: change != null,
      child: ListTile(
        enabled: change != null,
        title: Text(label),
        subtitle: detail == null ? null : Text(detail),
        onTap: change == null ? null : () => change(!value),
        trailing: ExcludeFocus(
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: Switch(
                value: value,
                onChanged: change,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class PreferencesPage extends StatelessWidget {
  final Map<String, String> values;
  final Future<void> Function(String key, String value) save;
  final ValueNotifier<double> portrait;
  final KeepDestinations screens;
  const PreferencesPage(
    this.values,
    this.save,
    this.portrait,
    this.screens, {
    super.key,
  });
  Future<void> change(BuildContext context, String key, String value) async {
    try {
      await save(key, value);
    } catch (e) {
      if (context.mounted) notify(context, e);
    }
  }

  // The switch applies immediately. The longer prompt is a draft with Save and
  // Cancel so partial direction cannot enter a concurrent reply while the owner
  // is still composing it.
  Future<void> editPreference(BuildContext context, String key) async {
    final saved = key == 'afterDarkPrompt'
        ? await editPrompt(
            context,
            'After Dark prompt',
            values[key] ?? afterDarkDirection,
            minLines: 4,
            maxLines: 12,
            restoreDefault: afterDarkDirection,
          )
        : await editText<String>(
            context,
            'Reply language',
            values[key] ?? '',
            (v) => v.trim(),
            label: 'Language name',
            identifier: 'keep.settings.replyLanguage',
            hint: 'Automatic',
            minLines: 1,
            maxLines: 1,
            barrierDismissible: false,
            extra: {'Use Automatic': ''},
          );
    if (saved != null && context.mounted) await change(context, key, saved);
  }

  Widget group(String title, List<Widget> rows) => formSection(
    [
      Text(title, style: technical),
      Card(
        child: Column(
          children: ListTile.divideTiles(color: edge, tiles: rows).toList(),
        ),
      ),
    ],
    align: CrossAxisAlignment.stretch,
    spacing: 6,
    padding: const EdgeInsets.only(bottom: 18),
  );

  Widget timeRow(BuildContext context, String title, String key, int fallback) {
    final minutes = int.tryParse(values[key] ?? '') ?? fallback;
    final time = TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
    return actionRow(title, () async {
      final chosen = await showTimePicker(context: context, initialTime: time);
      if (chosen != null && context.mounted) {
        await change(context, key, '${chosen.hour * 60 + chosen.minute}');
      }
    }, trailing: Text(time.format(context), style: technical));
  }

  Widget link(String id, String label) => identifiedControl(
    'keep.settings.$id',
    actionRow(label, screens[id]!, trailing: const Icon(Icons.chevron_right)),
  );

  @override
  Widget build(BuildContext context) {
    Widget toggle(String label, String key, {String? detail}) =>
        identifiedControl(
          'keep.settings.$key',
          _settingsSwitch(
            label,
            values[key] == 'on',
            (v) => change(context, key, v ? 'on' : 'off'),
            detail: detail,
          ),
        );
    return ReadingPage(
      appBar: PageBar(title: const Text('Settings')),
      body: formSection(
        [
          group('You', [link('profile', 'Your profile')]),
          group('Appearance', [
            formSection(
              [
                const Text('Color scheme'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in KeepPalette.values)
                      ChoiceChip(
                        label: Text(p.label),
                        avatar: CircleAvatar(
                          backgroundColor: p.bubble,
                          child: Icon(Icons.circle, color: p.accent, size: 8),
                        ),
                        selected:
                            Theme.of(context).colorScheme.primary == p.accent,
                        showCheckmark: false,
                        onSelected: (selected) {
                          if (selected) change(context, 'palette', p.name);
                        },
                      ),
                  ],
                ),
              ],
              spacing: 8,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
            if (!portraitHandset(context))
              actionRow(
                'Portrait placement',
                null,
                trailing: DropdownButton<String>(
                  value: values['portraitPlacement'] ?? 'Auto',
                  items: [
                    for (final name in ['Auto', 'Top', 'Side'])
                      DropdownMenuItem(value: name, child: Text(name)),
                  ],
                  onChanged: (value) =>
                      change(context, 'portraitPlacement', value!),
                ),
              ),
            toggle('Fit entire top portrait', 'fitPortrait'),
            ValueListenableBuilder<double>(
              valueListenable: portrait,
              builder: (_, v, _) => actionRow(
                'Portrait size',
                screens['portrait.size']!,
                trailing: Text(
                  portraitHandset(context)
                      ? portraitSizeLabel(v)
                      : v == 0
                      ? 'Hidden'
                      : '${(v * 100).round()}%',
                  style: technical,
                ),
              ),
            ),
          ]),
          group('Conversation', [
            actionRow(
              'Reply language',
              () => editPreference(context, 'replyLanguage'),
              detail: switch (values['replyLanguage']) {
                final String language when language.isNotEmpty => language,
                _ => 'Automatic',
              },
              trailing: const Icon(Icons.edit_outlined),
            ),
            actionRow(
              'After Dark prompt',
              () => editPreference(context, 'afterDarkPrompt'),
              trailing: const Icon(Icons.edit_outlined),
            ),
          ]),
          group('Wandering Thoughts', [
            toggle(
              'Prepare wandering thoughts on this device',
              'prepareWandering',
              detail:
                  'While this room is open, Keep can send recent conversation to the Actor after an hour apart. Provider charges may apply. A bubble appears when a thought is ready.',
            ),
          ]),
          group('Quiet hours', [
            timeRow(context, 'Quiet from', 'quietStart', 22 * 60),
            timeRow(context, 'Quiet until', 'quietEnd', 8 * 60),
          ]),
          group('Models & providers', [
            link('models.actor', 'Actor model'),
            link('models.director', 'Director model'),
            link('providers', 'Providers'),
          ]),
          if (screens.containsKey('voice'))
            group('Voice', [link('voice', 'Voice')]),
          if (screens.containsKey('weather'))
            group('Weather', [link('weather', 'Weather')]),
          group('Vault & sync', [link('vault', 'Vault'), link('sync', 'Sync')]),
          group('Diagnostics', [link('enthusiast-stats', 'Enthusiast stats')]),
          if (Platform.isWindows) group('Windows', [const _WindowsStartup()]),
          group('Updates', [
            const UpdateCheck(),
            toggle(
              'Check when Keep opens',
              'checkUpdates',
              detail:
                  'Asks GitHub for the current version each time Keep opens and tells you when it is newer. Off, Keep contacts GitHub only when you press Check.',
            ),
          ]),
          group('Help', [link('help', 'Help')]),
        ],
        scroll: true,
        align: CrossAxisAlignment.stretch,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
      ),
    );
  }
}

class _WindowsStartup extends StatefulWidget {
  const _WindowsStartup();
  @override
  State<_WindowsStartup> createState() => _WindowsStartupState();
}

class _WindowsStartupState extends State<_WindowsStartup> {
  static const channel = BasicMessageChannel<String>(
    'keep/startup',
    StringCodec(),
  );
  String? state;
  int revision = 0;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () => request('read'));
    request('read');
  }

  // Optimistic visual state responds to the click; the OS acknowledgement
  // remains authoritative. Resume can trigger another read while a toggle
  // is outstanding, so allow only the latest response to update the widget.
  // Don't persist a second 'startup enabled' value in the vault: shortcuts
  // can be changed independently of Keep.
  Future<void> request(String action) async {
    final current = ++revision;
    if (action == 'on' || action == 'off') setState(() => state = action);
    String? result;
    try {
      result = await channel.send(action);
    } on PlatformException catch (error) {
      result = error.message;
    }
    if (mounted && current == revision) {
      setState(
        () => state = result ?? 'Could not read Windows startup settings.',
      );
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final available = state == 'on' || state == 'off';
    final row = identifiedControl(
      'keep.settings.startup',
      _settingsSwitch(
        'Run Keep at startup',
        state == 'on',
        available ? (on) => request(on ? 'on' : 'off') : null,
      ),
    );
    if (state == null || available) return row;
    final managed = state == 'blocked' || state == 'unknown';
    return Column(
      children: [
        row,
        actionRow(
          managed ? 'Open Windows Startup Apps' : 'Check again',
          () => request(managed ? 'manage' : 'read'),
          detail: switch (state) {
            'blocked' => 'Disabled in Windows Startup Apps.',
            'unknown' => 'Check the current state in Windows Startup Apps.',
            _ => state!,
          },
        ),
      ],
    );
  }
}

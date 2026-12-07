import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'cloned_voice.dart';
import 'vault.dart';
import 'voice.dart';
import 'dart:async';

class FigureVoicePage extends StatefulWidget {
  final Vault vault;
  final Figure figure;
  final Voice voice;
  const FigureVoicePage(this.vault, this.figure, this.voice, {super.key});
  @override
  State<FigureVoicePage> createState() => _FigureVoiceState();
}

class _FigureVoiceState extends State<FigureVoicePage>
    with PageOperation<FigureVoicePage> {
  final phrase = TextEditingController(
    text: 'There you are. Come sit with me a while.',
  );
  VoiceSample? candidate;
  FigureVoice selected = const FigureVoice();
  bool installed = false;
  String get id => widget.figure.id;
  @override
  void initState() {
    super.initState();
    run('Opening voice', refresh);
  }

  @override
  void dispose() {
    unawaited(widget.voice.stop());
    phrase.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    selected = await FigureVoice.load(widget.vault, id, showSample: true);
    installed = await (await pocketDirectory()).exists();
  }

  Future<void> choose() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Wave audio',
          extensions: ['wav'],
          mimeTypes: ['audio/wav', 'audio/x-wav'],
        ),
      ],
    );
    if (file != null) candidate = await VoiceSample.fromWav(file.path);
  }

  Future<void> selectSystem() async {
    final options = await widget.voice.available();
    if (!mounted) return;
    final name = await dialog<String>(
      context,
      (c) => SimpleDialog(
        title: const Text('System voice'),
        children: [
          dialogOption(c, 'Device default', '@system'),
          for (final v in options)
            dialogOption(c, "${v['name']} · ${v['locale']}", v['name']),
        ],
      ),
    );
    if (name != null) await select(name);
  }

  Future<void> select(String value) async {
    await widget.voice.stop();
    await widget.vault.db.execute(
      'INSERT OR REPLACE INTO preferences VALUES(?,?)',
      ['voice.$id', value],
    );
    await refresh();
  }

  // The Figure owns its voice and controls. The installation owns the
  // credential, so restoring a Figure or moving it to another device can
  // require a new local credential.
  Future<void> configureCloud(SpeechService service) async {
    final google = service == SpeechService.google;
    final saved = selected.cloud?.service == service ? selected.cloud : null;
    var voice = saved?.name ?? (google ? 'en-US-Standard-C' : 'eve');
    var language = saved?.language ?? (google ? 'en-US' : 'en');
    var speed = saved?.speed ?? 1.0, pitch = saved?.pitch ?? 0.0;
    var key = '';
    final hasKey =
        (await secure.read(key: service.credentialSlot))?.isNotEmpty == true;
    if (!mounted) return;
    final use = await editDraft<bool>(
      context,
      '${service.label} speech',
      fields: (_, update, _) => [
        draftField(
          'keep.voice.id',
          'Voice ID',
          voice,
          (v) => update(() => voice = v),
        ),
        draftField(
          'keep.voice.language',
          'Language',
          language,
          (v) => language = v,
        ),
        draftField(
          null,
          hasKey
              ? 'Replace saved API key (optional)'
              : 'API key for this device',
          key,
          (v) => key = v,
          secret: true,
        ),
        Text('Speaking rate · ${speed.toStringAsFixed(1)}'),
        Slider(
          value: speed,
          min: .7,
          max: 1.5,
          divisions: 8,
          onChanged: (v) => update(() => speed = v),
        ),
        if (google && !voice.contains('Chirp')) ...[
          Text('Pitch · ${pitch.round()} semitones'),
          Slider(
            value: pitch,
            min: -20,
            max: 20,
            divisions: 40,
            onChanged: (v) => update(() => pitch = v),
          ),
        ],
      ],
      accept: () {
        if (voice.trim().isEmpty ||
            language.trim().isEmpty ||
            (!hasKey && key.trim().isEmpty)) {
          throw const FormatException(
            'Enter a voice, language and credential.',
          );
        }
        return true;
      },
    );
    if (use != true) return;
    if (key.trim().isNotEmpty) {
      await secure.write(key: service.credentialSlot, value: key.trim());
    }
    await select(
      CloudVoice(
        service,
        voice.trim(),
        language.trim(),
        speed,
        pitch,
      ).preference,
    );
  }

  Future<void> preview(FigureVoice choice) =>
      widget.voice.readAloud(widget.vault, id, phrase.text, preview: choice);

  @override
  Widget build(BuildContext context) {
    final clip = candidate ?? selected.sample;
    return ReadingPage(
      appBar: PageBar(title: Text('${widget.figure.name}’s voice')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            title: const Text('System voice'),
            subtitle: Text(selected.systemLabel),
            onTap: task('Choosing voice', selectSystem),
          ),
          for (final service in SpeechService.values)
            ListTile(
              title: Text('${service.label} speech'),
              subtitle: Text(
                selected.cloud?.service == service
                    ? 'Selected'
                    : 'Configure voice and credential',
              ),
              onTap: task('Configuring voice', () => configureCloud(service)),
            ),
          if (selected.cloud != null)
            TextButton(
              onPressed: task('Speaking preview', () => preview(selected)),
              child: const Text('Preview cloud voice'),
            ),
          TextButton(
            onPressed: widget.voice.stop,
            child: const Text('Stop playback'),
          ),
          const Divider(),
          if (!installed)
            ListTile(
              title: const Text('Download local cloned speech'),
              subtitle: const Text(
                'Pocket TTS · 98 MB download. Speech is generated on this device.',
              ),
              onTap: task('Downloading and unpacking Pocket TTS', () async {
                await installPocketVoice();
                await refresh();
              }),
            ),
          ListTile(
            title: const Text('Choose a WAV file'),
            subtitle: Text(
              clip == null
                  ? 'Use 3–20 seconds of a single speaker.'
                  : '${(clip.pcm.length / (2 * clip.rate)).toStringAsFixed(1)} seconds · ${clip.rate} Hz',
            ),
            onTap: task('Opening sample', choose),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: phrase,
            decoration: const InputDecoration(labelText: 'Preview line'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TextButton(
                onPressed: clip == null || !installed
                    ? null
                    : task(
                        'Speaking preview',
                        () => preview(FigureVoice(sample: clip)),
                      ),
                child: const Text('Hear preview'),
              ),
              FilledButton(
                onPressed: clip == null
                    ? null
                    : task('Saving voice', () async {
                        await widget.voice.stop();
                        await clip.save(widget.vault, id);
                        candidate = null;
                        await refresh();
                      }),
                child: const Text('Use this voice'),
              ),
              if (selected.sample != null)
                TextButton(
                  onPressed: task('Removing sample', () async {
                    await widget.voice.stop();
                    await widget.vault.db.execute(
                      "DELETE FROM assets WHERE figure=? AND kind='voice sample'",
                      [widget.figure.id],
                    );
                    candidate = null;
                    await refresh();
                  }),
                  child: const Text('Remove saved sample'),
                ),
            ],
          ),
          if (working != null) Text(working!),
          if (problem != null) SelectableText(problem!),
        ],
      ),
    );
  }
}

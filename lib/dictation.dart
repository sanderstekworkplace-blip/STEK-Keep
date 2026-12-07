import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'cloned_voice.dart'
    show downloadModelFile, fileDigest, installModel, pcmSamples;
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'appearance.dart';
import 'vault.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

const _model = 'sherpa-onnx-nemo-parakeet-unified-en-0.6b-int8-non-streaming';
const _revision = '8c3a10fb13408c7a7054f6898958bf1c64a8d6c7';
const _files = {
  'tokens.txt':
      'dc0b4584ab2e4ddbf888425c076c61b736e7356a015250db7d307e6f1a8188ff',
  'joiner.int8.onnx':
      '869f43f7d24595c55581ad3bf249a935fb8a71389fbdaa7504b9f46f93140f8a',
  'decoder.int8.onnx':
      'a5e223392c90e75f8144cdb5eb95af7625db389e39edef2bd1a9c872b3298fe6',
  'encoder.int8.onnx':
      '6716910b7a0833997fec7a410494c995d70124001a0e9b66d6370d6aced577e0',
};
const _inputKey = 'keep.reconstruction.dictation-input';
Future<Directory> dictationDirectory() async =>
    Directory('${(await getApplicationSupportDirectory()).path}/$_model');
Future<void> installDictation(
  String? folder,
) async => installModel(await dictationDirectory(), (client, staging) async {
  final ready = await Directory('$staging/ready').create();
  for (final MapEntry(key: name, value: digest) in _files.entries) {
    final output = File('${ready.path}/$name');
    if (folder != null) {
      await File('$folder/$name').copy(output.path);
    } else {
      await downloadModelFile(
        client,
        Uri.parse(
          'https://huggingface.co/csukuangfj2/$_model/resolve/$_revision/$name',
        ),
        output,
        'Dictation',
      );
    }
    if (await fileDigest(output) != digest) {
      throw FormatException(
        'The dictation file $name differs from the original model.',
      );
    }
  }
  return ready;
});

// The recorder supplies mono 16 kHz signed PCM. The decoder consumes normalized
// samples at that same rate. Keep construction and release of its native handles
// on the worker so model loading and decoding leave the room responsive.
Future<String> transcribeSpeech(String root, Uint8List pcm) => Isolate.run(() {
  sherpa.initBindings();
  final recognizer = sherpa.OfflineRecognizer(
    sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        transducer: sherpa.OfflineTransducerModelConfig(
          encoder: '$root/encoder.int8.onnx',
          decoder: '$root/decoder.int8.onnx',
          joiner: '$root/joiner.int8.onnx',
        ),
        tokens: '$root/tokens.txt',
        modelType: 'nemo_transducer',
        numThreads: 4,
      ),
    ),
  );
  try {
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: pcmSamples(pcm), sampleRate: 16000);
      recognizer.decode(stream);
      return recognizer.getResult(stream).text.trim();
    } finally {
      stream.free();
    }
  } finally {
    recognizer.free();
  }
});

// Windows local dictation is a composer input aid, not a chat operation:
// recording and decoding do not authorize Send. Native Sherpa handles are
// created/freed on the decoder worker; the chosen input device and local model
// are installation settings. Android uses the selected keyboard's dictation
// instead of duplicating a recording workflow in the room.
class DictationButton extends StatefulWidget {
  final String figure;
  final Future<void> Function(String, String) append;
  const DictationButton(this.figure, this.append, {super.key});
  @override
  State<DictationButton> createState() => _DictationButtonState();
}

class _DictationButtonState extends State<DictationButton> {
  // Constructing AudioRecorder creates a native session even before recording.
  AudioRecorder? _recorder;
  AudioRecorder get recorder => _recorder ??= AudioRecorder();
  ({String figure, Future<Uint8List> bytes})? audio;
  bool working = false;
  @override
  void dispose() {
    unawaited(_recorder?.dispose());
    super.dispose();
  }

  Future<void> inputDevice() async {
    final devices = await recorder.listInputDevices();
    if (!mounted) return;
    final selected = await dialog<String>(context, (c) => SimpleDialog(
        title: const Text('Dictation input'),
        children: [
          dialogOption(c, 'Windows default', ''),
          for (final d in devices) dialogOption(c, d.label, d.id),
        ],
      ),
    );
    if (selected != null) {
      await secure.write(key: _inputKey, value: selected);
    }
  }

  Future<void> tap() async {
    final target = widget.figure;
    setState(() => working = true);
    try {
      final model = await dictationDirectory();
      if (!await model.exists()) {
        if (!mounted) return;
        final existing = await dialog<bool>(context, (c) => AlertDialog(
            title: const Text('Set up local dictation'),
            content: const Text(
              'Parakeet uses 663 MB. Your microphone audio stays on this computer.',
            ),
            actions: [
              dialogButton(c, 'Use existing model files', true),
              FilledButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Download'),
              ),
            ],
          ),
        );
        if (existing == null) return;
        final folder = existing ? await getDirectoryPath() : null;
        if (existing && folder == null) return;
        await installDictation(folder);
      }
      if (!mounted) return;
      if (audio == null) {
        if (!await recorder.hasPermission()) {
          throw StateError('Windows microphone access is disabled.');
        }
        final chosen = await secure.read(key: _inputKey);
        final input = chosen == null || chosen.isEmpty
            ? null
            : (await recorder.listInputDevices())
                      .where((d) => d.id == chosen)
                      .firstOrNull ??
                  (throw StateError(
                    'The selected microphone is unavailable. Hold the microphone button to choose an input.',
                  ));
        if (!mounted) return;
        final capture = await recorder.startStream(
          RecordConfig(
            device: input,
            encoder: AudioEncoder.pcm16bits,
            sampleRate: 16000,
            numChannels: 1,
          ),
        );
        // A microphone capture can outlive the open room. Bind it to the Figure
        // at recording start so a late transcription cannot land in another
        // Figure’s draft.
        final bytes = capture
            .fold<BytesBuilder>(BytesBuilder(copy: false), (b, p) => b..add(p))
            .then((b) => b.takeBytes());
        bytes.ignore(); // Report capture errors when Finish awaits the result.
        audio = (figure: target, bytes: bytes);
      } else {
        final recording = audio!;
        // Stopping closes the capture stream. Awaiting its collected bytes first
        // would wait on the recorder that this action is responsible for
        // stopping.
        await recorder.stop();
        audio = null;
        final bytes = await recording.bytes;
        if (bytes.isEmpty) {
          throw StateError('The microphone returned no audio.');
        }
        final words = await transcribeSpeech(model.path, bytes);
        if (words.isEmpty) throw StateError('No speech was recognized.');
        if (mounted) await widget.append(recording.figure, words);
      }
    } catch (e) {
      if (mounted) notify(context, e);
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: audio == null ? 'Dictate locally' : 'Finish dictation',
    onPressed: working ? null : tap,
    onLongPress: working || audio != null ? null : inputDevice,
    icon: Icon(audio == null ? Icons.mic_outlined : Icons.stop_circle_outlined),
  );
}

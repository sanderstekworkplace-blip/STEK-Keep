import 'blackflag.dart';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'vault.dart';

const _pack = 'sherpa-onnx-pocket-tts-int8-2026-01-26';
const _download =
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/$_pack.tar.bz2';
// The upstream repack changed its archive hash. All seven model files match Keep's original Pocket TTS inputs.
const _digest =
    'f4da7c7bd465f7b91e89191487fe90504396a51d6f0bcf94d0787633e2657293';
Future<Directory> pocketDirectory() async =>
    Directory('${(await getApplicationSupportDirectory()).path}/$_pack');

final _installs = <String, Future<void>>{};

/// Voice and dictation consider the final directory ready as soon as it exists.
/// [fill] must verify all digests in staging before returning a directory
/// to rename on the same volume. Concurrent callers share the in-process
/// operation. Removing its future on failure lets the owner retry setup.
Future<void> installModel(
  Directory dest,
  Future<Directory> Function(HttpClient client, String staging) fill,
) => _installs[dest.path] ??=
    () async {
      if (await dest.exists()) return;
      final staging = await dest.parent.createTemp('model-install-');
      final client = privateClient()
        ..connectionTimeout = const Duration(seconds: 25);
      try {
        final verified = await fill(client, staging.path);
        // Two Keep processes can finish installing into the same cache. The
        // verified directory's rename elects the winner. A failed rename with no
        // published destination still needs to reach the owner.
        try {
          await verified.rename(dest.path);
        } on FileSystemException {
          if (!await dest.exists()) rethrow;
        }
      } finally {
        client.close(force: true);
        await staging.delete(recursive: true);
      }
    }().whenComplete(() {
      _installs.remove(dest.path);
    });

Future<void> downloadModelFile(
  HttpClient client,
  Uri uri,
  File output,
  String label,
) async {
  final res = await publicDownload(client, uri);
  if (res.statusCode != 200) {
    throw HttpException('$label download returned HTTP ${res.statusCode}.');
  }
  await res.timeout(const Duration(minutes: 2)).pipe(output.openWrite());
}

// Hash on a worker: a model file can be several hundred megabytes.
Future<String> fileDigest(File file) => Isolate.run(
  () async => (await sha256.bind(file.openRead()).first).toString(),
);

// Mono signed 16-bit PCM as the normalized samples both Sherpa models read.
Float32List pcmSamples(Uint8List pcm) {
  final data = ByteData.sublistView(pcm);
  final samples = Float32List(pcm.length ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little) / 32768;
  }
  return samples;
}

Future<void> installPocketVoice() async =>
    installModel(await pocketDirectory(), (client, staging) async {
      final archive = '$staging/model.tar.bz2';
      await downloadModelFile(
        client,
        Uri.parse(_download),
        File(archive),
        'Voice',
      );
      if (await fileDigest(File(archive)) != _digest) {
        throw const FormatException(
          'The downloaded voice model differs from the reviewed package.',
        );
      }
      // Streams the verified archive without an intermediate tar file.
      await Isolate.run(
        () => extractFileToDisk(archive, '$staging/ready', verify: true),
      );
      return Directory('$staging/ready/$_pack');
    });

// The reference sample is Figure material, not an installation's model cache.
// Save the selected bytes so playback, backup and sync do not depend on the
// original user-selected path remaining available. Model runtime files are
// device setup, separately installed and not a portable Figure asset.
class VoiceSample {
  final int rate;
  final Uint8List pcm;
  const VoiceSample(this.rate, this.pcm);
  static Future<VoiceSample> fromWav(String path) => Isolate.run(() {
    sherpa.initBindings();
    final wav = sherpa.readWave(path);
    final rate = wav.sampleRate;
    if (rate < 8000 || rate > 48000 || wav.samples.length < rate * 3) {
      throw const FormatException(
        'Choose a WAV with at least three seconds of speech, sampled at 8–48 kHz.',
      );
    }
    // Both supported platforms are little-endian, the stored PCM byte order.
    final pcm = Int16List(min(wav.samples.length, 20 * rate));
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] = (wav.samples[i].clamp(-1, 1) * 32767).round();
    }
    return VoiceSample(rate, pcm.buffer.asUint8List());
  });
  static Future<VoiceSample?> saved(Vault vault, String figure) async {
    final row = await vault.db.getOptional(
      "SELECT name,body FROM assets WHERE figure=? AND kind='voice sample'",
      [figure],
    );
    return fromRow(row);
  }

  static VoiceSample? fromRow(Map<String, Object?>? row) {
    if (row == null || row['body'] == null) return null;
    return VoiceSample(
      int.parse((row['name'] as String).split(' ').first),
      row['body'] as Uint8List,
    );
  }

  Future<void> save(Vault vault, String figure) => vault.db.writeTransaction((
    tx,
  ) async {
    // One deterministic record per Figure. Concurrent replacements on two
    // devices arbitrate as one synced row by (revision, writer) instead of
    // independent insert/delete pairs that can leave zero or two samples.
    await tx.execute(
      "DELETE FROM assets WHERE figure=? AND kind='voice sample' AND id!=?",
      [figure, 'voice-$figure'],
    );
    await tx.execute(
      'INSERT INTO assets VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,body=excluded.body',
      ['voice-$figure', figure, 'voice sample', '$rate Hz PCM', pcm],
    );
    // The saved sample becomes the active voice in the same transaction;
    // a leftover system/cloud preference must not shadow it.
    await tx.execute('DELETE FROM preferences WHERE key=?', ['voice.$figure']);
  });
}

Future<File> synthesizeClone(VoiceSample clip, String text) async {
  final model = await pocketDirectory();
  if (!await model.exists()) {
    throw StateError(
      'Download the local model in Voice before reading with this sample.',
    );
  }
  final out = File(
    '${(await getTemporaryDirectory()).path}/keep-voice-${randomId(8)}.wav',
  );
  try {
    await Isolate.run(() {
      sherpa.initBindings();
      final root = model.path;
      final tts = sherpa.OfflineTts(
        sherpa.OfflineTtsConfig(
          model: sherpa.OfflineTtsModelConfig(
            numThreads: 2,
            pocket: sherpa.OfflineTtsPocketModelConfig(
              lmFlow: '$root/lm_flow.int8.onnx',
              lmMain: '$root/lm_main.int8.onnx',
              encoder: '$root/encoder.onnx',
              decoder: '$root/decoder.int8.onnx',
              textConditioner: '$root/text_conditioner.onnx',
              vocabJson: '$root/vocab.json',
              tokenScoresJson: '$root/token_scores.json',
            ),
          ),
        ),
      );
      try {
        final audio = tts.generateWithConfig(
          text: text,
          config: sherpa.OfflineTtsGenerationConfig(
            referenceAudio: pcmSamples(clip.pcm),
            referenceSampleRate: clip.rate,
          ),
        );
        if (audio.samples.isEmpty ||
            !sherpa.writeWave(
              filename: out.path,
              samples: audio.samples,
              sampleRate: audio.sampleRate,
            )) {
          throw StateError(
            'The local voice engine produced no playable audio.',
          );
        }
      } finally {
        tts.free();
      }
    });
    return out;
  } catch (_) {
    if (await out.exists()) await out.delete();
    rethrow;
  }
}

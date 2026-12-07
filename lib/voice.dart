import 'blackflag.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'vault.dart';
import 'package:audioplayers/audioplayers.dart';
import 'cloned_voice.dart';
import 'package:flutter_tts/flutter_tts.dart';

enum SpeechService {
  google('Google Cloud'),
  xai('xAI');

  final String label;
  const SpeechService(this.label);
  String get credentialSlot => 'keep.speech.$label';
}

class CloudVoice {
  final SpeechService service;
  final String name, language;
  final double speed, pitch;
  const CloudVoice(
    this.service,
    this.name,
    this.language,
    this.speed,
    this.pitch,
  );

  factory CloudVoice.decode(String stored) {
    final data = jsonDecode(stored);
    if (data case {
      'service': String label,
      'voice': String name,
      'language': String language,
      'speed': num speed,
    }) {
      final service = SpeechService.values
          .where((s) => s.label == label)
          .firstOrNull;
      final pitch = data['pitch'] ?? 0;
      if (service != null &&
          pitch is num &&
          pitch >= -20 &&
          pitch <= 20 &&
          speed >= .7 &&
          speed <= 1.5 &&
          name.isNotEmpty &&
          language.isNotEmpty) {
        return CloudVoice(
          service,
          name,
          language,
          speed.toDouble(),
          pitch.toDouble(),
        );
      }
    }
    throw const FormatException(
      'Invalid saved cloud voice. Choose a voice again.',
    );
  }

  String get preference =>
      '@cloud:${jsonEncode({'service': service.label, 'voice': name, 'language': language, 'speed': speed, if (service == SpeechService.google && !name.contains('Chirp')) 'pitch': pitch})}';
}

// A saved sample can coexist with a device or cloud override. One database
// snapshot decides what will play. The room reads an inactive PCM blob only
// when the editor needs to offer that sample again.
class FigureVoice {
  final String? system;
  final CloudVoice? cloud;
  final VoiceSample? sample;
  const FigureVoice({this.system, this.cloud, this.sample});

  static Future<FigureVoice> load(
    Vault vault,
    String id, {
    bool showSample = false,
  }) async {
    final row = await vault.db.get(
      '''SELECT p.value, a.name, a.body FROM (SELECT ? AS id) f
         LEFT JOIN preferences p ON p.key='voice.'||f.id
         LEFT JOIN assets a ON (p.value IS NULL OR ?) AND a.figure=f.id AND a.kind='voice sample'
         ORDER BY a.id='voice-'||f.id DESC LIMIT 1''',
      [id, showSample ? 1 : 0],
    );
    final String? value = row['value'];
    final sample = VoiceSample.fromRow(row);
    return value != null && value.startsWith('@cloud:')
        ? FigureVoice(
            cloud: CloudVoice.decode(value.substring(7)),
            sample: sample,
          )
        : FigureVoice(system: value, sample: sample);
  }

  String get systemLabel => cloud != null
      ? 'Choose a system voice'
      : system == null && sample != null
      ? 'Using saved sample'
      : system == null || system == '@system'
      ? 'Device default'
      : system!;
}

// Room-owned playback coordinator. System, local clone and cloud synthesis
// differ in cost, latency, privacy and lifecycle, but share ordered playback.
// Stop advances a generation rather than just silencing the current player:
// synthesis or a credential read may finish after a Figure switch. Without
// that ownership check, an old room's voice can start again over the new room.
class Voice {
  // Creating FlutterTts installs its platform message handler. Rooms using only
  // local clones, cloud speech or text never need a system speech session.
  FlutterTts? _speaker;
  AudioPlayer? _player;
  Future<void> _tail = Future.value();
  int _generation = 0;
  HttpClient? _speechClient;
  // All speech backends share this order. Stop invalidates queued work as well
  // as current playback. Keep a failed item visible to its caller while
  // allowing the following item to speak.
  Future<void> readAloud(
    Vault vault,
    String id,
    String text, {
    FigureVoice? preview,
  }) {
    final generation = _generation;
    final next = _tail.then((_) async {
      if (generation != _generation) return;
      try {
        final choice = preview ?? await FigureVoice.load(vault, id);
        if (generation != _generation) return;
        if (choice.cloud case final cloud?) {
          await _cloud(text, cloud, generation);
        } else if (choice.sample case final clip? when choice.system == null) {
          final wav = await synthesizeClone(clip, text);
          try {
            await _play(DeviceFileSource(wav.path), generation);
          } finally {
            await wav.delete();
          }
        } else {
          await _system(text, choice.system, generation);
        }
      } catch (_) {
        if (generation == _generation) rethrow;
      }
    });
    _tail = next.catchError((Object _) {});
    return next;
  }

  Completer<void>? _playing;
  Future<void> _play(Source source, int generation) async {
    if (generation != _generation) return;
    final player = _player ??= AudioPlayer();
    final done = _playing = Completer<void>();
    done.future.ignore();
    // Subscribe before invoking play. A short clip can complete before the
    // platform call returns, leaving this item and every later queued item
    // waiting forever if the listener is installed afterward.
    final events = player.onPlayerComplete.listen(
      (_) {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
    );
    try {
      await player.play(source);
      await done.future;
    } finally {
      _playing = null;
      await events.cancel();
    }
  }

  Future<void> _cloud(
    String prose,
    CloudVoice selection,
    int generation,
  ) async {
    final google = selection.service == SpeechService.google,
        service = selection.service.label;
    final key = await secure.read(key: selection.service.credentialSlot);
    if (generation != _generation) return;
    if (key == null || key.isEmpty) {
      throw StateError(
        'Enter the $service credential in Voice on this device.',
      );
    }
    final serviceUri = Uri.https(
      google ? 'texttospeech.googleapis.com' : 'api.x.ai',
      google ? '/v1/text:synthesize' : '/v1/tts',
    );
    final client = _speechClient = privateClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      // Google limits UTF-8 input bytes. Ending each request before a lead
      // byte keeps every scalar, including surrogate pairs, in one request.
      final encoded = utf8.encode(prose);
      for (var start = 0, end = 0; start < encoded.length; start = end) {
        if (generation != _generation) return;
        end = math.min(start + 3900, encoded.length);
        while (end < encoded.length && encoded[end] & 0xc0 == 0x80) {
          end--;
        }
        final text = utf8.decode(encoded.sublist(start, end));
        final req = await privateRequest(
          client,
          'POST',
          serviceUri,
          json: true,
          credential: (
            origin: serviceUri,
            header: google ? 'X-Goog-Api-Key' : 'Authorization',
            value: google ? key : 'Bearer $key',
          ),
        );
        req.add(
          utf8.encode(
            jsonEncode(
              google
                  ? {
                      'input': {'text': text},
                      'voice': {
                        'name': selection.name,
                        'languageCode': selection.language,
                      },
                      'audioConfig': {
                        'audioEncoding': 'MP3',
                        if (selection.speed != 1.0)
                          'speakingRate': selection.speed,
                        if (selection.pitch != 0) 'pitch': selection.pitch,
                      },
                    }
                  : {
                      'text': text,
                      'voice_id': selection.name,
                      'language': selection.language,
                      'speed': selection.speed,
                    },
            ),
          ),
        );
        final res = await req.close().timeout(const Duration(seconds: 60));
        final body =
            (await res
                    .timeout(const Duration(seconds: 30))
                    .fold(
                      BytesBuilder(copy: false),
                      (b, piece) => b..add(piece),
                    ))
                .takeBytes();
        if (res.statusCode != 200) {
          throw HttpException(
            '$service speech returned HTTP ${res.statusCode}. ${utf8.decode(body, allowMalformed: true).replaceAll(key, "[redacted]").split("\n").take(5).join(" ")}',
          );
        }
        final audio = google
            ? base64Decode(jsonDecode(utf8.decode(body))['audioContent'])
            : body;
        if (audio.isEmpty) {
          throw FormatException('$service returned empty audio.');
        }
        await _play(BytesSource(audio, mimeType: 'audio/mpeg'), generation);
      }
    } finally {
      client.close(force: true);
      if (identical(_speechClient, client)) _speechClient = null;
    }
  }

  Future<List<Map<String, String>>> available() async {
    final voices = await (_speaker ??= FlutterTts()).getVoices as List;
    return [
      for (final v in voices.whereType<Map>())
        if (!Platform.isAndroid || v['network_required'] == '0')
          {
            for (final k in ['name', 'locale', 'identifier'])
              if (v[k] is String) k: v[k] as String,
          },
    ]..sort(
      (a, b) => ('${a['locale']} ${a['name']}').compareTo(
        '${b['locale']} ${b['name']}',
      ),
    );
  }

  Future<void> _system(String prose, String? name, int generation) async {
    final voices = await available();
    if (voices.isEmpty) {
      throw StateError('Install a local system voice to read replies.');
    }
    final voice =
        voices.where((v) => v['name'] == name).firstOrNull ??
        voices
            .where((v) => v['locale']?.startsWith('en') ?? false)
            .firstOrNull ??
        voices.first;
    final speaker = _speaker!;
    await speaker.stop();
    await speaker.awaitSpeakCompletion(true);
    await speaker.setVoice(voice);
    if (generation != _generation) return;
    final result = await speaker.speak(prose);
    if (result == 0) {
      throw StateError('The selected system voice could not speak.');
    }
  }

  Future<void> stop() {
    _generation++;
    _speechClient?.close(force: true);
    final playing = _playing;
    final stopped =
        Future.wait<void>([
              if (_speaker case final speaker?)
                speaker.stop().then<void>((_) {}),
              if (_player case final player?) player.stop(),
            ])
            .whenComplete(() {
              if (playing != null && !playing.isCompleted) playing.complete();
            })
            .then<void>((_) {});
    // New work must not race the previous native Stop.
    _tail = Future.wait([
      _tail,
      stopped,
    ]).then<void>((_) {}, onError: (Object _) {});
    return stopped;
  }

  Future<void> dispose() async {
    await stop();
    await _tail;
    await _player?.dispose();
  }
}

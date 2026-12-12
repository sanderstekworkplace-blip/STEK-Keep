import 'native_formats.dart';
import 'blackflag.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:sqlite_async/sqlite_async.dart' show SqliteReadContext;
import 'package:flutter/foundation.dart';
import 'vault.dart';
import 'recollection.dart';
import 'reply_rules.dart';
import 'providers.dart';
import 'request_stats.dart';
import 'attachments.dart';
import 'sync.dart';
import 'weather.dart';

part 'reflection.dart';

// Supporting operations keep quoted source material at user authority. A
// separate task, when present, follows the stable quotes for provider caching.
// The quotes carry a heading: a bare transcript that ends on the partner's
// line reads as a turn to answer. The protocol encoder joins the quotes and
// the task into one user turn.
List<Map<String, String>> _sourcePrompt(
  String identity,
  String quotes, [
  String? task,
]) => [
  {'role': 'system', 'content': identity},
  {'role': 'user', 'content': section('Exchanges', quotes)},
  if (task != null) {'role': 'user', 'content': section('Task', task)},
];

const _receiveTimeout = Duration(minutes: 3);

class Inference extends ChangeNotifier {
  final String operation, figure, providerId, endpoint, request;
  final DateTime started = DateTime.now();
  ReplyFilter? _filter;
  String? response, visible, error, provider, finish, model, saved;
  StringBuffer? _streamText;
  Timer? _publishing;
  FormatException? _previewFailure;
  int _receivedMs = 0;
  int textChunks = 0, bytesAfterFirstChunk = 0;
  int? firstChunkMs;
  bool _originalReplyText = false;
  int? longestGapMs, bodyBytes, requestBytes, turnUs, beforeWatchMs;
  bool? eventStream;
  Map<String, Object?> stats = {};
  // Token arrivals notify only the reply widget. The room listens for
  // structural changes (pending added or settled, evidence, compaction)
  // through Conversation; rebuilding the whole room per token is wasted work.
  String? _preview;
  String? get preview => _preview;

  String _formatReply(String text, {bool partial = false}) {
    if (operation != 'Conversation' || !text.contains('—')) return text;
    final output = StringBuffer();
    var at = 0;
    for (final match in _replyDash.allMatches(text)) {
      output.write(text.substring(at, match.start));
      at = match.end;
      if (match[1] != null) {
        output.write(match[0]); // Literal text inside backticks.
        continue;
      }
      // A trailing dash or emphasis mark still needs its right context.
      if (partial && _openDashEnd.matchAsPrefix(text, match.end) != null) {
        return output.toString();
      }
      final before = match.start == 0 ? '\n' : text[match.start - 1];
      if (_endOfPhrase.matchAsPrefix(text, match.end) != null) {
        if (!_stops.contains(before)) output.write('…');
      } else if (before != '\n' && !_stops.contains(text[match.end])) {
        output.write(_stops.contains(before) ? ' ' : ', ');
      }
    }
    output.write(text.substring(at));
    final prose = output.toString();
    if (!partial && prose != text) {
      changes.add('Normalized em dashes in Figure prose.');
    }
    return prose;
  }

  // A provider can deliver several chunks per frame, and each preview pass
  // rescans the whole reply. The private-channel hold, prose normalization and
  // reply rules are functions of the text received so far, so running them at
  // most once per frame shows the same prefixes and reaches the same reply.
  void appendToken(String text, int elapsedMs) {
    if (_previewFailure case final error?) throw error;
    firstChunkMs ??= elapsedMs;
    if (textChunks++ > 0) {
      bytesAfterFirstChunk += utf8Length(text);
      longestGapMs = max(longestGapMs ?? 0, elapsedMs - _receivedMs);
    }
    (_streamText ??= StringBuffer()).write(text);
    _receivedMs = elapsedMs;
    _publishing ??= Timer(const Duration(milliseconds: 16), _publish);
  }

  void _publish() {
    _publishing = null;
    final buffer = _streamText;
    if (buffer == null) return;
    try {
      final formatted = _formatReply(
        streamingText(buffer.toString()),
        partial: true,
      );
      final shown = _filter?.consume(formatted) ?? formatted;
      _preview = shown.isEmpty ? null : shown;
      if (firstTextMs == null && _preview != null) firstTextMs = _receivedMs;
    } on FormatException catch (error) {
      // Timer callbacks run outside the request future. Propagate a bad
      // revision or an expansion limit to the next read or completion.
      _previewFailure = error;
      return;
    }
    notifyListeners();
  }

  void _endStream() {
    _publishing?.cancel();
    _publishing = null;
    _streamText = null;
    if (visible != null) _preview = null;
    _filter = null;
  }

  void completeContent(String content, int elapsedMs) {
    _publishing?.cancel();
    _publishing = null;
    if (_previewFailure case final error?) throw error;
    final prose = visibleContent(content, this);
    visible = _filter?.consume(prose, complete: true) ?? prose;
    if (_filter?.changed ?? false) changes.add('Applied Figure reply rules.');
    _originalReplyText = visible == content;
    firstTextMs ??= elapsedMs;
    notifyListeners();
  }

  Future<void> _receive(
    HttpClientResponse http,
    ProviderProtocol protocol,
    Stopwatch wire,
    Stopwatch watch,
    String Function(String) redact,
  ) async {
    headersMs = wire.elapsedMilliseconds;
    status = http.statusCode;
    var bytes = 0;
    final raw = StringBuffer();
    var invalidEncoding = false;
    late final String wireText;
    final sse =
        http.headers.contentType?.mimeType == 'text/event-stream' &&
        http.statusCode == 200;
    eventStream = http.statusCode == 200 ? sse : null;
    var stopped = false;
    String? completedText;
    // One event can carry usage or a finish reason without any prose. Merge its
    // metadata independently so an empty terminal event cannot erase earlier
    // text deltas.
    void accept(NativeReply reply) {
      model = reply.model ?? model;
      finish = reply.finish ?? finish;
      provider = reply.provider ?? provider;
      if (reply.usage case final counts?) {
        // Messages reports input and output usage in different events.
        usage = protocol == ProviderProtocol.anthropic
            ? {...?usage, ...counts}
            : counts;
      }
      stopped |= reply.stopped;
      if (!sse || reply.authoritative) {
        completedText = reply.text;
      } else if (reply.text.isNotEmpty) {
        appendToken(reply.text, watch.elapsedMilliseconds);
      }
    }

    // Decode UTF-8 once, preserving the exact text (including SSE framing)
    // for Last Request. Bound bytes before either buffering or decoding.
    final incoming = http
        .timeout(_receiveTimeout)
        .map((part) {
          bytes += part.length;
          if (bytes > replyByteLimit) {
            throw const HttpException('Provider response exceeds 16 MiB.');
          }
          return part;
        })
        .transform(utf8.decoder)
        .handleError((Object e) {
          invalidEncoding = true;
          throw e;
        }, test: (e) => e is FormatException)
        .map((text) {
          raw.write(text);
          return text;
        });
    try {
      if (sse) {
        final events = incoming.transform(const LineSplitter());
        await for (final line in events) {
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data == '[DONE]' || data.isEmpty) continue;
          accept(protocol.streamEvent(jsonDecode(data) as Map));
        }
      } else {
        await incoming.drain<void>();
      }
    } finally {
      bodyBytes = bytes;
      receiveMs = wire.elapsedMilliseconds;
      // The wire receipt redacts credentials. Decode the original payload
      // for inference so that redaction never alters the completion.
      wireText = raw.toString();
      response = invalidEncoding
          ? '[response had invalid UTF-8]'
          : redact(wireText);
      if (invalidEncoding) {
        changes.add('Invalid UTF-8 response omitted from diagnostics.');
      }
    }
    // Responses supplies an authoritative final object even without text deltas.
    if (!sse) {
      if (http.statusCode < 200 || http.statusCode >= 300) {
        throw HttpException(
          'HTTP ${http.statusCode}. See Last Request for the provider response.',
        );
      }
      final result = jsonDecode(wireText);
      if (result is! Map<String, dynamic>) {
        throw const FormatException('Expected a completion object.');
      }
      accept(protocol.read(result));
    }
    // A complete Chat Completions body may omit its finish reason. A stream
    // must report one, and Anthropic must also deliver message_stop.
    if (sse
        ? finish != protocol.complete ||
              protocol == ProviderProtocol.anthropic && !stopped
        : finish != protocol.complete &&
              (protocol != ProviderProtocol.chat || finish != null)) {
      // A reasoning model can spend the entire budget before its first word.
      // Say so: the bare finish reason reads like a provider fault.
      final wrote = (completedText ?? _streamText?.toString() ?? '')
          .trim()
          .isNotEmpty;
      throw StateError(
        !wrote && const {'length', 'max_tokens', 'MAX_TOKENS'}.contains(finish)
            ? 'The model used its whole output budget before writing any reply. Reasoning counts against that budget. Lower the reasoning effort or raise the output budget in this model’s settings. See Last Request.'
            : 'The reply ended with ${finish ?? "no finish reason"}. See Last Request.',
      );
    }
    completeContent(
      completedText ?? _streamText?.toString() ?? '',
      watch.elapsedMilliseconds,
    );
  }

  int? firstTextMs, queueMs;
  int? status, elapsed, preparationMs, connectionMs, headersMs, receiveMs;
  Map<String, dynamic>? usage;
  final List<String> changes = [];
  final List<Memory> retrieved;
  final String? recollection;
  Inference(
    this.operation,
    this.figure,
    this.providerId,
    this.endpoint,
    this.request,
    this.retrieved,
    this.recollection, [
    this._filter,
  ]);

  // Keep the provider accounting alongside the amount of reply text delivered.
  Future<void> recordStats(Vault vault, String outcome) async {
    final u = usage ?? const <String, dynamic>{};
    int? tokens(dynamic n) => n is int && n >= 0 ? n : null;
    int? nested(String key, String member) =>
        u[key] is Map ? tokens(u[key][member]) : null;
    final cacheRead =
        tokens(u['cache_read_input_tokens'] ?? u['cachedContentTokenCount']) ??
        nested('prompt_tokens_details', 'cached_tokens') ??
        nested('input_tokens_details', 'cached_tokens');
    final cacheWrite = tokens(u['cache_creation_input_tokens']);
    final input = tokens(
      u['prompt_tokens'] ?? u['input_tokens'] ?? u['promptTokenCount'],
    );
    final reasoning =
        tokens(u['thoughtsTokenCount']) ??
        nested('completion_tokens_details', 'reasoning_tokens') ??
        nested('output_tokens_details', 'reasoning_tokens');
    final candidates = tokens(u['candidatesTokenCount']);
    final reported =
        tokens(u['completion_tokens'] ?? u['output_tokens']) ??
        (candidates == null ? null : candidates + (reasoning ?? 0));
    final visibleBytes = visible == null ? null : utf8Length(visible!);
    // A completion count can include private reasoning. Trust a separated
    // text count only when the provider's prose survived filtering unchanged.
    final separated =
        candidates ??
        (reported != null && reasoning != null && reasoning <= reported
            ? reported - reasoning
            : null);
    final knownReadable = _originalReplyText ? separated : null;
    final readable =
        outcome == 'Completed' &&
            operation == 'Conversation' &&
            visibleBytes != null &&
            turnUs! > 0
        ? knownReadable ?? (visibleBytes / 3).ceil()
        : null;
    final estimated = readable != null && knownReadable == null;
    final rate = readable == null ? null : readable * 60000000 / turnUs!;
    String? ms(int? value) => value == null ? null : '$value ms';
    final fields = <String, Object?>{
      'Last finished request': {
        'Started (UTC)': started.toUtc().toIso8601String(),
        'Operation': operation,
        'Outcome': outcome,
        ...stats,
        'Finish reason': finish,
        'HTTP status': status,
        'Delivery': eventStream == null
            ? null
            : eventStream!
            ? 'Event stream'
            : 'Buffered',
      },
      'Client timing': {
        'Turn time': ms((turnUs! / 1000).round()),
        'First readable text': ms(
          firstTextMs == null ? null : beforeWatchMs! + firstTextMs!,
        ),
        'Preparation': ms(preparationMs),
        'Account queue': ms(queueMs),
        'Connection setup': ms(connectionMs),
        'Dispatch to headers': ms(headersMs),
        'Dispatch to last byte': ms(receiveMs),
      },
      'Stream & payload': {
        'Text chunks': eventStream == true ? textChunks : null,
        'First to last text chunk': textChunks >= 2
            ? ms(_receivedMs - firstChunkMs!)
            : null,
        'Longest text gap': ms(longestGapMs),
        'Text stream pace': firstChunkMs != null && _receivedMs > firstChunkMs!
            ? '${(bytesAfterFirstChunk * 1000 / (_receivedMs - firstChunkMs!)).round()} B/s'
            : null,
        'Request body': requestBytes == null ? null : '$requestBytes B',
        'Response body': bodyBytes == null ? null : '$bodyBytes B',
        'Readable text': visibleBytes == null ? null : '$visibleBytes B',
      },
      'Token accounting': {
        'Input tokens': input == null
            ? null
            : input +
                  (u.containsKey('cache_read_input_tokens') ||
                          u.containsKey('cache_creation_input_tokens')
                      ? (cacheRead ?? 0) + (cacheWrite ?? 0)
                      : 0),
        'Provider output tokens': reported,
        'Readable reply tokens': estimated ? '≈ $readable' : readable,
        'Reasoning tokens': reasoning,
        'Cache read tokens': cacheRead,
        'Cache write tokens': cacheWrite,
        'Reply throughput': rate == null
            ? null
            : '${estimated ? '≈ ' : ''}${rate.toStringAsFixed(1)} tok/min',
      },
    };
    try {
      await saveRequestStats(
        vault.db,
        providerId,
        outcome,
        readable,
        turnUs!,
        estimated,
        fields,
      );
    } catch (e) {
      // A diagnostics write must never discard a delivered reply.
      changes.add('Could not save Enthusiast stats: $e');
    }
  }
}

const _stops = '.,;:!?…';
final _replyDash = RegExp(
  r'(`+)[\s\S]*?(?:\1(?!`)|$)|[ \t]*—(?:[ \t]*—)*[ \t]*',
);
final _endOfPhrase = RegExp(r'''$|[\r\n”’"')\]}]|\*{1,2}(?=\s|$)''');
final _openDashEnd = RegExp(r'\*{0,2}$');
final _leadingReasoning = RegExp(
  r'^\s*<think>[\s\S]*?</think>\s*',
  caseSensitive: false,
);
// Private channels a provider can mix into a reply. The final parser and the
// streaming hold below recognize the same tags, appendices and labels.
const _tags = 'think|analysis|reasoning|tool_call|tool_response';
const _appendices = 'state|metadata|memory|reasoning';
const _labels = 'keep|let go|affect|relationship_state|memory_op';

// Only model content is eligible to become a message. Other provider fields stay in evidence.
String visibleContent(String content, Inference evidence) {
  var body = content;
  final think = _leadingReasoning.firstMatch(body);
  if (think != null) {
    body = body.substring(think.end);
    evidence.changes.add('Separated leading provider reasoning block.');
  }
  RegExp heading(String names) => RegExp(
    r'^##\s+(?:'
    '$names'
    r')\s*$',
    caseSensitive: false,
    multiLine: true,
  );
  final thought = heading('thought').firstMatch(body);
  if (thought != null) {
    body = body.substring(0, thought.start);
    evidence.changes.add('Omitted a private thought appendix.');
  }
  final appendix = heading(_appendices).firstMatch(body);
  if (appendix != null) {
    body = body.substring(0, appendix.start);
    evidence.changes.add('Separated a marked private appendix.');
  }
  if (RegExp(
    '</?(?:$_tags)>|'
    r'<\|(?:im_start|channel|analysis|end)\|>|^\s*(?:##\s+'
    '(?:$_appendices)|(?:$_labels):'
    r'\s)',
    caseSensitive: false,
    multiLine: true,
  ).hasMatch(body)) {
    throw const FormatException(
      'The response mixes a private channel with dialogue. Inspect the raw response or regenerate.',
    );
  }
  final visible = body.trim();
  if (visible.isEmpty) {
    // A reasoning model can finish its turn without leaving its reasoning.
    // Say so: the reply is not hidden anywhere Keep could show it.
    final details = evidence.usage?['completion_tokens_details'];
    final reasoned =
        details is Map &&
        details['reasoning_tokens'] is int &&
        details['reasoning_tokens'] > 0;
    throw FormatException(
      reasoned
          ? 'The model reasoned and then ended without writing a reply. Regenerate. See Last Request.'
          : 'The provider returned no visible dialogue.',
    );
  }
  if (body != visible) evidence.changes.add('Trimmed outer whitespace.');
  return evidence._formatReply(visible);
}

// A provider marker can span several SSE events. Withhold its possible prefix
// during streaming so private text cannot flash before final parsing.
final _streamBoundary = RegExp(
  '</?(?:$_tags)|'
  r'<\||^\s*(?:##\s+'
  '(?:thought|$_appendices)|(?:$_labels):)',
  caseSensitive: false,
  multiLine: true,
);
final _unfinishedHeading = RegExp(
  // The completed heading accepts whitespace across lines. Hold a partial
  // header across those same lines so a later chunk cannot make it private
  // after it has already reached the reply.
  r'^[ \t]*#{1,2}(?:\s+([a-z]+)?)?[ \t]*(?![\s\S])',
  caseSensitive: false,
  multiLine: true,
);
final _headingMarkers = 'thought|$_appendices'.split('|');
final _labelMarkers = [for (final l in _labels.split('|')) '$l:'];
final _tagMarkers = [
  for (final t in _tags.split('|')) ...['<$t', '</$t'],
  '<|',
];

String streamingText(String text) {
  final visible = text.replaceFirst(_leadingReasoning, '');
  bool open(int at, List<String> markers) {
    final rest = visible.substring(at).trimLeft().toLowerCase();
    return markers.any((m) => m.startsWith(rest));
  }

  final heading = _unfinishedHeading.firstMatch(visible);
  final line = visible.lastIndexOf('\n') + 1, angle = visible.lastIndexOf('<');
  final end =
      _streamBoundary.firstMatch(visible)?.start ??
      (heading != null &&
              _headingMarkers.any(
                (n) => n.startsWith(heading[1]?.toLowerCase() ?? ''),
              )
          ? heading.start
          : open(line, _labelMarkers)
          ? line
          : angle >= 0 && open(angle, _tagMarkers)
          ? angle
          : visible.length);
  return visible.substring(0, end).trim();
}

final Future<String> writingDevice = () async {
  const key = 'keep.reconstruction.writing-device';
  final saved = await secure.read(key: key);
  if (saved != null) return saved;
  final id = randomId();
  await secure.write(key: key, value: id);
  return id;
}();

/// Each cancellable operation owns its connection from admission through the
/// final response byte. Cancellation before admission is remembered as well.
class _Flight {
  HttpClient? client;
  bool cancelled = false;
  String stopNote = 'Stopped before the response finished.';
  final _stopped = Completer<Never>()..future.ignore();
  final Priority _priority;
  _Flight([this._priority = Priority.maintenance]);
  Priority get priority => _priority;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    _stopped.completeError(StateError('Request cancelled.'));
    client?.close(force: true);
  }

  void check() {
    if (cancelled) throw StateError('Request cancelled.');
  }

  /// A wait the owner can leave with Stop. Closing the connection ends a
  /// request that is already on the wire. The forecast, a recollection and the
  /// account queue have no connection of this flight's to close, so the turn
  /// stops waiting for them and their own work finishes without it.
  Future<T> until<T>(Future<T> work) => Future.any([work, _stopped.future]);
}

class PendingReply extends _Flight {
  final id = randomId();
  final String? replacedId;
  String? parent, expectedHead;
  Inference? inference;

  PendingReply(String? head, Message? regenerate)
    : expectedHead = head,
      replacedId = regenerate?.id,
      parent = regenerate == null ? head : regenerate.parent,
      super(Priority.reply);
}

/// One recollection per Figure at a time. Started after a reply it is upkeep:
/// it waits behind the owner's requests and gives its slot to one that would
/// otherwise wait for it. Once a turn cannot fit its request without the
/// note, the same recollection is part of that turn and runs to its end.
class _Recall extends _Flight {
  late final Future<void> done;
  bool required;
  _Recall(this.required);
  @override
  Priority get priority => required ? Priority.reply : Priority.maintenance;

  void giveWay() {
    if (required) return;
    stopNote =
        'Set aside so a reply could start. Keep writes it after a later reply.';
    cancel();
  }
}

/// Why upkeep for a Figure is sitting out the next [skip] replies.
typedef _RecallHold = ({
  String conditions,
  int failures,
  int interruptions,
  int skip,
});

HttpClient _modelClient() =>
    privateClient(allowLocalModels: true)
      ..connectionTimeout = const Duration(seconds: 20);

// CONVERSATION OWNERSHIP: one session per open vault, not per visible Figure.
// Kotlin's Room/TurnPipeline split rebuilt inspector state on room changes;
// Keep instead owns evidence, flights and background work here (DISPOSITION.md).
// UI selection is not operation ownership: another Figure can open while a reply
// is running. Moving these maps into a room widget would lose cancellation,
// receipts and outstanding writes when navigation or the active branch changes.
class Conversation extends ChangeNotifier {
  final Vault vault;
  final List<Inference> evidence = [];
  final pendingReplies = <String, PendingReply>{};
  // The room rebuilds on structural changes only. Token arrivals notify the
  // reply widget through its Inference; a full-room rebuild per token repeats
  // navigation, composer and portrait work that cannot change mid-reply.
  final structural = ChangeNotifier();
  void _structural() {
    structural.notifyListeners();
    notifyListeners();
  }

  final _replyShuffles = <String, ({String source, ReplyShuffle shuffle})>{};
  final _idleClients = <HttpClient>[];
  void cancelTurn(String figure) => pendingReplies[figure]?.cancel();

  final _compacting = <String, _Recall>{};
  final _recallHolds = <String, _RecallHold>{};
  // Notes written per Figure this session. A turn reads its context before
  // it waits on the provider, so a note can land while its reply is in flight.
  final _notes = <String, int>{};
  final _reflections = <String, _Flight>{};
  Iterable<String> get writingDiary => _reflections.keys;
  final _running = <Future<void>>{};
  Conversation(this.vault);

  // The same lifetime covers a turn's preparation, network operation and
  // persistence. A profile switch also waits for nested background work.
  Future<T> drained<T>(Future<T> Function() work) {
    final done = Completer<void>();
    _running.add(done.future);
    return Future.sync(work).whenComplete(() {
      _running.remove(done.future);
      done.complete();
    });
  }

  Future<void> finish() async {
    while (_running.isNotEmpty) {
      await Future.wait(_running);
    }
    for (final client in _idleClients) {
      client.close();
    }
    _idleClients.clear();
  }

  // The Actor settings and input limit a recollection ran under. A hold
  // lasts only while they stay the same, since a different model, budget or
  // context is a different request.
  String _recallConditions(Figure f, int limit) =>
      '${jsonEncode(f.route.fields)} $limit';

  // Upkeep after a saved reply. Each attempt is a paid request, so one that
  // failed sits out 1, 3, 7 and then 15 replies. One that gave way to a reply
  // starts again after the next reply, then sits out one more reply each
  // time it gives way again, three at most. A reply that cannot fit without
  // the note asks for it directly and ignores the hold, so upkeep that keeps
  // giving way still gets done before the context overflows.
  void _recallAfterReply(
    Figure f,
    ContextSlice slice,
    int size,
    int limit,
    Map<String, String> documents,
  ) {
    final hold = _recallHolds[f.id];
    if (hold != null &&
        hold.skip > 0 &&
        hold.conditions == _recallConditions(f, limit)) {
      _recallHolds[f.id] = (
        conditions: hold.conditions,
        failures: hold.failures,
        interruptions: hold.interruptions,
        skip: hold.skip - 1,
      );
      return;
    }
    // Each compacted span refers only to immutable source messages.
    // Its model failure stays in the session inspector.
    unawaited(
      _recall(
        f,
        slice,
        size,
        limit,
        documents,
        required: false,
      ).catchError((Object _) {}),
    );
  }

  Future<void> _recall(
    Figure f,
    ContextSlice slice,
    int total,
    int limit,
    Map<String, String> documents, {
    required bool required,
  }) {
    final running = _compacting[f.id];
    if (running != null) {
      if (!running.cancelled) {
        if (required) running.required = true;
        return running.done;
      }
      // It gave way a moment ago and is still letting go of its slot. Upkeep
      // has nothing to add. A reply that needs the note starts a new one.
      if (!required) return Future.value();
      return running.done
          .catchError((Object _) {})
          .then(
            (_) => _recall(f, slice, total, limit, documents, required: true),
          );
    }
    final recall = _compacting[f.id] = _Recall(required);
    final earlier = evidence.lastOrNull;
    return recall.done =
        drained(() async {
          try {
            final target = min(8192, limit ~/ 2);
            // Include only complete exchanges. Leave at least the last two intact.
            var cut = 0, remaining = total, sourceTokens = 0;
            for (var i = 0; i < slice.recent.length - 3; i++) {
              final m = slice.recent[i];
              final size = textTokens(contextText(m, documents));
              if (sourceTokens + size > limit - 500) break;
              sourceTokens += size;
              remaining -= size;
              if (m.role == 'assistant') {
                cut = i + 1;
                if (remaining + 700 <= target) break;
              }
            }
            if (cut == 0) {
              throw StateError(
                'The recent exchanges and Figure instructions exceed this model’s input budget.',
              );
            }
            final source = slice.recent.take(cut).toList();
            final noteLimit = min(
              2000,
              (f.route.capacity - f.route.budget) ~/ 6,
            );
            final result = await infer(
              f,
              'Recollection',
              _sourcePrompt(
                // The note is read back to the Actor as its own memory. Without
                // the pronouns the model guessed them from the name it is given.
                'You are ${f.name}. Recall what happened with ${f.partner} in up to ${min(300, noteLimit ~/ 3)} words. ${f.pronouns.isEmpty ? '' : '${f.partner} uses ${f.pronouns} pronouns. '}Preserve who did what, what each of you promised or imagined, the physical details that mattered, and what is unresolved.',
                attributedText(f, source, documents: documents),
              ),
              maxOutput: min(f.route.budget, noteLimit + 512),
            );
            if (textTokens(result.visible!) > noteLimit) {
              result.error =
                  'The recollection exceeded its space in the next request. The original exchanges remain active.';
              throw StateError(result.error!);
            }
            await vault.db.execute(
              'INSERT INTO recollections(figure,first,last,body,basis) VALUES(?,?,?,?,?) ON CONFLICT(figure,first,last) DO UPDATE SET body=excluded.body,basis=excluded.basis',
              [
                f.id,
                source.first.id,
                source.last.id,
                result.visible,
                recollectionBasis(source),
              ],
            );
            _recallHolds.remove(f.id);
            _notes[f.id] = (_notes[f.id] ?? 0) + 1;
          } catch (_) {
            final conditions = _recallConditions(f, limit);
            final held = _recallHolds[f.id];
            final before = held?.conditions == conditions ? held : null;
            final gaveWay = recall.cancelled;
            final failures = (before?.failures ?? 0) + (gaveWay ? 0 : 1);
            final interruptions = gaveWay
                ? (before?.interruptions ?? 0) + 1
                : 0;
            final skip = gaveWay
                ? min(interruptions - 1, 3)
                : min((1 << failures) - 1, 15);
            _recallHolds[f.id] = (
              conditions: conditions,
              failures: failures,
              interruptions: interruptions,
              skip: skip,
            );
            // Only this attempt's own request. A failure before the request
            // was built leaves no record to annotate.
            final record = evidence
                .skip(earlier == null ? 0 : evidence.indexOf(earlier) + 1)
                .where((r) => r.operation == 'Recollection' && r.figure == f.id)
                .lastOrNull;
            if (!gaveWay && record?.error != null) {
              record!.saved =
                  'No recollection was saved. Keep tries again after $skip more ${skip == 1 ? 'reply' : 'replies'}, or when a reply cannot fit without it.';
            }
            rethrow;
          }
        }).whenComplete(() {
          _compacting.remove(f.id);
          _structural();
        });
  }

  Future<void>? _away;
  final _retryAfter = <String, DateTime>{};
  void _reflectionChanged() => notifyListeners();

  // Only the current, included reply in a locally opted-in room can own a pip.
  // Watch this same projection in the UI and recheck it across provider waits.
  static const wanderingState = '''
    SELECT f.id AS figure, m.id AS head, coalesce(w.slot,0) AS slot, w.body
    FROM figures f JOIN messages m ON m.id=f.head AND m.figure=f.id
    LEFT JOIN wandering w ON w.figure=f.id AND w.head=m.id
    WHERE m.id=? AND m.role='assistant'
      AND EXISTS(SELECT 1 FROM preferences WHERE key='room.option.prepareWandering' AND value='on')
      AND NOT EXISTS(SELECT 1 FROM omissions WHERE id IN (m.id,m.parent))
      AND NOT EXISTS(SELECT 1 FROM messages WHERE figure=f.id AND created>m.created)
    ''';
  final _preparingThoughts = <(String, int), Future<void>>{};

  Future<void> prepareWanderingThought(
    Figure f,
    String head,
    int slot,
    int elapsedHours,
    bool Function() isDue,
  ) => _preparingThoughts.putIfAbsent(
    (head, slot),
    () =>
        drained(() async {
          const eligible =
              'SELECT figure,head FROM ($wanderingState) WHERE slot<?';
          final args = [head, slot];
          if (!isDue() || await vault.db.getOptional(eligible, args) == null) {
            return;
          }
          final history = await vault.history(f.id, head);
          final included = await includedHistory(vault, f.id, history);
          final slice = await activeContext(vault, f, history, included);
          if (slice.recent.lastOrNull?.id != head) return;
          final recent = slice.recent.reversed.take(6).toList().reversed;
          final answer = await infer(
            f,
            'Wandering thought',
            _sourcePrompt(
              [
                figureIdentity(f, actor: false),
                section('Wandering thought voice', f.thoughtVoice),
                section(
                  'Task',
                  'It has been about $elapsedHours hours since this exchange. In one or two sentences, give one passing thought in your own voice about a detail that stayed with you. Time away from the chat tells you nothing about where either person went.',
                ),
              ].where((s) => s.isNotEmpty).join('\n\n'),
              attributedText(f, recent, separator: '\n'),
            ),
            beforeDispatch: () async {
              if (!isDue() ||
                  await vault.db.getOptional(eligible, args) == null) {
                throw StateError('This wandering thought is no longer due.');
              }
            },
          );
          await vault.db.execute(
            '''INSERT INTO wandering(figure,head,slot,body)
         SELECT figure,head,?,? FROM ($eligible) WHERE true
         ON CONFLICT(figure) DO UPDATE SET head=excluded.head,slot=excluded.slot,body=excluded.body''',
            [slot, answer.visible!, ...args],
          );
        }).whenComplete(() {
          _preparingThoughts.remove((head, slot));
        }),
  );

  Future<void> saveWanderingThought(String head, int slot) => drained(() async {
    await vault.db.execute(
      '''INSERT OR IGNORE INTO memories(id,figure,kind,body,pinned,sources)
         SELECT ? || (SELECT device FROM sync_meta WHERE id=1),figure,'Figure interpretation',body,0,?
         FROM ($wanderingState) WHERE slot=? AND body IS NOT NULL''',
      [
        'wandering-$head-$slot-',
        jsonEncode([head]),
        head,
        slot,
      ],
    );
  });

  void forgetEvidence() {
    evidence.clear();
    _structural();
  }

  // Last Request is a session inspector, not an archive. Bound the retained
  // wire bodies so a long session cannot accumulate hundreds of full prompts
  // and responses. A count alone is not a bound: a raw stream repeats provider
  // metadata on every token and a request can carry an image, so the text is
  // also capped. A record still shown as a pending reply keeps its place;
  // eviction only drops finished records from the front.
  static const evidenceLimit = 40, evidenceCodeUnits = 16 << 20;
  void _trimEvidence() {
    int size(Inference r) => r.request.length + (r.response?.length ?? 0);
    var total = evidence.fold(0, (n, e) => n + size(e));
    // Keep the latest operation and active replies. Finishing an overlapping
    // response can change the byte total without a new request.
    while (evidence.length > 1 &&
        (evidence.length > evidenceLimit || total > evidenceCodeUnits)) {
      final oldest = evidence
          .where(
            (r) =>
                r != evidence.last &&
                r.elapsed != null &&
                !pendingReplies.values.any((p) => identical(p.inference, r)),
          )
          .firstOrNull;
      if (oldest == null) break;
      total -= size(oldest);
      evidence.remove(oldest);
    }
  }

  // A normal turn is intentionally a sequence of independent commitments:
  // 1. Durable owner message and attachments (including when no model works).
  // 2. Select one branch, fit its sources, and send the exact assembled request.
  // 3. Save the completion to that branch; move the cursor only if still current.
  // Do not make this a transaction spanning inference: the remote call is slow,
  // nontransactional and may fail after the provider has processed the input.
  // Holding SQLite's writer over that call would block sync, draft saves and
  // branch changes; rolling back on HTTP failure would also destroy retry input.
  Future<void> send(
    Figure selected, {
    String? text,
    Message? revise,
    Message? regenerate,
    String? direction,
    List<TurnFile> files = const [],
    void Function()? onUserSaved,
    Future<void> Function()? onSettled,
  }) => drained(() async {
    final figureId = selected.id;
    if (pendingReplies.containsKey(figureId)) {
      throw StateError('A reply is already in progress.');
    }
    final pending = PendingReply(selected.head, regenerate);
    if (text != null) pending.parent = null;
    pendingReplies[figureId] = pending;
    final preparation = Stopwatch()..start();
    _structural();
    try {
      // The forecast is a network read independent of the transcript. Start it
      // with the turn so it overlaps local preparation. ignore() only keeps an
      // early-ending turn from reporting it unhandled; the await below still
      // receives its result or failure.
      final forecast = Weather.conditions(vault, figureId)..ignore();
      final f = await vault.figure(figureId);
      final rules = ReplyRules(f.replyRules);
      if (_replyShuffles[f.id]?.source != f.replyRules) {
        _replyShuffles.remove(f.id);
      }
      final filter = rules.isEmpty
          ? null
          : ReplyFilter(rules, _replyShuffles[f.id]?.shuffle);
      final language = await savedReplyLanguage(vault);
      final birthday = f.shareBirthday ? await vault.declaredBirthday() : null;
      final head = f.head;
      if (regenerate == null) {
        pending.expectedHead = head;
        if (text == null) pending.parent = head;
      }
      var supplied = files;
      // A retake or retry has no new file picker selection. Replay the bytes
      // committed with its parent, including when the original file has moved.
      if (text == null && pending.parent != null) {
        supplied = await messageFiles(vault.db, pending.parent!);
      } else if (revise != null && files.isEmpty) {
        supplied = await messageFiles(vault.db, revise.id);
      }
      final image = supplied.where((a) => a.image).firstOrNull;
      if (text != null) {
        if (text.trim().isEmpty && image == null) {
          throw const FormatException('Enter a message.');
        }
        if (revise == null &&
            head != null &&
            (await vault.db.get('SELECT role FROM messages WHERE id=?', [
                  head,
                ]))['role'] ==
                'user') {
          throw StateError('Retry or revise the unanswered message.');
        }
        checkTurnFiles(supplied);
        // The owner's turn is durable before any provider requirement. An
        // unconfigured model must not discard the typed message.
        final saved = await vault.append(
          f.id,
          revise == null ? head : revise.parent,
          head,
          'user',
          text.trim(),
          files: supplied,
          directed: revise?.directed ?? selected.directing,
        );
        pending.parent = pending.expectedHead = saved;
        onUserSaved?.call();
      }
      final account = await ProviderAccount.forRoute(f.route);
      if (image != null && !f.route.acceptsImages) {
        throw StateError(
          'Choose an image-capable model or enable image input in the Actor model settings.',
        );
      }
      final parent = pending.parent;
      final history = await vault.history(f.id, parent);
      if (history.isEmpty || history.last.role != 'user') {
        throw StateError('Select a user message to answer.');
      }
      // Rank memories and compact the same eligible branch for this request.
      final notes = _notes[f.id];
      final included = await includedHistory(vault, f.id, history);
      var slice = await activeContext(vault, f, history, included);
      if (slice.recent.lastOrNull?.id != parent) {
        throw StateError(
          'This turn was excluded from future replies. Choose an included message to answer.',
        );
      }
      final ranked = await actorMaterial(vault, f, included);
      // Weather can be unavailable while conversation is online.
      final weather = await pending.until(
        forecast.catchError((_) => null, test: (e) => e is Exception),
      );
      final documents = await vault.attachmentContextFor(f, slice.recent);
      List<Map<String, String>> assemble(
        List<Memory> chosen, [
        ContextSlice? context,
      ]) => conversationMessages(
        f,
        chosen,
        context ?? slice,
        weather: weather,
        direction: direction,
        documents: documents,
        replyLanguage: language,
        birthday: birthday,
      );
      final limit = account.capacity(f.route) - f.route.budget;
      final minimum = estimateTokens(
        assemble(const [], (recent: [history.last], recalled: null)),
      );
      if (minimum > limit) {
        throw StateError(
          'Identity, current input and applicable lore need about $minimum input tokens. The Actor model has $limit after reserving output. Increase context or reduce output by at least ${minimum - limit} tokens.',
        );
      }
      // Leave room for the actual exchange after reserving the model's output.
      // Long optional passages are skipped individually, so a smaller later
      // diary impression can still reach the Actor.
      final memories = withinBudget(
        ranked,
        min(limit - minimum, limit ~/ 4),
        (m) => textTokens('${m.kind}: ${m.body}') + 8,
      );
      late List<Map<String, String>> messages;
      int measure() => estimateTokens(messages = assemble(memories));
      var size = measure();
      while (size > limit && memories.isNotEmpty) {
        memories.removeLast();
        size = measure();
      }
      while (size > limit) {
        // This reply cannot be asked for until the note exists, so the
        // recollection is part of the turn, not upkeep.
        await pending.until(
          _recall(f, slice, size, limit, documents, required: true),
        );
        slice = await activeContext(
          vault,
          f,
          history,
          await includedHistory(vault, f.id, history),
        );
        final reduced = measure();
        if (reduced >= size) {
          throw StateError(
            'Recollection could not fit the remaining input. Review the Figure and completion budget.',
          );
        }
        size = reduced;
      }
      final response = await infer(
        f,
        'Conversation',
        messages,
        memories: memories,
        recollection: slice.recalled,
        preparation: preparation,
        inputTokens: size,
        image: image,
        account: account,
        filter: filter,
        // An account queue may outlive the owner's sharing decision. Recheck
        // before disclosure to the provider when this request carries a date.
        beforeDispatch: birthday == null
            ? null
            : () async {
                if (!(await vault.figure(f.id)).shareBirthday ||
                    await vault.declaredBirthday() != birthday) {
                  throw StateError(
                    'Birthday sharing changed. Retry the reply.',
                  );
                }
              },
      );
      // Stop, Unsay or an erase ended this turn while the reply was in flight.
      // The owner asked for that, and after Unsay or an erase the reply has
      // no message to belong to.
      if (pending.cancelled) {
        response.saved =
            'The turn was stopped or withdrawn during inference. The reply was not saved.';
        return;
      }
      try {
        if (!await vault.saveReply(
          f.id,
          parent!,
          pending.expectedHead,
          response.visible!,
          id: pending.id,
        )) {
          response.saved =
              'The active conversation moved during inference. The reply is saved on its original branch in History.';
        }
        if (filter != null) {
          _replyShuffles[f.id] = (
            source: f.replyRules,
            shuffle: filter.shuffle,
          );
        }
        // A note that landed during this turn already shortened the next
        // request. This turn's own size no longer says upkeep is due.
        if (size >= min(12288, limit * 3 ~/ 4) &&
            slice.recent.length >= 5 &&
            _notes[f.id] == notes) {
          _recallAfterReply(f, slice, size, limit, documents);
        }
      } catch (e) {
        response.error = 'Reply received. Saving failed. $e';
        rethrow;
      }
    } catch (_) {
      // Stop closes the connection, and withdrawing also deletes the parent
      // message, so the turn fails wherever it is. That failure is the
      // requested outcome, not an error for the room to show.
      if (pending.cancelled) return;
      rethrow;
    } finally {
      try {
        try {
          // The saved branch must be available to the room before the turn
          // is complete. The same monotonic clock spans prep, queue and stalls.
          await onSettled?.call();
        } finally {
          final record = pending.inference;
          if (record != null && record.turnUs != null) {
            record.turnUs = preparation.elapsedMicroseconds;
            await record.recordStats(
              vault,
              pending.cancelled
                  ? 'Cancelled'
                  : record.error == null
                  ? 'Completed'
                  : 'Failed',
            );
          }
        }
      } finally {
        pendingReplies.remove(figureId);
        _trimEvidence();
        _structural();
      }
    }
  });

  // Both inference roles enter the same account scheduler. Sharing the account
  // limit preserves the provider contract even when two Figures and the daily
  // writer target different models on one account.
  // Transport is deliberately common to every paid model operation. The caller
  // owns the purpose, model selection and domain commit; this method owns encoding,
  // account admission, the actual HTTP lifecycle and diagnostic evidence.
  // Do not take the visible reply from a second completion or rebuild Last Request
  // from prompt objects: provider encoders alter the wire representation, and
  // evidence of what was sent is different from what was displayed or saved.
  // Conversation accounting waits for saveReply; other operations record their
  // transport outcome here, with later domain failures reported separately.
  Future<Inference> infer(
    Figure f,
    String operation,
    List<Map<String, String>> messages, {
    List<Memory> memories = const [],
    String? recollection,
    Stopwatch? preparation,
    int? inputTokens,
    int? sourceBoundary,
    int? maxOutput,
    TurnFile? image,
    ProviderAccount? account,
    ModelSettings? selected,
    Future<void> Function()? beforeDispatch,
    ReplyFilter? filter,
  }) => drained(() async {
    final route = selected ?? f.route;
    final connection = account ?? await ProviderAccount.forRoute(route);
    final config = connection.config;
    final streaming = operation == 'Conversation';
    final flight =
        switch (operation) {
          'Conversation' => pendingReplies[f.id],
          'Daily reflection' => _reflections[f.id],
          'Recollection' => _compacting[f.id],
          _ => null,
        } ??
        _Flight();
    final uri = config.inferenceUri(route.model, streaming);
    final budget = maxOutput ?? route.budget;
    final options = config.options(route, streaming, budget);
    final body = jsonEncode(
      modelEnvelope(
        config,
        route.model,
        options,
        messages,
        image,
        sourceBoundary: sourceBoundary,
        session: config.pinFields.contains('session_id')
            ? await vault.routerSession(f.id)
            : null,
        permissiveHosts: connection.permissiveHosts,
      ),
    );
    flight.check();
    final record = Inference(
      operation,
      f.id,
      config.id,
      uri.toString(),
      body,
      memories,
      recollection,
      filter,
    );
    if (streaming) pendingReplies[f.id]?.inference = record;
    evidence.add(record);
    _trimEvidence();
    _structural();
    final watch = Stopwatch()..start();
    record.beforeWatchMs = preparation?.elapsedMilliseconds ?? 0;
    void Function()? release;
    var key = '';
    String redact(String value) =>
        key.isEmpty ? value : value.replaceAll(key, '[credential redacted]');
    try {
      final estimated = inputTokens ?? estimateTokens(messages);
      final room = connection.capacity(route) - budget;
      if (estimated > room) {
        throw StateError(
          'Input is estimated at $estimated tokens. The active input budget is $room.',
        );
      }
      key = config.needsCredential ? connection.key : '';
      if (config.needsCredential && key.isEmpty) {
        throw StateError('Enter the credential under Providers.');
      }
      // Queue time begins after assembly. A saturated account must not inflate
      // the request-preparation measurement shown in Last Request.
      record.preparationMs = preparation?.elapsedMilliseconds;
      final queued = Stopwatch()..start();
      final admission = connection.admit(
        () => flight.priority,
        giveWay: flight is _Recall ? flight.giveWay : null,
      );
      try {
        release = await flight.until(admission);
      } catch (_) {
        // A stopped turn keeps its place in the queue only to pass the slot
        // on. Dropping the place would strand every request behind it.
        unawaited(admission.then((free) => free()));
        rethrow;
      }
      record.queueMs = queued.elapsedMilliseconds;
      final connect = Stopwatch()..start();
      if (beforeDispatch != null) await beforeDispatch();
      flight.check();
      final client = flight.client = _idleClients.isEmpty
          ? _modelClient()
          : _idleClients.removeLast();
      final request = await flight.until(
        privateRequest(
          client,
          'POST',
          uri,
          json: true,
          credential: config.credential(key),
          anthropic: config.anthropic,
          routerMetadata: isRouterHost(uri),
        ),
      );
      record.connectionMs = connect.elapsedMilliseconds;
      final payload = utf8.encode(body);
      request.add(payload);
      record.requestBytes = payload.length;
      final wire = Stopwatch()..start();
      final http = await flight.until(
        request.close().timeout(
          _receiveTimeout,
          onTimeout: () {
            request.abort();
            throw TimeoutException(
              'The provider did not return response headers in three minutes.',
            );
          },
        ),
      );
      await record._receive(http, config.protocol, wire, watch, redact);
      return record;
    } catch (e) {
      // A stopped request fails with whatever the closed socket reports.
      // Last Request names what stopped it, not that transport error.
      record.error = flight.cancelled ? flight.stopNote : redact(e.toString());
      rethrow;
    } finally {
      record.turnUs = (preparation ?? watch).elapsedMicroseconds;
      record.stats = {
        'Provider': redact(config.name),
        if (record.provider != null) 'Routed backend': redact(record.provider!),
        'Model': redact(record.model ?? route.model),
        'Protocol': config.protocol.wireName,
        'Output budget': budget,
      };
      record.elapsed = watch.elapsedMilliseconds;
      record._endStream();
      _trimEvidence();
      final client = flight.client;
      if (client != null) {
        flight.client = null;
        if (record.error == null && !flight.cancelled) {
          _idleClients.add(client);
        } else {
          client.close(force: true);
        }
      }
      release?.call();
      if (!streaming) {
        await record.recordStats(
          vault,
          flight.cancelled
              ? 'Cancelled'
              : record.error == null
              ? 'Completed'
              : 'Failed',
        );
        _structural();
      }
    }
  });
}

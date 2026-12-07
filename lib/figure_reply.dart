import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'conversation.dart';
import 'reply_swarm.dart';

final _emphasis = RegExp(
  r'(?<![\p{L}\p{N}\\*])(\*{1,2})(?![\s*])([^*]+?)(?<!\s)\1(?![\p{L}\p{N}*])',
  unicode: true,
);
final _openEmphasis = RegExp(
  r'(?<![\p{L}\p{N}\\*])(\*{1,2})(?![\s*])([^*]*)$',
  unicode: true,
);
final _dialogue = RegExp(
  r'(?<open>(?<![\\\p{L}\p{N}])["“](?=\S))|(?<=\S)(?<close>["”])(?=[\s,.!?;:]|$)',
  unicode: true,
);
const _narration = TextStyle(
  fontStyle: FontStyle.italic,
  color: Color(0xffd1c6b8),
);
const _bold = TextStyle(fontWeight: FontWeight.bold);

/// The reading view interprets emphasis and dialogue marks in the saved prose.
class FigureReply extends StatefulWidget {
  final String? saved;
  final Inference? stream;
  const FigureReply({this.saved, this.stream, super.key});
  @override
  State<FigureReply> createState() => _FigureReplyState();
}

// Reading presentation is not the canonical prose transformation. The stream
// and saved message share this widget so a reply does not suddenly change
// typography when committed. Do not persist the rendered markup, omit its
// provisional-state handling, or use animation callbacks to write messages;
// those are independent from transport completion and vault persistence.
class _FigureReplyState extends State<FigureReply> {
  late final animated = widget.saved == null;
  String? previous;
  bool wasPartial = true;
  // Typing follows the stream's own rate. Text that has arrived but is not yet
  // shown is typed at the speed the provider has lately been sending it, so
  // the last character lands about when the next text does. A fast stream
  // shows nearly at once, a slow one types letter by letter instead of
  // popping whole words, and a bursty one spreads each burst across the
  // pause that follows. Nothing waits for a buffer to fill: the first
  // readable text starts on the frame after it arrives, and no text is held
  // back longer than a second.
  final sinceArrival = Stopwatch();
  // Characters received and milliseconds elapsed over roughly the last two
  // seconds of arrivals. Both fade at the same pace, so their ratio is the
  // recent rate, pauses included.
  double arrivedCharacters = 0, arrivedMs = 0;
  Duration span = Duration.zero;
  String indexedText = '';
  int lastEnd = -1;
  Widget revealed = const ReplySwarm();
  var paragraphs = <List<({String text, bool beat, bool bold})>>[];
  var offsets = <int>[0];

  // The first arrival, or a reply delivered whole, has no rate yet. Type it at
  // four milliseconds a character.
  void pace(int shown, int before) {
    final total = offsets.length - 1;
    if (sinceArrival.isRunning) {
      final gap = sinceArrival.elapsedMilliseconds;
      final kept = exp(-gap / 2000);
      arrivedCharacters = arrivedCharacters * kept + max(0, total - before);
      arrivedMs = arrivedMs * kept + gap;
    }
    sinceArrival
      ..reset()
      ..start();
    final each = arrivedCharacters > 0 ? arrivedMs / arrivedCharacters : 4.0;
    span = Duration(
      milliseconds: ((total - shown) * each).round().clamp(0, 1000),
    );
  }

  void read(String source, bool partial) {
    paragraphs = [[]];
    var inSpeech = false;
    void add(String text, [String? mark]) {
      final beat = mark == '*';
      for (var (index, line) in text.split('\n').indexed) {
        if (index > 0) paragraphs.add([]);
        if (!beat) {
          // An opening mark starts speech and a closing mark ends it. Any
          // other mark stays in the prose.
          line = line.replaceAllMapped(_dialogue, (mark) {
            if (mark[inSpeech ? 2 : 1] == null) return mark[0]!;
            inSpeech = !inSpeech;
            return '';
          });
        }
        if (line.isNotEmpty) {
          paragraphs.last.add((text: line, beat: beat, bold: mark == '**'));
        }
      }
    }

    var at = 0;
    for (final span in _emphasis.allMatches(source)) {
      add(source.substring(at, span.start));
      add(span[2]!, span[1]);
      at = span.end;
    }
    final tail = source.substring(at);
    final open = partial ? _openEmphasis.firstMatch(tail) : null;
    add(open == null ? tail : tail.substring(0, open.start));
    if (open != null) add(open[2]!, open[1]);
    paragraphs.removeWhere((p) => p.every((s) => s.text.trim().isEmpty));
    if (animated) {
      final shown = paragraphs.expand((p) => p).map((s) => s.text).join();
      if (shown == indexedText) return;
      // Recheck the last cluster when a later packet adds a combining mark.
      if (offsets.length > 1 && shown.startsWith(indexedText)) {
        // A new chunk may start with a combining mark or finish an emoji.
        // Re-index the previous final grapheme along with the appended text.
        offsets.removeLast();
      } else {
        offsets = [0];
      }
      for (final glyph in shown.substring(offsets.last).characters) {
        offsets.add(offsets.last + glyph.length);
      }
      indexedText = shown;
    }
  }

  Widget render(int remaining) {
    if (remaining == 0) return const ReplySwarm();
    final rows = <Widget>[];
    for (final p in paragraphs) {
      if (remaining <= 0) break;
      final spans = <InlineSpan>[];
      for (final span in p) {
        if (remaining <= 0) break;
        final count = remaining.clamp(0, span.text.length);
        spans.add(
          TextSpan(
            text: span.text.substring(0, count),
            style: span.beat ? _narration : (span.bold ? _bold : null),
          ),
        );
        remaining -= count;
      }
      final rail = p.every((s) => s.beat || s.text.trim().isEmpty);
      rows.add(
        Container(
          margin: EdgeInsets.only(top: rows.isEmpty ? 0 : 7),
          padding: rail ? const EdgeInsets.only(left: 10) : null,
          decoration: rail
              ? const BoxDecoration(
                  border: Border(
                    left: BorderSide(color: Color(0xff887b66), width: 2),
                  ),
                )
              : null,
          child: Text.rich(
            TextSpan(children: spans),
            style: reading,
            textWidthBasis: TextWidthBasis.longestLine,
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.stream]),
    builder: (context, _) => reveal(context),
  );

  Widget reveal(BuildContext context) {
    final source =
        widget.saved ?? widget.stream?.visible ?? widget.stream?.preview ?? '';
    final partial = widget.saved == null && widget.stream?.visible == null;
    // Token arrivals can revise the provisional ending. Reparse on text or
    // finality changes, then reveal cached runs at grapheme boundaries.
    // Intermediate animation ticks should never rewrite the stored reply.
    if (source != previous || partial != wasPartial) {
      final arrived = source != previous && source.isNotEmpty;
      final shown = lastEnd < 0 ? 0 : offsets.indexOf(lastEnd);
      final before = offsets.length - 1;
      previous = source;
      wasPartial = partial;
      read(source, partial);
      if (animated && arrived) pace(shown < 0 ? 0 : shown, before);
      lastEnd = -1;
    }
    if (!animated || MediaQuery.disableAnimationsOf(context)) {
      if (source.isEmpty) return const ReplySwarm();
      if (lastEnd != source.length) {
        lastEnd = source.length;
        revealed = render(source.length);
      }
      return SelectionArea(child: revealed);
    }
    return RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: (offsets.length - 1).toDouble()),
        duration: span,
        builder: (_, value, _) {
          // Any progress shows the next character, so the first one appears
          // on the first animated frame.
          final end = offsets[value.ceil().clamp(0, offsets.length - 1)];
          if (end != lastEnd) {
            lastEnd = end;
            revealed = render(end);
          }
          return widget.saved != null && end == offsets.last
              ? SelectionArea(child: revealed)
              : revealed;
        },
      ),
    );
  }
}

import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'conversation.dart';
import 'reply_swarm.dart';

final _stars = RegExp(r'(?<!\\)\*+');
final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _afterLetter = RegExp(r'(?<=[\p{L}\p{N}])', unicode: true);
final _dialogue = RegExp(
  r'(?<open>(?<![\\\p{L}\p{N}])["“](?=\S))|(?<=\S)(?<close>["”])(?=[\s,.!?;:]|$)',
  unicode: true,
);
const _narration = TextStyle(
  fontStyle: FontStyle.italic,
  color: Color(0xffd1c6b8),
);
const _bold = TextStyle(fontWeight: FontWeight.bold);
const _boldNarration = TextStyle(
  fontStyle: FontStyle.italic,
  fontWeight: FontWeight.bold,
  color: Color(0xffd1c6b8),
);

/// One stretch of a reply paragraph. A beat is narration.
typedef ReplyRun = ({String text, bool beat, bool bold});

class _Mark {
  _Mark(
    this.start,
    this.end,
    this.line, {
    required this.opens,
    required this.closes,
    required this.joined,
  });
  // The run of asterisks, and where its line starts.
  final int start, end, line;
  // Text follows directly and no word runs into the mark: `*I nod`.
  final bool opens;
  // Text comes directly before: `nod.*`.
  final bool closes;
  // A word follows directly: `*nods*Sure`.
  final bool joined;
  bool used = false;
  int get length => end - start;
}

/// Reads the paragraphs of a reply as the room shows them. One asterisk on
/// each side marks narration, two mark bold and three mark both.
///
/// Models drop marks and misplace spaces. A pair is the nearest opening and
/// closing mark of the same length, so emphasis can sit inside narration. A
/// mark left without its partner still reads the way its line was meant:
/// - `*I nod.` is narration to the end of the line.
/// - `I nod.*` is narration from the start of the line.
/// - `*I nod. *` and `* I nod.*` pair with the mark that has the stray space.
/// - `*nods*Sure` closes, because its opening mark is on the same line.
/// A mark that touches no text on the side it would need, or sits inside a
/// word with nothing to close, stays in the prose: `2 * 3`, `f*ck`, `* * *`.
///
/// Quotation marks are removed and what they hold is speech, inside narration
/// marks as well as outside them.
///
/// While a reply is [partial] its last characters have nothing after them
/// yet. A mark there is held back until the next text shows what it is.
List<List<ReplyRun>> readReply(String source, {bool partial = false}) {
  bool blank(int at) =>
      at < 0 || at >= source.length || source[at].trim().isEmpty;
  int lineEnd(int from) {
    final at = source.indexOf('\n', from);
    return at < 0 ? source.length : at;
  }

  final beats = <int, int>{}, bolds = <int, int>{}, skips = <int, int>{};
  void span(int from, int to, int stars) {
    if (stars != 2) {
      beats[from] = (beats[from] ?? 0) + 1;
      beats[to] = (beats[to] ?? 0) - 1;
    }
    if (stars != 1) {
      bolds[from] = (bolds[from] ?? 0) + 1;
      bolds[to] = (bolds[to] ?? 0) - 1;
    }
  }

  void hide(_Mark mark) {
    mark.used = true;
    skips[mark.start] = mark.end;
  }

  final marks = <_Mark>[], open = <_Mark>[], unopened = <_Mark>[];
  for (final found in _stars.allMatches(source)) {
    // A longer run is a rule across the page.
    if (found.end - found.start > 3) continue;
    final mark = _Mark(
      found.start,
      found.end,
      found.start == 0 ? 0 : source.lastIndexOf('\n', found.start - 1) + 1,
      opens:
          !blank(found.end) &&
          _afterLetter.matchAsPrefix(source, found.start) == null,
      closes: !blank(found.start - 1),
      joined: _letter.matchAsPrefix(source, found.end) != null,
    );
    marks.add(mark);
    if (mark.closes) {
      // A mark that could also start narration, as in `"Sure."*I nod.*`,
      // closes only what its own line opened. Otherwise one dropped mark
      // would pair with the next paragraph's opening and swap narration and
      // speech from there on.
      final at = open.lastIndexWhere((o) => o.length == mark.length);
      if (at >= 0 &&
          (open[at].line == mark.line || !(mark.opens || mark.joined))) {
        hide(open[at]);
        hide(mark);
        span(open[at].end, mark.start, mark.length);
        open.removeRange(at, open.length);
        continue;
      }
    }
    if (partial && mark.end == source.length) {
      hide(mark);
    } else if (mark.opens) {
      open.add(mark);
    } else if (mark.closes && !mark.joined) {
      unopened.add(mark);
    }
  }

  // A single mark with a space on both sides, which no pair claimed.
  bool loose(_Mark mark) =>
      !mark.used && mark.length == 1 && !mark.opens && !mark.closes;
  for (final mark in open) {
    final end = lineEnd(mark.end);
    if (mark.length == 1) {
      final close = marks
          .where((m) => m.start >= mark.end && m.start < end && loose(m))
          .firstOrNull;
      hide(mark);
      if (close != null) hide(close);
      span(mark.end, close?.start ?? end, 1);
    } else if (partial && mark == marks.last) {
      // Bold that may still close shows as bold while it arrives.
      hide(mark);
      span(mark.end, end, mark.length);
    }
  }
  for (final mark in unopened) {
    if (mark.length != 1) continue;
    var from = mark.line;
    _Mark? opener;
    for (final m in marks) {
      if (m.start >= mark.start) break;
      if (m.start < mark.line) continue;
      if (m.used) {
        from = m.end;
        opener = null;
      } else if (loose(m)) {
        opener = m;
      }
    }
    hide(mark);
    if (opener != null) hide(opener);
    span(opener?.end ?? from, mark.start, 1);
  }

  final paragraphs = <List<ReplyRun>>[[]];
  // Inside quotation marks: in speech, and in narration that quotes speech.
  var inSpeech = false, quoted = false;
  void put(String text, bool beat, bool bold) {
    if (text.isNotEmpty) {
      paragraphs.last.add((text: text, beat: beat, bold: bold));
    }
  }

  void add(String text, bool beat, bool bold) {
    for (var (index, line) in text.split('\n').indexed) {
      if (index > 0) paragraphs.add([]);
      if (beat) {
        // A model may put a whole paragraph inside the marks, speech and all:
        // `*"Rope," I say. "Fresh."*`. The quoted words are still speech. A
        // quotation left open runs on through the narration that follows it,
        // paragraph after paragraph, until its closing mark or plain speech.
        var from = 0;
        for (final mark in _dialogue.allMatches(line)) {
          if (mark.namedGroup(quoted ? 'close' : 'open') == null) continue;
          put(line.substring(from, mark.start), !quoted, bold);
          from = mark.end;
          quoted = !quoted;
        }
        put(line.substring(from), !quoted, bold);
        continue;
      }
      if (line.trim().isNotEmpty) quoted = false;
      // An opening mark starts speech and a closing mark ends it. Any
      // other mark stays in the prose.
      put(
        line.replaceAllMapped(_dialogue, (mark) {
          if (mark[inSpeech ? 2 : 1] == null) return mark[0]!;
          inSpeech = !inSpeech;
          return '';
        }),
        false,
        bold,
      );
    }
  }

  var at = 0, beat = 0, bold = 0;
  final cuts = {...beats.keys, ...bolds.keys, ...skips.keys}.toList()..sort();
  for (final cut in cuts) {
    if (cut > at) add(source.substring(at, cut), beat > 0, bold > 0);
    beat += beats[cut] ?? 0;
    bold += bolds[cut] ?? 0;
    at = max(at, skips[cut] ?? cut);
  }
  add(source.substring(at), beat > 0, bold > 0);
  paragraphs.removeWhere((p) => p.every((s) => s.text.trim().isEmpty));
  return paragraphs;
}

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
  var paragraphs = <List<ReplyRun>>[];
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
    paragraphs = readReply(source, partial: partial);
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
            style: switch (span) {
              (beat: true, bold: true, text: _) => _boldNarration,
              (beat: true, bold: false, text: _) => _narration,
              (beat: false, bold: true, text: _) => _bold,
              _ => null,
            },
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

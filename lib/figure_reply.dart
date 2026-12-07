import 'dart:async';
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
  bool wasPartial = true, primed = false;
  Timer? warmup;
  String indexedText = '';
  int lastEnd = -1;
  Widget revealed = const ReplySwarm();
  var paragraphs = <List<({String text, bool beat, bool bold})>>[];
  var offsets = <int>[0];

  @override
  void dispose() {
    warmup?.cancel();
    super.dispose();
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
      previous = source;
      wasPartial = partial;
      read(source, partial);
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
    if (source.isNotEmpty && warmup == null) {
      final delay = widget.stream?.hasReplyRules == true
          ? const Duration(seconds: 2)
          : const Duration(milliseconds: 900);
      warmup = Timer(delay, () => setState(() => primed = true));
    }
    return RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        tween: Tween(
          begin: 0,
          end: primed ? (offsets.length - 1).toDouble() : 0.0,
        ),
        duration: const Duration(milliseconds: 1000),
        builder: (_, value, _) {
          final end = offsets[value.floor().clamp(0, offsets.length - 1)];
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

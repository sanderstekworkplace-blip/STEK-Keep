import 'dart:convert';
import 'dart:math';
import 'recollection.dart' show utf8Length;

const replyByteLimit = 16 * 1024 * 1024;

typedef ReplyShuffle = List<({List<String> remaining, String? last})>;

typedef _RuleText = ({int line, String pattern, List<String> choices});

Iterable<_RuleText> _storedRules(String text) sync* {
  final lines = const LineSplitter().convert(text);
  for (var at = 0; at < lines.length;) {
    final pattern = lines[at++];
    if (pattern.trim().isEmpty) continue;
    final line = at;
    final choices = <String>[];
    while (at < lines.length && lines[at].trim().isNotEmpty) {
      choices.add(lines[at++]);
    }
    yield (line: line, pattern: pattern, choices: choices);
  }
}

final _editorLine = RegExp(
  r'^\s*("(?:[^"]|"")*"|[^\s"/][^/]*?)\s*/(.*)$',
  dotAll: true,
);
final _editorChoice = RegExp(r'\s*("(?:[^"]|"")*"|[^\s",][^,]*?)\s*(,|$)');

String _quoteField(String value, String separator) =>
    value.contains(separator) || value.startsWith('"') || value.trim() != value
    ? '"${value.replaceAll('"', '""')}"'
    : value;

String _readField(String value) => value.startsWith('"')
    ? value.substring(1, value.length - 1).replaceAll('""', '"')
    : value.trim();

String replyRulesEditorText(String stored) => _storedRules(stored)
    .map((rule) {
      final pattern = _quoteField(rule.pattern, '/');
      final choices = rule.choices
          .map((value) => _quoteField(value, ','))
          .join(', ');
      return choices.isEmpty ? '$pattern /' : '$pattern / $choices';
    })
    .join('\n');

String replyRulesFromEditor(String text) {
  final rules = <_RuleText>[];
  for (final (index, line) in const LineSplitter().convert(text).indexed) {
    if (line.trim().isEmpty) continue;
    final lineNumber = index + 1;
    Never invalid(String reason) =>
        throw FormatException('Reply rules, line $lineNumber. $reason');
    final rule = _editorLine.firstMatch(line);
    if (rule == null) invalid('Use match / replacement, another replacement.');
    final pattern = _readField(rule[1]!);
    if (pattern.trim().isEmpty) {
      invalid('Enter text to match before the slash.');
    }
    final replacements = rule[2]!.trim();
    final choices = <String>[];
    if (replacements.isNotEmpty) {
      for (var at = 0; ;) {
        final choice = _editorChoice.matchAsPrefix(replacements, at);
        if (choice == null) invalid('Enter one replacement between commas.');
        final value = _readField(choice[1]!);
        if (value.trim().isEmpty) {
          invalid('Enter a replacement or leave the slash last.');
        }
        choices.add(value);
        if (choice[2]!.isEmpty) break;
        at = choice.end;
      }
    }
    rules.add((line: lineNumber, pattern: pattern, choices: choices));
  }
  ReplyRules._compile(rules);
  // Slashes and commas are editor syntax. Saved rule blocks also travel in
  // sync, backups and Figure cards. Translating here lets older readers keep
  // using the same representation, including rules edited in this version.
  return [
    for (final rule in rules) [rule.pattern, ...rule.choices].join('\n'),
  ].join('\n\n');
}

// Every consuming atom is one Unicode character. Exact repeats and alternatives
// give us a maximum match width before the stream starts. Unbounded syntax
// would make that lookahead unknowable. Dart still performs the matching.
const _atom =
    r'\\(?:[dDsSwWnrtf]|[\\.^$|?*+()\[\]{}-])|\[(?:\\.|[^\]\\])+\]|[^.\\^$|?*+()\[\]{}]';
final _term = RegExp(
  '(?:$_atom)'
  r'(?:\{([1-9][0-9]*)\})?',
  unicode: true,
);
final _alternative = RegExp(
  r'(?:\\b)?('
  '(?:${_term.pattern})+'
  r')(?:\\b)?(?=\||$)',
  unicode: true,
);

int _offset(String source, int index, int steps) {
  final runes = RuneIterator.at(source, index);
  while (steps < 0 && runes.movePrevious()) {
    index = runes.rawIndex;
    steps++;
  }
  while (steps > 0 && runes.moveNext()) {
    index = runes.rawIndex + runes.currentSize;
    steps--;
  }
  return index;
}

class ReplyRules {
  final List<({RegExp pattern, List<String> choices})> _rules = [];
  // One capture per rule. The bounded grammar excludes capturing groups
  // inside the user patterns. Alternation preserves the editor's priority.
  late final _matcher = RegExp(
    _rules.isEmpty
        ? r'(?!)'
        : _rules.map((r) => '(${r.pattern.pattern})').join('|'),
    caseSensitive: false,
    unicode: true,
  );
  int _width = 0;

  ReplyRules(String text) : this._compile(_storedRules(text));

  ReplyRules._compile(Iterable<_RuleText> rules) {
    var alternatives = 0;
    for (final rule in rules) {
      final pattern = rule.pattern;
      Never invalid(String reason) =>
          throw FormatException('Reply rules, line ${rule.line}. $reason');
      for (var at = 0; ;) {
        final alternative = _alternative.matchAsPrefix(pattern, at);
        if (alternative == null) {
          invalid(
            'Each alternative needs literals or character classes, with optional exact repeats and edge boundaries.',
          );
        }
        var width = 0;
        for (final term in _term.allMatches(alternative[1]!)) {
          final count = term[1] == null ? 1 : int.tryParse(term[1]!) ?? 49;
          if (count > 48 - width) {
            invalid('An alternative can match up to 48 characters.');
          }
          width += count;
        }
        _width = max(_width, width);
        if (++alternatives > 64) invalid('Use at most 64 alternatives.');
        if (alternative.end == pattern.length) break;
        at = alternative.end + 1;
      }
      try {
        _rules.add((
          pattern: RegExp(pattern, caseSensitive: false, unicode: true),
          choices: rule.choices.toSet().toList(),
        ));
      } on FormatException catch (error) {
        invalid(error.message);
      }
    }
  }

  bool get isEmpty => _rules.isEmpty;
}

// A streaming replacement must produce the same prose as the final stored
// reply, independent of token/chunk boundaries. Bounded match width lets the
// filter delay only undecidable suffixes; arbitrary unbounded patterns would
// require holding the whole reply or revising already shown words. Match the
// original input once, never feed a replacement back through later rules.
// Choice state is speculative until Conversation.saveReply succeeds.
class ReplyFilter {
  final ReplyRules rules;
  final ReplyShuffle shuffle;
  final _random = Random();
  final _output = StringBuffer();
  String _source = '';
  int _cursor = 0, _confirmedThrough = 0, _bytes = 0;
  String text = '';
  bool changed = false;

  // Draw from a copy during a turn. A provider or save failure can happen
  // after the reveal has already used several choices.
  ReplyFilter(this.rules, ReplyShuffle? previous)
    : shuffle = previous == null
          ? [for (final _ in rules._rules) (remaining: <String>[], last: null)]
          : [
              for (final bag in previous)
                (remaining: List.of(bag.remaining), last: bag.last),
            ];

  String _replacement(int index, List<String> choices) {
    // Draw each choice once per shuffle bag to avoid clusters of repeats.
    // The refill swap also prevents a repeat across bags. The bag belongs
    // to the session and resets when the saved rules change.
    if (choices.length <= 1) return choices.firstOrNull ?? '';
    final bag = shuffle[index];
    final remaining = bag.remaining;
    if (remaining.isEmpty) {
      remaining.addAll(choices);
      remaining.shuffle(_random);
      if (remaining.last == bag.last) {
        final other = _random.nextInt(remaining.length - 1);
        remaining.last = remaining[other];
        remaining[other] = bag.last!;
      }
    }
    final next = remaining.removeLast();
    shuffle[index] = (remaining: remaining, last: next);
    return next;
  }

  void _write(String part) {
    _bytes += utf8Length(part);
    if (_bytes > replyByteLimit) {
      throw const FormatException(
        'Reply rules expanded the reply beyond 16 MiB.',
      );
    }
    _output.write(part);
  }

  String consume(String source, {bool complete = false}) {
    if (!source.startsWith(_source.substring(0, _confirmedThrough))) {
      throw const FormatException(
        'The provider revised prose already sent to the reply. See Last Request.',
      );
    }
    _source = source;
    var limit = source.length;
    if (!complete) {
      if (limit > 0) {
        final last = source.codeUnitAt(limit - 1);
        if (last >= 0xd800 && last <= 0xdbff) limit--;
      }
      // Every start before this cut has the full longest match and one
      // following character for a right boundary. Matching against the source
      // also keeps the original left neighbor after a removal or replacement.
      limit = _offset(source, limit, -rules._width);
    }
    if (_cursor < limit) {
      var lastStart = _cursor;
      for (final match in rules._matcher.allMatches(source, _cursor)) {
        if (match.start >= limit) break;
        var rule = 0;
        while (match[rule + 1] == null) {
          rule++;
        }
        _write(source.substring(_cursor, match.start));
        final replacement = _replacement(rule, rules._rules[rule].choices);
        changed = changed || replacement != match[0];
        _write(replacement);
        lastStart = match.start;
        _cursor = match.end;
      }
      if (_cursor < limit) {
        _write(source.substring(_cursor, limit));
        _cursor = limit;
        lastStart = _offset(source, limit, -1);
      }
      text = _output.toString();
      // The provider's final object can revise the tail. A change from
      // "cat " to "cats" invalidates a match for \bcat\b even though the
      // consumed characters stayed the same.
      _confirmedThrough = complete
          ? source.length
          : _offset(source, lastStart, rules._width + 1);
    }
    if (complete && text.trim().isEmpty) {
      throw const FormatException(
        'Reply rules removed all visible prose. Edit the Figure’s rules and try again.',
      );
    }
    return text;
  }
}

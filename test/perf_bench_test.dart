import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:keep/conversation.dart';
import 'package:keep/recollection.dart';
import 'package:keep/reply_rules.dart';
import 'package:keep/vault.dart';

// Measurement aid for the distillation work order: before/after timings for
// the pure functions on the streaming and assembly hot paths. Run with
// `flutter test test/perf_bench_test.dart`. Not an acceptance gate.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String reply(int chars) {
    const sentence =
        '*I set the glass down and look at you.* You could have told me earlier. ';
    final b = StringBuffer();
    while (b.length < chars) {
      b.write(sentence);
    }
    return b.toString().substring(0, chars);
  }

  test('bench streamingText over accumulated reply', () {
    final full = reply(8000);
    final watch = Stopwatch()..start();
    var tokens = 0;
    for (var end = 20; end <= full.length; end += 20) {
      streamingText(full.substring(0, end));
      tokens++;
    }
    watch.stop();
    // ignore: avoid_print
    print('streamingText: $tokens chunks over ${full.length} chars in ${watch.elapsedMilliseconds} ms');
  });

  test('bench estimateTokens repeated assembly', () {
    final messages = [
      {'content': reply(4000)},
      for (var i = 0; i < 60; i++) {'content': reply(300)},
    ];
    final watch = Stopwatch()..start();
    for (var i = 0; i < 200; i++) {
      estimateTokens(messages);
    }
    watch.stop();
    // ignore: avoid_print
    print('estimateTokens: 200 passes over ${messages.length} messages in ${watch.elapsedMilliseconds} ms');
  });

  test('bench matchingLore repeated calls', () {
    final lore = [
      for (var i = 0; i < 40; i++)
        'keyword$i, alternate$i | Passage number $i about the greenhouse.',
      r'regex:\bfrost\b | Frost passage.',
    ].join('\n');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      matchingLore(lore, 'the keyword7 and frost appeared').toList();
    }
    watch.stop();
    // ignore: avoid_print
    print('matchingLore: 500 calls over 41 entries in ${watch.elapsedMilliseconds} ms');
  });

  test('bench selectMemories', () {
    final memories = [
      for (var i = 0; i < 120; i++)
        Memory('m$i', 'Observed event', reply(200), i % 7 == 0,
            trigger: i % 5 == 0 ? r'\bumbrella\b' : ''),
    ];
    final history = [Message('h', null, 'user', reply(400))];
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      selectMemories(memories, history);
    }
    watch.stop();
    // ignore: avoid_print
    print('selectMemories: 100 calls over 120 memories in ${watch.elapsedMilliseconds} ms');
  });

  test('rank a populated diary for short and long queries', () {
    final words = [for (var i = 0; i < 160; i++) 'word$i'];
    final memories = [
      for (var i = 0; i < 1200; i++)
        Memory(
          'note$i',
          'Observed event',
          '${words.skip(i % 110).take(48).join(' ')} note$i',
          false,
        ),
    ];
    final totals = <int>[];
    for (final text in ['word75 word77', words.join(' ')]) {
      final history = [Message('now', null, 'user', text)];
      final query = text.split(' ').toSet();
      final reference =
          [
            for (final note in memories)
              (
                note.id,
                note.body.split(' ').toSet().intersection(query).length,
              ),
          ]..sort((a, b) {
            final score = b.$2.compareTo(a.$2);
            return score == 0 ? a.$1.compareTo(b.$1) : score;
          });
      final expected = reference.take(16).map((item) => item.$1).toList();
      selectMemories(
        memories,
        history,
      ); // Warm the same word cache on each run.
      final samples = <int>[];
      for (var i = 0; i < 5; i++) {
        final clock = Stopwatch()..start();
        for (var turn = 0; turn < 25; turn++) {
          expect(selectMemories(memories, history).map((m) => m.id), expected);
        }
        samples.add(clock.elapsedMicroseconds);
      }
      totals.add((samples..sort())[2]);
    }
    // ignore: avoid_print
    print(
      '1200 notes, median of five 25-turn runs (short/long, microseconds): $totals',
    );
  });

  test('bench ReplyFilter.consume incremental', () {
    final rules = ReplyRules(replyRulesFromEditor('very cold / freezing, icy\nliterally /'));
    final full = reply(8000).replaceAll('glass', 'very cold glass');
    final watch = Stopwatch()..start();
    final filter = ReplyFilter(rules, null);
    for (var end = 20; end <= full.length; end += 20) {
      filter.consume(full.substring(0, end));
    }
    filter.consume(full, complete: true);
    watch.stop();
    // ignore: avoid_print
    print('ReplyFilter: ${full.length ~/ 20} chunks in ${watch.elapsedMilliseconds} ms');
  });

  test('bench utf8Length vs encode', () {
    final text = reply(20000);
    final a = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      utf8.encode(text).length;
    }
    a.stop();
    final b = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      utf8Length(text);
    }
    b.stop();
    // ignore: avoid_print
    print('utf8 500x20KB: encode ${a.elapsedMilliseconds} ms, count ${b.elapsedMilliseconds} ms');
  });
}
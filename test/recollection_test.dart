import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:keep/recollection.dart';
import 'package:keep/vault.dart';

void main() {
  test(
    'What If directions retain their author when followed by a player turn',
    () {
      final f = Figure.fromRow({
        'name': 'Nell',
        'userName': 'Mira',
        'scenarioTitle': 'At the station',
      });
      const history = [
        Message(
          'd',
          null,
          'user',
          'Wait alone. ((The bell rings.))',
          [],
          0,
          true,
        ),
        Message('a', 'd', 'assistant', '*I check the platform.*'),
        Message('u', 'a', 'user', 'I step off the train. ((Keep it brief.))'),
      ];
      final wire = conversationMessages(f, [], (
        recent: history,
        recalled: null,
      ));
      expect(wire.first['content'], isNot(contains('You are with Mira.')));
      expect(
        wire[1]['content'],
        'Scene direction (offstage):\n\nWait alone. ((The bell rings.))',
      );
      expect(
        wire.last['content'],
        'I step off the train.\n\nFor this reply only: Keep it brief.',
      );
      expect(
        attributedText(f, history),
        startsWith('Scene direction: Wait alone.'),
      );
      final retry = conversationMessages(f, [], (
        recent: [history.first],
        recalled: 'Earlier scene',
      ), direction: 'A short beat.');
      expect(retry.last['content'], contains('Scene direction (offstage):'));
      expect(retry.last['content'], isNot(contains('Mira says to you')));
      expect(
        retry.last['content'],
        endsWith('For this reply only: A short beat.'),
      );
    },
  );
  test('a partner turn is stamped when its half hour changes', () {
    int at(int day, int hour, int minute) =>
        DateTime(2026, 12, day, hour, minute).microsecondsSinceEpoch;
    Message user(String id, int created) =>
        Message(id, null, 'user', 'Hello $id', const [], created);
    Message reply(String id, int created) =>
        Message(id, null, 'assistant', '*I nod.*', const [], created);
    final history = [
      user('u1', at(8, 21, 14)),
      reply('a1', at(8, 21, 15)),
      user('u2', at(8, 21, 29)),
      reply('a2', at(8, 21, 29)),
      user('u3', at(8, 21, 31)),
      reply('a3', at(8, 21, 32)),
      user('u4', at(9, 0, 5)),
    ];
    List<String> wire(Figure f, List<Message> recent) => [
      for (final m in conversationMessages(f, [], (
        recent: recent,
        recalled: null,
      )).skip(1))
        m['content']!,
    ];
    final nell = Figure.fromRow({'name': 'Nell', 'realTime': 'on'});
    expect(wire(nell, history), [
      '[Tue 8 Dec 2026, 9:14 PM]\n\nHello u1',
      '*I nod.*',
      'Hello u2',
      '*I nod.*',
      '[Tue 8 Dec 2026, 9:31 PM]\n\nHello u3',
      '*I nod.*',
      '[Wed 9 Dec 2026, 12:05 AM]\n\nHello u4',
    ]);
    // The oldest partner turn still in context carries the time.
    expect(wire(nell, history.sublist(2, 4)).first, startsWith('[Tue 8 Dec'));
    expect(
      turnStamp(DateTime(2027, 1, 3, 12, 0)),
      '[Sun 3 Jan 2027, 12:00 PM]',
    );
    final scene = Figure.fromRow({
      'name': 'Nell',
      'scenarioTitle': 'Station',
      'realTime': 'on',
    });
    expect(wire(scene, history).join(), isNot(contains('2026')));
    // Off unless the owner turns it on for this Figure.
    final off = Figure.fromRow({'name': 'Nell'});
    expect(wire(off, history).join(), isNot(contains('2026')));
  });
  test('a Figure is shown its reply form; a What If keeps its rules', () {
    final figure = figureIdentity(Figure.fromRow({'name': 'Nell'}));
    expect(figure, contains('Your replies look like this'));
    expect(figure, contains('*I set my coffee down and look at you.*'));
    expect(figure, isNot(contains('Reply format')));
    final scene = figureIdentity(
      Figure.fromRow({'name': 'Nell', 'scenarioTitle': 'At the station'}),
    );
    expect(
      scene,
      contains('Reply format\nWrite spoken dialogue as plain text.'),
    );
    expect(scene, isNot(contains('Your replies look like this')));
    // Reflection and wandering thoughts carry neither.
    final director = figureIdentity(
      Figure.fromRow({'name': 'Nell'}),
      actor: false,
    );
    expect(director, isNot(contains('Your replies look like this')));
    expect(director, isNot(contains('Reply format')));
  });
  group('utf8Length matches utf8.encode', () {
    test('ASCII, BMP, supplementary and mixed text', () {
      const samples = [
        '',
        'hello',
        'café lumière',
        '日本語のテキスト',
        '😀🎉👨‍👩‍👧‍👦 emoji',
        'a\u0301 combining accent',
        'mixed ascii ünicode 中文 😀 text',
        '\u007f\u0080\u07ff\u0800\uffff',
      ];
      for (final s in samples) {
        expect(utf8Length(s), utf8.encode(s).length, reason: s);
      }
    });
    test('unpaired surrogates count as replacement characters', () {
      for (final s in ['\ud800', '\udfff', 'a\ud800b', '\ud800\ud800']) {
        expect(utf8Length(s), utf8.encode(s).length, reason: s);
      }
    });
    test('random strings agree with the encoder', () {
      final random = Random(42);
      for (var i = 0; i < 500; i++) {
        final s = String.fromCharCodes(
          List.generate(random.nextInt(200), (_) => random.nextInt(0x10000)),
        );
        expect(utf8Length(s), utf8.encode(s).length);
      }
    });
  });

  group('estimateTokens contract', () {
    test('byte-based estimate is unchanged', () {
      final messages = [
        {'content': 'You are Iris.'},
        {'content': 'café 日本語 😀'},
        {'content': ''},
      ];
      final expected = messages.fold(
        3,
        (n, m) => n + 5 + (utf8.encode(m['content']!).length / 3).ceil(),
      );
      expect(estimateTokens(messages), expected);
    });
  });

  group('lore matching', () {
    test('keywords are accent-insensitive and cached parses match fresh', () {
      const lore =
          'greenhouse, glasshouse | The north door sticks in winter.\n'
          'cafe | The espresso machine is broken.\n'
          r'regex:\bfrost\b | Frost is expected tonight.';
      final first = matchingLore(
        lore,
        'The GLASSHOUSE smells of Café',
      ).toList();
      final second = matchingLore(
        lore,
        'The GLASSHOUSE smells of Café',
      ).toList();
      expect(first, [
        'The north door sticks in winter.',
        'The espresso machine is broken.',
      ]);
      expect(second, first);
      expect(matchingLore(lore, 'frost on the pane').toList(), [
        'Frost is expected tonight.',
      ]);
      expect(matchingLore(lore, 'nothing relevant').toList(), isEmpty);
    });
    test('invalid lore still throws on every call', () {
      const bad = 'regex: | missing pattern';
      expect(() => matchingLore(bad, 'x').toList(), throwsFormatException);
      expect(() => matchingLore(bad, 'x').toList(), throwsFormatException);
    });
    test('regex alternation keeps the final spaced separator', () {
      const lore = r'regex:cat|dog | A pet is nearby.';
      expect(matchingLore(lore, 'a dog barks').toList(), ['A pet is nearby.']);
    });
  });

  group('memory selection', () {
    List<Message> history(String text) => [Message('m1', null, 'user', text)];
    test('trigger regex decides retrieval; pinned always survives', () {
      final memories = [
        const Memory(
          'a',
          'Observed event',
          'unrelated words here',
          false,
          trigger: r'\bumbrella\b',
        ),
        const Memory('b', 'Established fact', 'pinned fact', true),
        const Memory('c', 'Observed event', 'the umbrella stayed dry', false),
      ];
      final hit = selectMemories(memories, history('bring the umbrella'));
      expect(hit.map((m) => m.id), containsAll(['a', 'b']));
      final miss = selectMemories(memories, history('completely other topic'));
      expect(miss.map((m) => m.id), ['b']);
    });
    test('word overlap ranks unpinned memories', () {
      final memories = [
        const Memory('a', 'Observed event', 'greenhouse glass pane', false),
        const Memory('b', 'Observed event', 'totally different subject', false),
      ];
      final ranked = selectMemories(memories, history('the greenhouse pane'));
      expect(ranked.map((m) => m.id), ['a']);
    });
    test(
      'a topic change drops the previous interpretation; an elliptical follow-up keeps it',
      () {
        const key = Memory(
          'key',
          'Figure interpretation',
          'All we know is where the brass key was.',
          false,
        );
        final previous = history('Neither of us saw who moved the brass key.');
        List<Memory> recall(String text) => selectMemories(
          [key],
          [...previous, Message('m2', 'm1', 'user', text)],
        );
        expect(
          recall('Rae canceled dinner. What hurt was finding out from Jonas.'),
          isEmpty,
        );
        expect(recall('Tell me more about that.'), [key]);
      },
    );
  });
}

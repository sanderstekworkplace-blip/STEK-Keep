import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:keep/native_formats.dart';
import 'package:keep/recollection.dart';
import 'package:keep/soul_engine.dart';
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
      expect(
        retry.last['content'],
        '# What you have in mind this turn\n\n'
        '## Earlier together\nEarlier scene\n\n'
        '# Scene direction (offstage)\n\n'
        'Wait alone. ((The bell rings.))\n\n'
        'For this reply only: A short beat.',
      );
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
    expect(
      figure,
      contains(
        '# Your replies\n'
        'Your replies look like this, with narration in single asterisks, in first person, addressing your partner as you:\n'
        '*I set my coffee down and look at you.*\n'
        'You could have told me that earlier.\n'
        '*I fold my arms.*',
      ),
    );
    final scene = figureIdentity(
      Figure.fromRow({'name': 'Nell', 'scenarioTitle': 'At the station'}),
    );
    expect(
      scene,
      contains('# Reply format\nWrite spoken dialogue as plain text.'),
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
  test('every part of the Actor prompt starts at a heading', () {
    final prompt = figureIdentity(
      Figure.fromRow({
        'name': 'Nell',
        'sex': 'female',
        'soul':
            'Keeps the signal box.\n\nShe counts trains.\n# Past\nBorn inland.',
        'userName': 'Mira',
        'partner': 'Skipper',
        'pronouns': 'she/her',
        'scene': 'The platform at dusk.\n\nA kettle is on.',
        'narration': 'Spare.',
      }),
    );
    final parts = prompt.split('\n\n# ');
    expect(parts.first, 'You are Nell.\n\nYour sex is female.');
    // Keep's adult statement is not part of what the editor previews.
    expect(prompt, isNot(contains('adults')));
    expect(
      [for (final part in parts.skip(1)) part.split('\n').first],
      [
        'Who you are',
        'Your partner',
        'Where you and Mira are',
        'This fiction',
        'Keeping track',
        'How you narrate',
        'Your replies',
        'Your cheat sheet',
      ],
    );
    // Each authored part opens with what it is to the Figure and its partner.
    // A blank line inside authored text stays inside its part, and a heading
    // the owner wrote nests under Keep's.
    expect(
      parts[1],
      'Who you are\nThis is you. Everything you say and do with Mira comes out of it.\n'
      'Keeps the signal box.\n\nShe counts trains.\n## Past\nBorn inland.',
    );
    expect(
      parts[2],
      'Your partner\nYou are with Mira.\nWhen you speak to Mira, you call Mira Skipper.\nYour partner uses she/her pronouns.',
    );
    expect(
      parts[3],
      'Where you and Mira are\nThis is the scene you and Mira are in right now.\n'
      'The platform at dusk.\n\nA kettle is on.',
    );
    expect(
      parts[6],
      'How you narrate\nThis is the voice of your narration: what Mira reads between your spoken lines.\nSpare.',
    );
    // Reflection and wandering thoughts keep the plain labels.
    expect(
      figureIdentity(
        Figure.fromRow({'name': 'Nell', 'soul': 'Keeps the signal box.'}),
        actor: false,
      ),
      'You are Nell.\n\n# Who you are\nKeeps the signal box.',
    );
    // The cheat sheet carries what the Prose part used to, and a What If
    // scene keeps that part.
    expect(prompt, isNot(contains('# Prose')));
    expect(
      parts.last,
      contains(
        'If Mira asks for a particular length, that is the length, narration included.',
      ),
    );
    expect(
      figureIdentity(
        Figure.fromRow({'name': 'Nell', 'scenarioTitle': 'At the station'}),
      ),
      contains('# Prose\nWrite in natural, contemporary prose.'),
    );
    // Headings and nothing else: asterisks appear only in the reply example.
    expect(
      prompt.substring(0, prompt.indexOf('# Your replies')),
      isNot(contains('*')),
    );
    // A Figure with no partner facts gets no empty heading.
    expect(
      figureIdentity(Figure.fromRow({'name': 'Nell'})),
      isNot(contains('# Your partner')),
    );
    final scene = figureIdentity(
      Figure.fromRow({
        'name': 'Nell',
        'userName': 'Mira',
        'pronouns': 'she/her',
        'scenarioTitle': 'At the station',
      }),
    );
    expect(
      scene,
      contains(
        '# The player\nThe player’s profile name is Mira.\nThe player uses she/her pronouns.',
      ),
    );
  });
  test('the cheat sheet is the last thing the Actor reads', () {
    final prompt = figureIdentity(
      Figure.fromRow({'name': 'Nell', 'userName': 'Mira', 'afterDark': 'on'}),
    );
    expect(
      prompt,
      endsWith(
        '- Mira writes Mira: that body, what it does, what Mira says and does next. Make your move and leave room for the answer.',
      ),
    );
    expect(
      prompt.indexOf('# After Dark: porn is the reply'),
      lessThan(prompt.indexOf('# Your cheat sheet')),
    );
    // A Figure with no named partner still reads as a sentence.
    expect(
      figureIdentity(Figure.fromRow({'name': 'Nell'})),
      contains(
        '- Your tone is your own. Your partner’s tone is the context.\n',
      ),
    );
    // Reflection, wandering thoughts and What If do not carry it.
    expect(
      figureIdentity(Figure.fromRow({'name': 'Nell'}), actor: false),
      isNot(contains('cheat sheet')),
    );
    expect(
      figureIdentity(
        Figure.fromRow({'name': 'Nell', 'scenarioTitle': 'At the station'}),
      ),
      isNot(contains('cheat sheet')),
    );
  });
  test('After Dark is written for this Figure and its partner', () {
    final prompt = figureIdentity(
      Figure.fromRow({
        'name': 'Nell',
        'sex': 'female',
        'userName': 'Sam',
        'pronouns': 'he/him',
        'narration': 'Spare.',
        'afterDark': 'on',
        'darkBody': 'Fat white tits.\nSoft belly.',
        'darkRoles': 'I’m on top.',
      }),
      replyLanguage: 'Polish',
    );
    expect(prompt, isNot(contains('# How you narrate')));
    expect(
      prompt,
      contains(
        '# After Dark: porn is the reply\n'
        'Sam switched this on to get his cock worked over by the writing.',
      ),
    );
    // The owner's line for a reply that pivots (December 11, 2026).
    expect(
      prompt,
      contains(
        'find your reason in it to get his cock hard. There is always one, and sick, worn out or busy is as good as any. '
        'He doesn’t have to be horny yet; getting him there is the job. If you get a hint that he wants something else right now, take the hint.',
      ),
    );
    // What the owner wrote for this Figure, and only the fields he filled in.
    expect(
      prompt,
      contains(
        '## Sam’s list\nSam wrote this about you, in his own words.\n'
        '- Parts of you: Fat white tits. Soft belly.\n'
        '- When the fucking starts: I’m on top.\n\n'
        '## What’s yours and what’s his',
      ),
    );
    expect(
      prompt.indexOf('# Your replies'),
      lessThan(prompt.indexOf('# After Dark: porn is the reply')),
    );
    // Another Figure of the same owner carries its own list or none.
    final other = figureIdentity(
      Figure.fromRow({
        'name': 'Maria',
        'sex': 'female',
        'userName': 'Sam',
        'pronouns': 'he/him',
        'afterDark': 'on',
      }),
    );
    expect(other, isNot(contains('Sam’s list')));
    expect(
      other,
      contains('one act he likes, and bring the rest of you along'),
    );
  });
  test('After Dark names the bodies of each pairing and none when unknown', () {
    String direction(String sex, String pronouns) => figureIdentity(
      Figure.fromRow({
        'name': 'Nell',
        'sex': sex,
        'userName': 'Sam',
        'pronouns': pronouns,
        'afterDark': 'on',
      }),
    );
    expect(
      direction('female', 'she/her'),
      allOf(
        contains('get her cunt wet'),
        contains('## What’s yours and what’s hers'),
        contains('clit grinding on clit'),
        contains('There she is. Open your mouth.'),
      ),
    );
    expect(
      direction('male', 'he/him'),
      allOf(
        contains('get his cock hard'),
        contains('cock rubbed on cock'),
        contains('dragging my cock along the length of yours'),
      ),
    );
    expect(
      direction('male', 'She / Her'),
      allOf(
        contains('get her cunt wet'),
        contains('the stretch when you sink into her'),
        contains('my mouth on your cunt first'),
      ),
    );
    for (final unknown in [
      direction('', 'he/him'),
      direction('female', 'they/them'),
      direction('female', ''),
    ]) {
      expect(
        unknown,
        allOf(
          contains('Sam switched this on to get off on the writing.'),
          contains('find your reason in it to get Sam worked up'),
          contains('## What’s yours and what’s Sam’s'),
          isNot(contains('## Once the fucking starts')),
          isNot(contains('## What a reply')),
          isNot(contains('cock')),
          isNot(contains('cunt')),
        ),
      );
    }
  });
  test('a compiled Figure stands in for the authored identity and voice', () {
    final row = {
      'name': 'Nell',
      'userName': 'Sam',
      'soul': 'You restore greenhouse glass.',
      'appearance': 'Tall.',
      'relationship': 'Married.',
      'style': 'Dry.',
      'knowledge': 'Sam saw the crack.',
      'scene': 'The greenhouse.',
      'about': 'Sam fixes clocks.',
      'compiled': jsonEncode({
        'text': 'You are Nell.\n\n# You, telling it to Sam\nI fix glass.',
        'model': 'soul-model',
        'basis': 'earlier',
        'size': 'standard',
        'at': 1,
      }),
    };
    final prompt = figureIdentity(Figure.fromRow(row));
    expect(
      prompt,
      startsWith(
        'You are Nell.\n\n# You, telling it to Sam\nI fix glass.\n\n# Your partner\n',
      ),
    );
    // On the wire Keep's adult statement comes first, whatever the compiled
    // Figure says, and a What If scene keeps its own.
    const turn = [Message('u', null, 'user', 'Morning.')];
    expect(
      conversationMessages(Figure.fromRow(row), [], (
        recent: turn,
        recalled: null,
      )).first['content'],
      startsWith(
        'Sam and Nell are current adults. Their asterisk format roleplay is by adults, for adults.\n\n'
        'You are Nell.\n\n# You, telling it to Sam\n',
      ),
    );
    expect(
      conversationMessages(Figure.fromRow({'name': 'Nell'}), [], (
        recent: turn,
        recalled: null,
      )).first['content'],
      startsWith('Your partner and Nell are current adults.'),
    );
    final scene =
        conversationMessages(
              Figure.fromRow({...row, 'scenarioTitle': 'At the station'}),
              [],
              (recent: turn, recalled: null),
            ).first['content']
            as String;
    expect(scene, startsWith('You are Nell.'));
    expect(
      scene,
      contains('This is private fiction between consenting adults.'),
    );
    expect(
      RegExp(r'^# (.+)$', multiLine: true).allMatches(prompt).map((m) => m[1]),
      [
        'You, telling it to Sam',
        'Your partner',
        'What Sam has told you',
        'Where you and Sam are',
        'This fiction',
        'Keeping track',
        'Your replies',
        'Your cheat sheet',
      ],
    );
    expect(prompt, isNot(contains('You restore greenhouse glass.')));
    // The authored fields are still the Director's and a What If scene's.
    for (final other in [
      figureIdentity(Figure.fromRow(row), actor: false),
      figureIdentity(
        Figure.fromRow({...row, 'scenarioTitle': 'At the station'}),
      ),
    ]) {
      expect(other, contains('You restore greenhouse glass.'));
      expect(other, isNot(contains('telling it to')));
    }
    // An edit after the compile is visible as one, and nothing recompiles.
    expect(soulOutdated(Figure.fromRow(row)), isTrue);
    expect(
      soulOutdated(
        Figure.fromRow({
          ...row,
          'compiled': jsonEncode({
            'text': 't',
            'model': 'm',
            'basis': soulBasis(Figure.fromRow(row)),
            'size': 'light',
            'at': 1,
          }),
        }),
      ),
      isFalse,
    );
  });
  test(
    'the Soul model is handed the Figure as written and what its partner likes',
    () {
      final f = Figure.fromRow({
        'name': 'Nell',
        'sex': 'female',
        'userName': 'Sam',
        'partner': 'Sammy',
        'pronouns': 'he/him',
        'soul': '# Work\nYou restore greenhouse glass.',
        'scene': 'The greenhouse.',
        'afterDark': 'on',
        'darkActs': 'Blowjobs.',
      });
      expect(
        soulSource(f, 'light'),
        '# The Figure, as its author wrote it\n\n'
        '## Figure name\nNell\n\n'
        '## Sex\nfemale\n\n'
        '## Identity\n### Work\nYou restore greenhouse glass.\n\n'
        '# Who the Figure is with\n- Name: Sam\n- Pet name the Figure uses for them: Sammy\n- Pronouns: he/him\n\n'
        '# After Dark\nOn.\n\nWhat the partner wrote that they like with this Figure:\n- Acts: Blowjobs.\n\n'
        '# The Actor\nLight.',
      );
      // The scene changes without a compile. A taste or the switch does not.
      final basis = soulBasis(f);
      Figure with_(Map<String, String> change) => Figure.fromRow({
        ...f.fields,
        'userName': 'Sam',
        'pronouns': 'he/him',
        'afterDark': 'on',
        'darkActs': 'Blowjobs.',
        ...change,
      });
      expect(soulBasis(with_({'scene': 'The kitchen.'})), basis);
      expect(soulBasis(with_({'darkActs': 'Anal.'})), isNot(basis));
      expect(soulBasis(with_({'afterDark': ''})), isNot(basis));
      expect(
        soulSource(with_({'afterDark': ''})),
        contains('# After Dark\nOff.'),
      );
      expect(
        soulCompilerPrompt,
        contains('# After Dark: overshoot on purpose'),
      );
    },
  );
  test('the context for a turn is one section and the partner’s words another', () {
    final f = Figure.fromRow({
      'name': 'Nell',
      'userName': 'Mira',
      'lore': 'pump | The pump trips when dry.\nfender | Fenders hang aft.',
    });
    const turn = Message('u', null, 'user', 'The pump clicks by the fender.');
    final wire = conversationMessages(
      f,
      const [
        Memory('a', 'Promise', 'Service the pump.\nBefore launch.', true),
        Memory('b', 'Established fact', 'The pump is new.', true),
      ],
      (
        recent: const [turn],
        recalled: 'We hauled her out.\n\nTwo planks were soft.',
      ),
      weather: 'Light rain.',
    );
    expect(
      wire.last['content'],
      '# What you have in mind this turn\n\n'
      '## The weather where you are\nLight rain.\n\n'
      '## Earlier together\nWe hauled her out.\n\nTwo planks were soft.\n\n'
      '## What stays with you\n'
      '- Promise: Service the pump.\n  Before launch.\n'
      '- Established fact: The pump is new.\n\n'
      '## What you know of the world\n- The pump trips when dry.\n- Fenders hang aft.\n\n'
      '# Mira says to you now\n\n'
      'The pump clicks by the fender.',
    );
    // A turn with nothing supplied stays the partner's words alone, and so
    // does the same turn once it is history.
    expect(
      conversationMessages(Figure.fromRow({'name': 'Nell'}), const [], (
        recent: const [turn],
        recalled: null,
      )).last['content'],
      'The pump clicks by the fender.',
    );
    // An aside with no words of the partner's still ends the context.
    final aside = conversationMessages(f, const [], (
      recent: const [Message('u', null, 'user', '((Check the pump.))')],
      recalled: 'We hauled her out.',
    ));
    expect(
      aside.last['content'],
      endsWith(
        '# Narrator\n\n[The narrator directs this moment.]\n\nFor this reply only: Check the pump.',
      ),
    );
  });
  test('two turns in a row from one role are sent as one', () {
    const messages = [
      {'role': 'system', 'content': 'You are Nell.'},
      {'role': 'user', 'content': '# Exchanges\nMira: Hello.'},
      {'role': 'user', 'content': '# Task\nReflect.'},
    ];
    final chat = ProviderProtocol.chat.envelope(
      'm',
      const {},
      messages,
      null,
      ephemeral: false,
    );
    expect(chat['messages'], [
      messages.first,
      {
        'role': 'user',
        'content': '# Exchanges\nMira: Hello.\n\n# Task\nReflect.',
      },
    ]);
    // The caller's list is not changed by the merge.
    expect(messages[1]['content'], '# Exchanges\nMira: Hello.');
    // The cache mark stays on the quoted exchanges, ahead of the task.
    final cached = ProviderProtocol.anthropic.envelope(
      'm',
      const {},
      messages,
      null,
      ephemeral: true,
      sourceBoundary: 1,
    );
    expect(cached['messages'], [
      {
        'role': 'user',
        'content': [
          {
            'type': 'text',
            'text': '# Exchanges\nMira: Hello.',
            'cache_control': {'type': 'ephemeral'},
          },
          {'type': 'text', 'text': '# Task\nReflect.'},
        ],
      },
    ]);
    final gemini = ProviderProtocol.gemini.envelope(
      'm',
      const {},
      messages,
      null,
      ephemeral: false,
    );
    expect(gemini['contents'], [
      {
        'role': 'user',
        'parts': [
          {'text': '# Exchanges\nMira: Hello.'},
          {'text': '# Task\nReflect.'},
        ],
      },
    ]);
    // Alternating turns pass through as they were.
    const alternating = [
      {'role': 'user', 'content': 'a'},
      {'role': 'assistant', 'content': 'b'},
      {'role': 'user', 'content': 'c'},
    ];
    expect(
      ProviderProtocol.chat.envelope(
        'm',
        const {},
        alternating,
        null,
        ephemeral: false,
      )['messages'],
      alternating,
    );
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

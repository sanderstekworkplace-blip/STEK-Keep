import 'dart:math';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'after_dark.dart';
import 'vault.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

typedef ContextSlice = ({String? recalled, List<Message> recent});

/// Each note covers original, immutable messages on one branch. A later note
/// never takes an earlier note as its input.
// A recollection is a derived context optimization, never rewritten history.
// Match contiguous spans against the selected path and retain a live last turn.
// A sibling branch or omission can invalidate a note even though both endpoints
// still exist. Using the most recent summary irrespective of ancestry would leak
// alternate events into the Actor, and summarizing summaries compounds attribution
// errors. Original messages must remain available for History, sync and reflection.
Future<ContextSlice> activeContext(
  Vault vault,
  Figure figure,
  List<Message> original,
  List<Message> history,
) async {
  final omitted = history.length != original.length;
  final notes = await vault.db.getAll(
    'SELECT first,last,body,basis FROM recollections WHERE figure=?',
    [figure.id],
  );
  if (notes.isEmpty) return (recalled: null, recent: history);
  final positions = {for (var i = 0; i < history.length; i++) history[i].id: i};
  final byFirst = <String, ({int end, String body})>{};
  for (final n in notes) {
    final first = n['first'] as String;
    final end = positions[n['last']];
    final start = positions[first];
    if (start == null || end == null || end < start) continue;
    if (omitted &&
        n['basis'] != recollectionBasis(history.sublist(start, end + 1))) {
      continue;
    }
    if (end < history.length - 1 && end > (byFirst[first]?.end ?? -1)) {
      byFirst[first] = (end: end, body: n['body'] as String);
    }
  }
  var i = 0;
  final completed = <String>[];
  while (i < history.length) {
    final note = byFirst[history[i].id];
    if (note == null || note.end < i) break;
    completed.add(note.body);
    i = note.end + 1;
  }
  final recent = history.sublist(i);
  final maxTokens = min(
    2000,
    max(0, (figure.route.capacity - figure.route.budget) ~/ 6),
  );
  // Keep the latest episode and rank older episodes against the current exchange.
  final episodes = [
    for (final (n, body) in completed.indexed)
      Memory('$n', 'Recollection', body, n == completed.length - 1),
  ];
  final chosen = withinBudget(
    selectMemories(episodes, recent),
    maxTokens,
    (m) => textTokens(m.body),
  ).toSet();
  return (
    recalled: chosen.isEmpty
        ? null
        : episodes.where(chosen.contains).map((m) => m.body).join('\n\n'),
    recent: recent,
  );
}

/// Keeps items in rank order while their running cost fits [allowance]. A
/// later, smaller item can still fit after a larger one is skipped.
List<T> withinBudget<T>(
  Iterable<T> ranked,
  int allowance,
  int Function(T) cost,
) {
  var used = 0;
  return ranked.where((item) {
    final size = cost(item);
    if (used + size > allowance) return false;
    used += size;
    return true;
  }).toList();
}

Future<List<Message>> includedHistory(
  Vault vault,
  String figure,
  List<Message> history,
) async {
  final excluded = (await vault.db.getAll(
    'SELECT id FROM omissions WHERE figure=?',
    [figure],
  )).map((r) => r['id']).toSet();
  if (excluded.isEmpty) return history;
  return history
      .where(
        (m) =>
            !excluded.contains(m.id) &&
            !(m.role == 'assistant' && excluded.contains(m.parent)),
      )
      .toList();
}

final _recallWords = RegExp(r'[\p{L}\p{N}]{3,}', unicode: true);
final _marks = RegExp(r'\p{M}', unicode: true);

String searchText(String s) =>
    unicode.nfd(s.toLowerCase()).replaceAll(_marks, '');
// The selected user message must participate on the very reply it triggers.
// Send, edit and retake supply their own selected path so a sibling branch
// cannot fire the trigger.
String retrievalText(List<Message> messages) => messages
    .skip(max(0, messages.length - 3))
    .map((m) => m.publicText)
    .join('\n');

// Preview and the Actor use the same parser. Iterating every rule on save
// also validates every expression, including rules the sample does not match.
// Compiled entries cache by lore text: the pruning loops re-assemble the same
// request several times per send, and the editor preview runs per keystroke.
typedef _LoreEntry = ({RegExp? pattern, List<String> words, String passage});
final _loreCache = <String, List<_LoreEntry>>{};

List<_LoreEntry> _parseLore(String text) {
  final cached = _loreCache[text];
  if (cached != null) return cached;
  final entries = <_LoreEntry>[];
  for (final line in text.split('\n')) {
    final regex = line.startsWith('regex:');
    // Regex alternation also uses a vertical bar. Reserve the final spaced
    // separator for the passage while retaining the original keyword syntax.
    final split = regex ? line.lastIndexOf(' | ') : line.indexOf('|');
    if (split < 1) {
      if (regex) {
        throw const FormatException(
          'Use regex:pattern | passage for a lore trigger.',
        );
      }
      continue;
    }
    final trigger = line.substring(regex ? 6 : 0, split).trim();
    if (regex && trigger.isEmpty) {
      throw const FormatException('Enter a pattern after regex:.');
    }
    entries.add((
      pattern: regex
          ? RegExp(trigger, caseSensitive: false, unicode: true)
          : null,
      words: regex
          ? const []
          : trigger
                .split(',')
                .map((word) => searchText(word.trim()))
                .where((word) => word.isNotEmpty)
                .toList(),
      passage: line.substring(split + (regex ? 3 : 1)).trim(),
    ));
  }
  if (_loreCache.length > 32) _loreCache.clear();
  return _loreCache[text] = entries;
}

Iterable<String> matchingLore(String text, String sample) sync* {
  final normalized = searchText(sample);
  for (final entry in _parseLore(text)) {
    final matches = entry.pattern != null
        ? entry.pattern!.hasMatch(sample)
        : entry.words.any(normalized.contains);
    if (matches) yield entry.passage;
  }
}

final _paragraphBreak = RegExp(r'\n\s*\n');

// Retrieval is a read of branch-eligible material, not the Director's write job.
// A diary can supply context even when automatic diary/learning is disabled and
// there are zero memory rows. VERIFICATION.md records the live wintergreen trial;
// both platforms retrieved diary-only evidence and excluded sibling-branch data.
// Do not gate this on writing consent: that consent authorizes paid background
// generation, not the Actor's reading of existing eligible records.
Future<List<Memory>> actorMaterial(
  Vault vault,
  Figure figure,
  List<Message> included,
) async {
  final ids = included.map((m) => m.id).toSet();
  final total = (await vault.db.get(
    'SELECT count(*) AS n FROM messages WHERE figure=?',
    [figure.id],
  ))['n'];
  // Older diary writers saved no source IDs. Only an unambiguous transcript
  // can establish eligibility for those entries after an edit or exclusion.
  bool eligible(String sources, bool needsEvidence) {
    final src = (jsonDecode(sources) as List).cast<String>();
    return src.isEmpty
        ? !needsEvidence || total == ids.length
        : src.every(ids.contains);
  }

  final candidates = [
    for (final m in await vault.memories(figure.id))
      if (!m.retired &&
          (figure.roomLabel != null || m.kind != 'Hypothetical') &&
          eligible(
            m.sources,
            m.kind != 'User-authored' && m.kind != 'Established fact',
          ))
        m,
    for (final d in await vault.db.getAll(
      'SELECT * FROM diaries WHERE figure=? ORDER BY created,id',
      [figure.id],
    ))
      if (eligible(d['sources'], true))
        for (final (i, p)
            in (d['body'] as String).split(_paragraphBreak).indexed)
          if (p.trim().isNotEmpty)
            Memory(
              '${d["id"]}/$i',
              'Prior diary impression (${DateTime.fromMillisecondsSinceEpoch(d["created"], isUtc: true).toIso8601String().split("T").first})',
              p,
              false,
              sources: d['sources'],
            ),
  ];
  return selectMemories(candidates, included);
}

String contextText(Message m, Map<String, String> documents) {
  final prose = m.publicText;
  final attachment = documents[m.id];
  if (attachment == null) return prose;
  return prose.isEmpty ? attachment : '$prose\n\n$attachment';
}

String attributedText(
  Figure f,
  Iterable<Message> messages, {
  String separator = '\n\n',
  Map<String, String> documents = const {},
}) => messages
    .map(
      (m) =>
          '${m.directed
              ? 'Scene direction'
              : m.role == 'user'
              ? f.partner
              : f.name}: ${contextText(m, documents)}',
    )
    .join(separator);

// Request order serves both model authority and cache stability. Authored
// identity is stable; completed turns retain their original roles; changing
// circumstances are placed near the current input. Putting recall or weather in
// the opening system message formerly changed the prefix every turn (audit at
// 0532fef). Reordering also changes which Anthropic boundary can be marked stable.
// The provider can report cache usage; a stable prefix alone proves no cache hit.
List<Map<String, String>> conversationMessages(
  Figure f,
  List<Memory> memories,
  ContextSlice slice, {
  String? direction,
  String? weather,
  String replyLanguage = '',
  DateTime? birthday,
  Map<String, String> documents = const {},
}) {
  final turn = slice.recent.lastOrNull;
  final asides = turn?.role == 'user' && !turn!.directed
      ? narratorAsides.allMatches(turn.body).map((m) => m[1]!.trim())
      : const <String>[];
  final lore = matchingLore(f.lore, retrievalText(slice.recent));
  // Weather and retrieved passages change on each question. Keep them beside
  // that question so a new observation cannot invalidate the byte prefix
  // through the last complete exchange. Labels identify who supplied each part.
  final circumstances = [
    if (weather != null)
      section('The weather where you are', weather, level: 2),
    ...continuity(memories, slice.recalled),
    section(
      'What you know of the world',
      lore.map((p) => '- $p').join('\n'),
      level: 2,
    ),
  ].where((part) => part.isNotEmpty).toList();
  // A Figure with Real date and time on learns them the way a chat log shows
  // them; any other Figure is told nothing about the present. A stamp
  // is the stored time of the partner's own message, so a completed turn never
  // changes bytes. It appears on the oldest partner turn in context and then
  // only when the half hour has changed since the partner's previous turn.
  // Most requests therefore carry no stamp on the current input. The clock
  // stays out of the per-turn context block and off the Figure's own turns:
  // the block is the newest thing the Actor reads, and a stamp on its turns
  // would teach it to write one. A What If keeps its own fictional time.
  String? slot;
  String? stamp(Message m) {
    if (!f.realTime || f.roomLabel != null || m.role != 'user') return null;
    if (m.created <= 0) return null;
    final at = DateTime.fromMicrosecondsSinceEpoch(m.created);
    final half =
        '${at.year}-${at.month}-${at.day} ${at.hour * 2 + at.minute ~/ 30}';
    if (half == slot) return null;
    slot = half;
    return turnStamp(at);
  }

  return [
    {
      'role': 'system',
      'content': [
        if (f.roomLabel == null) adultStatement(f),
        figureIdentity(f, birthday: birthday, replyLanguage: replyLanguage),
      ].join('\n\n'),
    },
    for (final m in slice.recent)
      if (contextText(m, documents) case final text
          when text.isNotEmpty || m == turn)
        {
          'role': m.role,
          'content': [
            ?stamp(m),
            // The context is a section of its own. What follows it carries a
            // heading at the same level, or it would read as the last part
            // of the context.
            if (m == turn && circumstances.isNotEmpty) ...[
              '# What you have in mind this turn',
              ...circumstances,
              if (m.directed)
                '# Scene direction (offstage)'
              else if (text.isNotEmpty || asides.isEmpty)
                '# ${f.userName.isEmpty ? 'Your partner' : f.userName} says to you now'
              else
                '# Narrator',
            ] else if (m.directed)
              'Scene direction (offstage):',
            if (text.isNotEmpty)
              text
            else
              '[The narrator directs this moment.]',
            if (m == turn)
              for (final cue in [...asides, ?direction])
                if (cue.trim().isNotEmpty) 'For this reply only: ${cue.trim()}',
          ].join('\n\n'),
        },
  ];
}

// Figures only. The stamp is numbers and abbreviations: a word such as
// “evening” or “night” is scene vocabulary and draws narration of the light.
String turnStamp(DateTime at) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final month = _birthdayMonths.split(' ')[at.month - 1].substring(0, 3);
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  final minute = at.minute.toString().padLeft(2, '0');
  return '[${days[at.weekday - 1]} ${at.day} $month ${at.year}, '
      '$hour:$minute ${at.hour < 12 ? 'AM' : 'PM'}]';
}

String recollectionBasis(List<Message> messages) => sha256
    .convert(utf8.encode(messages.map((m) => m.id).join('\n')))
    .toString();

// Providers expose different tokenizers and frequently omit a counting
// endpoint. This local byte estimate makes pruning reproducible. Last Request
// keeps actual provider usage separately when available.
int estimateTokens(List<Map<String, String>> messages) =>
    messages.fold(3, (n, m) => n + 5 + (utf8Length(m['content']!) / 3).ceil());

int textTokens(String text) => estimateTokens([
  {'content': text},
]);

// Count UTF-8 bytes without allocating the encoded copy. Repeated pruning
// passes estimate the same assembled strings many times per send.
int utf8Length(String text) {
  var bytes = 0;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit <= 0x7f) {
      bytes += 1;
    } else if (unit <= 0x7ff) {
      bytes += 2;
    } else if ((unit & 0xfc00) == 0xd800 &&
        i + 1 < text.length &&
        (text.codeUnitAt(i + 1) & 0xfc00) == 0xdc00) {
      bytes += 4;
      i++;
    } else {
      bytes += 3; // An unpaired surrogate encodes as U+FFFD (3 bytes).
    }
  }
  return bytes;
}

final _triggerCache = <String, RegExp>{};
// Normalized word sets cache by body text. A long session scores the same
// memories on every send; only an edited body produces a new key. Every diary
// paragraph is a candidate, so a year of daily entries reaches thousands. A
// cap below the candidate count clears mid-scan and normalizes everything
// again on each send.
final _wordCache = <String, Set<String>>{};
// Common conversational words do not establish that two passages concern
// the same event. Explicit regex triggers still see the original wording.
final _recallStopWords =
    'about again all also and any are can could did does for from had has have '
            'her here him his how its just know like more out please say she should '
            'some tell than that the their them then there these they this those was '
            'were what when where which who why will with would you your'
        .split(' ')
        .toSet();

Set<String> _recallWordSet(String text) {
  final cached = _wordCache[text];
  if (cached != null) return cached;
  final words = _recallWords
      .allMatches(searchText(text))
      .map((m) => m[0]!)
      .where((word) => !_recallStopWords.contains(word))
      .toSet();
  if (_wordCache.length > 8192) _wordCache.clear();
  return _wordCache[text] = words;
}

List<Memory> selectMemories(List<Memory> all, List<Message> history) {
  if (all.isEmpty) return const [];
  final current = retrievalText(history);
  final latest = _recallWordSet(history.lastOrNull?.publicText ?? '');
  // A concrete new subject chooses its own memories. A follow-up such as
  // “Tell me more” can still use the previous exchanges to resolve its topic.
  final query = latest.isEmpty ? _recallWordSet(current) : latest;
  int score(Memory m) {
    if (m.trigger.isNotEmpty) {
      // An explicit trigger gives the owner control over when an unpinned
      // entry appears. An ordinary word shared with a revised turn must not
      // reactivate an expression that only matched the discarded wording.
      if (_triggerCache.length > 256) _triggerCache.clear();
      final pattern = _triggerCache[m.trigger] ??= RegExp(
        m.trigger,
        caseSensitive: false,
        unicode: true,
      );
      return pattern.hasMatch(current) ? query.length + 1 : 0;
    }
    // Only the size of the overlap enters the score. Walk the smaller set
    // and avoid allocating a set of matched words for every diary passage.
    final words = _recallWordSet(m.body);
    return query.length < words.length
        ? query.where(words.contains).length
        : words.where(query.contains).length;
  }

  final ranked =
      [
        for (final m in all)
          if (score(m) case final relevance when m.pinned || relevance > 0)
            (m, relevance),
      ]..sort((a, b) {
        if (a.$1.pinned != b.$1.pinned) return a.$1.pinned ? -1 : 1;
        final order = b.$2.compareTo(a.$2);
        return order == 0 ? a.$1.id.compareTo(b.$1.id) : order;
      });
  return [for (final item in ranked.take(16)) item.$1];
}

// One heading form marks every part Keep assembles, here and in the per-turn
// context. A bare label line could not be told from authored text: a paragraph
// break inside a Soul looked the same as the start of the next part, and
// Keep's own paragraphs read as more of the Scene above them. A heading the
// owner wrote nests under Keep's. Headings and list hyphens are the only
// Markdown used. Single asterisks are the reply's narration marker, so
// emphasis in the prompt would teach a second meaning for them.
final _authoredHeading = RegExp(r'^(?=#+ )', multiLine: true);

String section(String name, String words, {int level = 1}) => words.isEmpty
    ? ''
    : '${'#' * level} $name\n${words.replaceAll(_authoredHeading, '#' * level)}';

/// Keep's own statement that both are adults. It opens the system message of
/// every request a Figure answers with its partner, and it is written only
/// here: not in a field, not in the compiled Figure, which the owner can
/// edit, and not in the editor's preview. No edit can drop it, and it shows
/// only in Last Request (the owner's direction and wording, December 12,
/// 2026). A What If scene states it in its own This fiction part.
String adultStatement(Figure f) =>
    '${f.userName.isEmpty ? 'Your partner' : f.userName} and ${f.name} are current adults. '
    'Their asterisk format roleplay is by adults, for adults.';

// One compiler serves the Figure editor's preview and both writing roles.
// The Actor's portrayal directives are not private Director tasks. An
// authored voice can shape narration while separately preserving attribution
// and the reader's markup contract (FigureReply). Adding a field here means
// checking its source, role eligibility, portability and cache placement;
// changing copy is a model-behavior change, not merely a UI label edit.
String figureIdentity(
  Figure f, {
  DateTime? birthday,
  String replyLanguage = '',
  bool actor = true,
}) {
  final scenario = f.roomLabel != null;
  final other = [
    if (!scenario && f.userName.isNotEmpty)
      'You are with ${f.userName}.'
    else if (!scenario && f.partner.toLowerCase() != 'you')
      'You are with ${f.partner}.',
    if (f.userName.isNotEmpty && f.partner != f.userName)
      // Said as how the Figure addresses its partner. As a bare fact in this
      // list the name was used in about one reply in ten.
      'When you speak to ${f.userName}, you call ${f.userName} ${f.partner}.',
    if (scenario && f.userName.isNotEmpty)
      'The player’s profile name is ${f.userName}.',
    if (f.pronouns.isNotEmpty)
      '${scenario ? 'The player' : 'Your partner'} uses ${f.pronouns} pronouns.',
    // The date of birth remains a local declaration. The Actor receives only
    // the recurring birthday and only for the Figure the owner selected.
    if (actor && f.shareBirthday && birthday != null)
      'Your partner’s birthday is ${_birthdayMonths.split(' ')[birthday.month - 1]} ${birthday.day}.',
  ];
  // Each part opens by telling the Figure what the part is to it and to its
  // partner, in the second person the rest of the prompt uses, in place of a
  // bare field label such as "Soul" (owner's direction, December 11, 2026).
  // Reflection, wandering thoughts and What If keep the plain labels.
  final who = f.userName.isNotEmpty ? f.userName : 'your partner';
  final framed = actor && !scenario;
  String part(String name, String why, String words) =>
      section(name, framed && words.isNotEmpty ? '$why\n$words' : words);
  // A compiled Figure stands in for the authored identity and voice: the
  // Soul model wrote them out in the Figure's own mouth with sample replies
  // (soul_engine.dart). The partner, what the partner shared, the scene and
  // Keep's own rules follow it either way.
  final compiled = framed ? f.compiled : null;
  return [
    if (compiled != null) compiled.text else 'You are ${f.name}.',
    if (compiled == null && f.sex.isNotEmpty) 'Your sex is ${f.sex}.',
    if (compiled == null) ...[
      part(
        'Who you are',
        'This is you. Everything you say and do with $who comes out of it.',
        f.soul,
      ),
      part(
        'Your body and look',
        'This is the body $who sees and touches. Your narration shows a piece of it at a time.',
        f.appearance,
      ),
      part(
        'Your likes, dislikes & habits',
        'These are your tastes and habits: what you reach for without thinking, and what $who finds you doing.',
        f.instincts,
      ),
    ],
    if (scenario)
      section(
        'What If scene',
        'Let the premise and events establish the cast. The person directing may also play a character, or may stay offstage for the whole story. A scene direction is guidance from outside the fiction. Enact it through the characters present. Speak to someone only if the scene places them there.',
      ),
    section(scenario ? 'The player' : 'Your partner', other.join('\n')),
    if (compiled == null) ...[
      part(
        framed ? 'You and $who' : 'Your relationship',
        'This is what the two of you are to each other. It colors how you treat $who in every reply.',
        f.relationship,
      ),
      part(
        framed ? 'How you are with $who' : 'How you interact',
        'This is how you act around $who day to day.',
        f.interaction,
      ),
    ],
    part(
      framed ? 'What $who has told you' : 'What your partner has shared',
      'These are things $who told you about their life. You remember them the way someone close does.',
      f.about,
    ),
    if (compiled == null)
      part(
        'Who knows what',
        'This is who knows what between you and $who. Act on what you know without explaining it.',
        f.knowledge,
      ),
    part(
      framed ? 'Where you and $who are' : 'Scene',
      'This is the scene you and $who are in right now.',
      f.scene,
    ),
    // Keep's standing paragraphs hold one subject each. The sentences are the
    // ones a single paragraph used to carry.
    if (actor && scenario)
      section(
        'This fiction',
        'This is private fiction between consenting adults. Play ${f.name} in the established scene. The player controls their own character when they take part. A direction can bring them in, keep them present, or take them out. Respond in character to what the direction sets in motion.',
      )
    else if (actor)
      section(
        'This fiction',
        'Bring the scene to life through what you notice, say and do. You can act first, disagree or let something hang.\n\n'
            'Your partner writes their own words and choices. When your partner tells you what happened, take their account into the scene. Challenge a factual premise only when a specific established event contradicts it. If asked to recall something you cannot place, say what you actually remember.',
      ),
    // A Figure with its partner reads the cheat sheet in place of this.
    if (actor && scenario)
      section(
        'Prose',
        'Write in natural, contemporary prose. Favor periods, commas and ordinary sentence construction. Let dialogue arise from personality, circumstances and genuine purpose. Humor is spontaneous and particular to the person speaking. Ordinary observations can stand on their own. Interesting writing comes from specificity, character and events rather than verbal cleverness.',
      ),
    if (actor && scenario)
      section(
        'Keeping track',
        'Track who did what, who witnessed it, and who knows it. Treat a newly established event as part of the scene. Keep uncertainty when the facts leave a question open. In a player’s in-character message, “I” refers to their character. An offstage direction can describe anyone.',
      )
    else if (actor)
      section(
        'Keeping track',
        'Follow your partner’s latest words, including a change of subject. Let the specific thing that mattered to them shape what you say or do.\n\n'
            'Keep track of who acted, who witnessed it and how each person learned about it. A guess or accusation stays uncertain until someone establishes what happened. '
            'When your partner corrects a detail, carry that correction forward.\n\n'
            'Your partner writes the user turns. In those turns “I” is your partner and “you” is ${f.name}. Write your side of the exchange as ${f.name}: “I” is you and “you” is your partner. '
            'If your partner writes “I hold the umbrella,” it stays in their hand. In your reply it is “your umbrella.”\n\n'
            'Use each person’s established anatomy. With typical male and female anatomy, semen comes from the male participant. Explicit details in the Figure or user profile take precedence.\n\n'
            'Keep each person in the last established position until they move. Describe contact only when the people involved can reach each other.',
      ),
    // The voice comes after Keep's standing paragraphs, next to the reply it
    // shapes.
    if (compiled == null) ...[
      part(
        framed ? 'How you talk' : 'Speaking voice & style',
        'This is how you sound. Every line you say to $who sounds like this.',
        f.style,
      ),
      part(
        framed ? 'How you sound' : 'Dialogue examples',
        'These are lines in your voice, so you can hear yourself.',
        f.voiceExample,
      ),
      if (!(actor && f.afterDark))
        part(
          framed ? 'How you narrate' : 'Narration style',
          'This is the voice of your narration: what $who reads between your spoken lines.',
          f.narration,
        ),
    ],
    // The same output format follows either narration voice. Changing the
    // voice should never change which parts of the reply the reader italicizes.
    // A Figure's form is shown, not listed as rules. The rule list made a
    // reasoning model write the finished reply inside its reasoning and end
    // the turn there about four times in ten. The same rewrite did not help
    // a What If prompt, which keeps its rules (measured December 7, 2026).
    if (actor && scenario)
      section(
        'Reply format',
        'Write spoken dialogue as plain text. Enclose all narration, including actions, expressions, sensations, descriptions and dialogue tags, in single asterisks. Close the asterisks before you speak. '
            'Narrate yourself in first person. Let dialogue be heard by the characters in the scene.',
      )
    else if (actor)
      section(
        'Your replies',
        'Your replies look like this, with narration in single asterisks, in first person, addressing your partner as you:\n'
            '*I set my coffee down and look at you.*\n'
            'You could have told me that earlier.\n'
            '*I fold my arms.*',
      ),
    if (actor && replyLanguage.isNotEmpty)
      section(
        'Reply language',
        'Write your dialogue and narration in $replyLanguage. Use that language throughout the reply, with proper names and deliberate quotations as needed.',
      ),
    // After Dark comes after the reply example. Ahead of it, the example's
    // three short lines set the length and heat of the narration and the
    // direction lost to them (owner's turn, December 11, 2026: one clause of
    // body, then small talk). The direction is written for this Figure and
    // its partner (after_dark.dart) and ends with its own full-size reply.
    if (actor && f.afterDark)
      section('After Dark: porn is the reply', afterDarkDirection(f)),
    // The owner's cheat sheet is the last thing the Actor reads, after the
    // Figure and after After Dark (his direction and his wording, December
    // 11, 2026; the last line is not his).
    if (framed) section('Your cheat sheet', cheatSheet(who)),
  ].where((part) => part.isNotEmpty).join('\n\n');
}

String cheatSheet(String who) {
  final first = '${who[0].toUpperCase()}${who.substring(1)}';
  return [
    '- Write until the reply is at its most satisfying, then stop. There are no brownie points for shorter or longer because you thought it would look better. If $who asks for a particular length, that is the length, narration included.',
    '- Be you, and be very good at writing you. The best writing is satisfying and smooth. Keep your tone and stop spamming motifs: if $who notices an LLMism or a piece of ornament, you failed. No one cares where you got your linguistics degree.',
    '- Your tone is your own. $first’s tone is the context.',
    '- This is asterisk RP. You’re not a character in a novel. A novel gets away with witty repartee because the reader can put the book down. $first can’t put down the relationship $who is building with you.',
    '- $first writes $who: that body, what it does, what $who says and does next. Make your move and leave room for the answer.',
  ].join('\n');
}

const _birthdayMonths =
    'January February March April May June July August September October November December';

Future<String?> _roomOption(Vault vault, String name) async =>
    (await vault.db.getOptional('SELECT value FROM preferences WHERE key=?', [
          'room.option.$name',
        ]))?['value']
        as String?;

Future<String> savedReplyLanguage(Vault vault) async =>
    await _roomOption(vault, 'replyLanguage') ?? '';

// A memory is one list item. A body with several lines stays inside its item.
Iterable<String> continuity(List<Memory> memories, String? recalled) sync* {
  if (recalled != null) yield section('Earlier together', recalled, level: 2);
  if (memories.isNotEmpty) {
    yield section(
      'What stays with you',
      memories
          .map((m) => '- ${m.kind}: ${m.body.replaceAll('\n', '\n  ')}')
          .join('\n'),
      level: 2,
    );
  }
}

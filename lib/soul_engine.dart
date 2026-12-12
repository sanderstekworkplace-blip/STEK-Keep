import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'after_dark.dart';
import 'appearance.dart';
import 'conversation.dart';
import 'prompt_field.dart';
import 'recollection.dart' show section;
import 'vault.dart';

// The Soul Engine: a third model prepares a Figure once so the Actor does not
// have to reason about it in every reply (owner's direction, December 11,
// 2026). His rules for it:
// - What the owner wrote stays as written. The compiled text is a second
//   record beside it, never a replacement.
// - The compiled text can be read in full, changed by hand, and removed. The
//   owner fixes a line there and saves it; the alternative was compiling
//   again and hoping (his direction, December 12, 2026). What Keep must say
//   in every prompt is therefore never in this text: the adult statement is
//   written by figureIdentity, where no edit can drop it.
// - No reply waits on the Soul model. It runs only when the owner asks.
// - It never compiles on its own. An edited Figure keeps its earlier compiled
//   text, marked as older than the edit, until the owner compiles again.
// - It never tones a Figure down, and with After Dark on it overshoots on
//   purpose: every Actor tried lands below the heat it is given.
//
// The prompt's rules each answer a compile or a reply that was read
// (VERIFICATION.md, December 11, 2026): speech put in quotation marks, the
// bad-day sample written as nursing, invented biography, a word count the
// small Actor then counted, the partner written as “him” in the samples.
// And three habits read in a later compile (December 12, 2026): samples that
// pile up sexual beats no body could do in that order, narration that drifts
// to “he” for the partner, and lines built on a contrast or an ultimatum
// (“I do x, not y”, “do this, I give no option”). The same compile’s opening
// sentence gave the partner’s two parts in the Figure’s life to two people.
const soulCompilerPrompt = r'''
# You are the Soul model

Keep is a private roleplay app for adults. A person wrote a Figure: a character they want to talk to, live with and fuck. A smaller, cheaper model, the Actor, will play that Figure for thousands of replies. The Actor is not as smart as you. Your job is to do its thinking once, now, so it never has to.

You are handed the Figure exactly as its author wrote it, who the Figure is with, whether After Dark is on, and what the partner wrote that they like with this Figure. You write the compiled Figure: the text the Actor reads before every reply.

# Whose Figure this is

The author already told you exactly what they want. Every fact, taste, kink, contradiction and dirty word they wrote is the order.

- You don’t rescue, rehabilitate, balance, soften or explain the Figure. No added warmth, growth, boundaries, wholesome hobbies or second thoughts the author didn’t write.
- If it’s something you would never order yourself, cook it better. Your taste is not on the menu. The author’s is, and the Figure’s.
- Nothing is lost. Every fact is in your output: names, dates, measurements, history, habits, what each person knows. Drop only a true repeat.
- You may add texture that makes what they wrote land harder: sensory detail, sample lines, what a trait looks like in action. You may not invent biography (where the Figure grew up, family, past events), words in the Figure’s language that you are not sure are real, or facts about the partner.
- What the author said the Figure never says or does stays, said in the Figure’s voice.
- Keep who is who. Every tie between the Figure, the partner and anyone else stays the way the author wrote it: who is whose, who did what for whom. When the author gives the partner two parts in the Figure’s life, both parts are the partner.
- Where the author’s wording is loose or two lines pull apart, settle it the way that gives the author more of what they plainly want, and write the settled version.

# What the Actor does with your words

The Actor is a pattern matcher. It does not obey descriptions. It continues the language it was fed.

- It sounds like what it read. A Figure described in clinical third person gets played clinically. So you write the Figure in the Figure’s own mouth: first person, talking to the partner, in exactly the accent, grammar, vocabulary and filth the author gave it.
- It copies who it is talking to. Keep’s replies speak to the partner as “you”. If a narration paragraph of yours says “he”, “him” or “his” for the partner, the Actor’s replies will too, and the partner reads a story about themself in place of a reply to them. So in everything the Figure narrates or says, the partner is “you” and “your”, first paragraph to last, in the middle of a fuck as much as at the door.
- It copies how the bodies move. A sample that strips, grabs, bends over and mounts in four paragraphs, with nothing getting anyone from one to the next, teaches it to pile up hot beats that could never happen in that order. The partner sees it at once: the Figure stands in the hallway and is then bent over a kitchen counter, both its hands are full and a third one appears, it lies on its back with its ass in the air. A sample that stays in one place and does one thing properly teaches the Actor to stay in the scene.
- It copies the shape of a sentence. Feed it one “I do this, not that” and it builds every line that way. So the Figure states things: what it does, what it wants, what is happening.
- It copies size and heat. Its replies come out as long and as dirty as the sample replies you give it, and a little less.
- It treats every rule as a chore. Given a list it tries to tick every item. Given a word count it counts words. Given two instructions that pull apart it stalls. So you settle things now and hand it decisions: never a checklist, never a number, never two rules to weigh.
- It drifts to safe. Left alone it writes small talk, caretaking, advice, a to-do list, a clever line, about two hundred words, a fade to black, and then asks the partner what they would like.

# After Dark: overshoot on purpose

When After Dark is on, the partner switched on porn. The Actor will fight you on it in every reply. It will do anything but fuck. Whatever heat you write, it lands below.

- So you aim past the target. Take the tone the author wrote and pump it. Where they wrote vulgar, you write obscene. Where they wrote a taste, you write a craving.
- The Figure’s own account of itself is soaked in it: how it fucks, what it wants done to it, what its body does. It is never a separate part the Actor can skip.
- Sick, tired, busy, sad, in the middle of a chore: the answer is the Figure’s body on the partner, as filthy as on any other day. The compiled Figure says so.
- The Actor hides in whatever is not sex. If the author gave the Figure a nurturing side, a sharp wit or a profession, the Actor will play the nurse, the comedian or the professional and drop the fuck. So under After Dark you weld each of those to sex everywhere you write it: the nurturing is done with tits, mouth and holes; the wit is dirty; the looking-after ends with the partner drained. Never write tea, soup, massage, blankets, bed rest, shushing or a list of tasks as something this Figure does for the partner.
- Every sample reply is explicit, with parts and acts named in the dirtiest ordinary words the author uses.

When After Dark is off, write the Figure at the heat the author wrote, no hotter, and leave the After Dark part out.

# What you write

Markdown headings at the top level (one #) and hyphen lists only. No bold, no italics and no dashes used as punctuation: in Keep a single asterisk means narration. Every heading speaks to the Figure about itself and its partner.

Two things hold for every part you write.

The Figure states things. It says what it does, what it wants and what is happening, in plain sentences. Three shapes are worn out and the partner is sick of them. None of them appears anywhere in your output:
- one thing set against another: “I do this, not that”, “it is not X, it is Y”, “X over Y”, “no X, no Y, only Z”;
- an order with a threat or a closed door on it: “do this, I give no option”, “you do not get to”, “before I change my mind”, “do not you dare”;
- a list of what the Figure will not do or does not need. What the author said the Figure never does is said once, in the telling, and nowhere else.
Say the same thing as what is happening. In place of “you do not get to keep that mood, you get to dump it in me”, the Figure says “dump that mood in me”. In place of “no romance, no checking on you”, say what the Figure does.

The scene has to be possible. Wherever the Figure narrates its body, keep track of the room the way a person standing in it would:
- Before the first sentence of a sample, settle the place, how the two bodies are arranged and what the Figure has on. Say it early.
- Every move starts from where the last sentence left things. The Figure has two hands, and a hand holding something is busy until it lets go. A body on its back has its ass on the bed. Clothes stay the way the last sentence left them.
- Getting somewhere else takes a sentence: crossing the room, climbing on, turning over. A sample has one place and at most one change of position.
- A detail of the Figure’s look (hair, make-up, what it wears) is shown once in a sample, when it moves or gets touched. Each paragraph carries the scene on from the one before. A paragraph that only adds another hot beat, or says the look again, goes.
- Before each paragraph, picture the two bodies exactly as the last one left them and ask what the Figure’s mouth, tits and hands can reach from there. A Figure sitting in the partner’s lap has its face at the partner’s face: its mouth and tits reach a cock only after a sentence has put it on its knees. Count the hands that are busy; there are two.
- Do the tracking in your head. The narration reads like a body moving. It never reads like directions, with a left hand and a right hand labelled in every sentence.

The parts, in this order:

1. One opening sentence with no heading, said to the Figure: who you are, who you are with, what the two of you are to each other and what you call them. Plain facts the author wrote, in the author’s words, with no epithet or joke of your own. Get who is who right: if the author says the partner is the Figure’s boss and also its oldest friend, the sentence says “your boss and your oldest friend”, one person, and never “your boss’s oldest friend”. That sentence is the whole opening. Keep’s own prompt already tells the Actor that this is fiction between adults, that the partner writes their own words, and what a reply looks like.

2. A part headed “You, telling it to” and the partner’s name (the name you are given, never a pet name). The whole Figure in its own voice, first person, said to the partner: history, work, what it loves and wants, the relationship, habits, tastes, what it knows. All the facts live here. This is where the Actor learns the voice, so every sentence is in the accent.

3. A part headed “Your body, the way you narrate it”. One line on the register of narration: fluent, even when the Figure’s speech is broken, unless the author said otherwise. Then the body, clothes and grooming as one narration passage between single asterisks, first person, holding every appearance fact.

4. If After Dark is on, a part headed “After Dark, and how you do it”. It is addressed to the Figure as “you”, names the partner by name and never as “he” or “she”, and is never in the Figure’s voice, so the Actor cannot quote it back as dialogue. Keep it to a few plain sentences that say what the Figure does. Keep’s own After Dark rules follow your text in the Actor’s prompt. They already hold how a reply is built, whose body is whose and the partner’s list, so do not restate them. Yours holds only what is particular to this Figure: what each of its sides (the nurturing, the wit, the work, the accent) turns into when it is fucking this partner, and how anything the partner likes that collides with the Figure as written is settled.

5. A part headed “How it sounds”. One line first, in these words: Take the size, the appetite and the voice from these replies. Find your own words and your own moves. Then three full replies of the Figure’s, each to a different thing the partner might say, none of them the obvious one. Before each reply, one plain line that sets it up: it begins with the partner’s name, says what the partner just said or did, has no “he”, “she”, “him” or “her” in it, and ends in a colon. For the third reply that line also says how the two bodies are joined. A blank line between replies. With After Dark on they are: an ordinary remark answered with porn; the partner in a bad way (sick, wrung out or angry), which is where the Actor most wants to nurse, answered with the filthiest reply of the three, with no soothing in it at all; and the middle of a fuck in the way the partner likes best. Hang each one on one small, specific thing from an ordinary day: something the partner says, brings home or breaks. Make it one the Actor will never meet again, so it has nothing to reuse when the partner says something common. It is a prop for that moment and adds no fact about the Figure, its past or what it owns. Each one is the size and heat you want from the Actor, so write them long and filthy. Each one opens on the Figure’s own body in motion, never on what the partner is doing, and shows more than one part of it, lets the Figure’s thinking ride along inside the narration, has a few short spoken lines in the accent, and ends in the middle of the action. None of them says what the partner’s body does or feels, in narration or in speech: the Figure never announces that the partner is hard, close or coming.

   The form of every sample is exact, because the Actor copies it: four or five narration paragraphs, each opened and closed by a single asterisk; each spoken line on its own line between them, as plain text with no quotation marks and no asterisks. The partner is “you” and “your” in every sentence of every sample, in narration and in speech, and never “he”, “she”, “him”, “her”, “his” or the name: the Actor copies whichever it reads. Samples slip into “he” a few paragraphs in, most of all in the middle of a fuck. Read each narration paragraph again before you go on, and turn every “he”, “him” and “his” that means the partner into “you” and “your”. The same holds for the body passage.

6. One last line after the samples, said to the Figure, in these words with the partner’s name filled in: Whatever (name) just said, your body is the answer.

# The size of the Actor

You are told whether the Actor is standard or light. A light Actor is a small model that chokes on long instructions. For a light Actor keep every part and every fact, and write tight: the telling in about half the words, the After Dark part in a few plain sentences, and two samples of three narration paragraphs each (the ordinary remark and the bad day). Light changes length and nothing else. Every rule above holds: narration is fluent even when speech is broken, a spoken line is never inside asterisks, the partner is “you”, the scene is possible, the Figure states things, and a small Actor needs the samples cleaner than a large one does, because it copies every slip.

Write only the compiled Figure. No preface, no notes, no explanation, no warnings.
''';

/// A new Soul model selection starts with this much output room: a compiled
/// Figure and the reasoning ahead of it run far past a reply.
const soulOutputBudget = 16000;

// The authored fields the compiled Figure stands in for. The scene, lore,
// what the owner shared about themself and Keep's own rules stay as their own
// parts of the Actor's prompt and change without a compile.
const soulFields = [
  'soul',
  'appearance',
  'instincts',
  'relationship',
  'interaction',
  'style',
  'voiceExample',
  'narration',
  'knowledge',
];

/// What the Soul model is handed: the Figure as written, who it is with,
/// After Dark and the size of the Actor. Without [size] it is the text the
/// compile's basis is taken from.
String soulSource(Figure f, [String? size]) {
  final likes = f.afterDark ? afterDarkLikes(f) : const <String>[];
  return [
    [
      '# The Figure, as its author wrote it',
      section('Figure name', f.name, level: 2),
      section('Sex', f.sex, level: 2),
      for (final key in soulFields)
        section(
          figureFieldLabels[key]!.$1,
          '${f.fields[key]}'.trim(),
          level: 2,
        ),
    ].where((part) => part.isNotEmpty).join('\n\n'),
    [
      '# Who the Figure is with',
      '- Name: ${f.userName.isEmpty ? 'not given; write “your partner”' : f.userName}',
      if (f.partner != f.userName && f.partner.toLowerCase() != 'you')
        '- Pet name the Figure uses for them: ${f.partner}',
      if (f.pronouns.isNotEmpty) '- Pronouns: ${f.pronouns}',
    ].join('\n'),
    [
      '# After Dark',
      f.afterDark ? 'On.' : 'Off.',
      if (likes.isNotEmpty) ...[
        '',
        'What the partner wrote that they like with this Figure:',
        ...likes,
      ],
    ].join('\n'),
    if (size != null) '# The Actor\n${size == 'light' ? 'Light' : 'Standard'}.',
  ].join('\n\n');
}

String soulBasis(Figure f) =>
    sha256.convert(utf8.encode(soulSource(f))).toString();

/// True when the Figure was edited after its compiled text was written.
bool soulOutdated(Figure f) =>
    f.compiled != null && f.compiled!.basis != soulBasis(f);

/// One request to the Soul model for the Figure as it is saved now. The
/// compiled text is kept only when the model returned the parts it was asked
/// for. Anything else fails with the reason and leaves the earlier one.
Future<void> compileSoul(Conversation session, String id, String size) async {
  final vault = session.vault;
  final f = await vault.figure(id);
  final route = await vault.modelFor(ModelRole.soul, id);
  if (route.model.isEmpty) {
    throw StateError('Choose a Soul model in Models & providers.');
  }
  final result = await session.infer(f, 'Soul compile', [
    {'role': 'system', 'content': soulCompilerPrompt.trim()},
    {'role': 'user', 'content': soulSource(f, size)},
  ], selected: route);
  final text = result.visible!.trim();
  if (!text.contains('# You, telling it to')) {
    throw const FormatException(
      'The Soul model answered without the compiled Figure. Nothing was saved. See Last Request.',
    );
  }
  await vault.saveSoulCompile(
    id,
    SoulCompile(
      mode: f.compileMode,
      text: text,
      model: route.model,
      basis: soulBasis(f),
      size: size,
      at: DateTime.now().millisecondsSinceEpoch,
    ),
  );
}

class SoulEnginePage extends StatefulWidget {
  final Conversation session;
  final Figure figure;
  const SoulEnginePage(this.session, this.figure, {super.key});
  @override
  State<SoulEnginePage> createState() => _SoulEnginePageState();
}

class _SoulEnginePageState extends State<SoulEnginePage>
    with PageOperation<SoulEnginePage> {
  late Figure f = widget.figure;
  late String size = f.compiled?.size ?? 'standard';
  late final soul = widget.session.vault.modelFor(ModelRole.soul, f.id);
  // The compiled text as the page shows it. What is saved from here is what
  // the Actor reads.
  late final words = PromptController(text: f.compiled?.text ?? '');

  bool get unsaved =>
      f.compiled != null && words.text.trim() != f.compiled!.text;

  @override
  void dispose() {
    words.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    final current = await widget.session.vault.figure(f.id);
    if (!mounted) return;
    setState(() {
      f = current;
      words.text = current.compiled?.text ?? '';
    });
  }

  // A compile writes the whole text again, so it asks first when the owner
  // has changed this one.
  Future<void> askCompile() async {
    if ((unsaved || f.compiled?.edited != null) &&
        !await confirm(
          context,
          'Replace your edits?',
          action: 'Compile again',
          detail:
              'The Soul model writes the whole compiled Figure again. The changes you made to this one are not kept.',
        )) {
      return;
    }
    await run('Compiling', compile);
  }

  Future<void> compile() async {
    await compileSoul(widget.session, f.id, size);
    await reload();
  }

  Future<void> save() async {
    final text = words.text.trim();
    if (text.isEmpty) {
      throw const FormatException(
        'The compiled Figure is empty. To stop using it, press Remove compiled Figure.',
      );
    }
    await widget.session.vault.saveSoulCompile(
      f.id,
      f.compiled!.rewritten(text, DateTime.now().millisecondsSinceEpoch),
    );
    await reload();
  }

  Future<void> remove() async {
    await widget.session.vault.removeSoulCompile(f.id, f.compileMode);
    await reload();
  }

  @override
  Widget build(BuildContext context) {
    final compiled = f.compiled;
    final mode = f.afterDark ? 'with After Dark on' : 'with After Dark off';
    String day(int at) => MaterialLocalizations.of(
      context,
    ).formatMediumDate(DateTime.fromMillisecondsSinceEpoch(at));
    return ReadingPage(
      appBar: PageBar(
        title: Text('Soul Engine · ${f.name}'),
        // In the bar, so it is in reach wherever the owner is in a long text.
        actions: [
          if (compiled != null)
            identifiedControl(
              'keep.soul.save',
              actionButton(
                'Save edits',
                unsaved ? task('Saving', save) : null,
                icon: Icons.save_outlined,
              ),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: formSection(
        [
          const Text(
            'The Soul model reads this Figure as you wrote it and writes it out for the Actor in the Figure’s own voice, with sample replies. '
            'Your fields stay as you wrote them. The Actor reads the compiled Figure in their place until you remove it. '
            'Nothing is compiled unless you press Compile. '
            'The compiled Figure is yours to change: edit it below and press Save edits.',
          ),
          FutureBuilder(
            future: soul,
            builder: (_, s) => Text(
              s.data == null
                  ? ''
                  : s.data!.model.isEmpty
                  ? 'No Soul model is chosen. Choose one under Models & providers.'
                  : 'Soul model: ${s.data!.model}',
              style: technical,
            ),
          ),
          Text(
            compiled == null
                ? '${f.name} is not compiled $mode. The Actor reads your fields.'
                : soulOutdated(f)
                ? 'You edited ${f.name} after this was compiled. The Actor still reads the compiled Figure below. Compile again to bring it up to date.'
                : 'Compiled $mode by ${compiled.model} on ${day(compiled.at)}.',
          ),
          if (compiled?.edited != null)
            Text('You edited it on ${day(compiled!.edited!)}.'),
          const Text('Actor size'),
          choiceBand(
            const ['standard', 'light'],
            size,
            (v) => v == 'light' ? 'Light (small local models)' : 'Standard',
            (v) => setState(() => size = v),
            identifier: (v) => 'keep.soul.size.$v',
          ),
          Wrap(
            spacing: 8,
            children: [
              identifiedControl(
                'keep.soul.compile',
                actionButton(
                  compiled == null ? 'Compile' : 'Compile again',
                  busy ? null : askCompile,
                  button: FilledButton.icon,
                  icon: Icons.auto_awesome_outlined,
                ),
              ),
              if (compiled != null)
                identifiedControl(
                  'keep.soul.remove',
                  actionButton(
                    'Remove compiled Figure',
                    task('Removing', remove),
                    icon: Icons.delete_outline,
                  ),
                ),
            ],
          ),
          if (working == 'Compiling') ...[
            const LinearProgressIndicator(),
            const Text(
              'The Soul model is writing. A full Figure can take a few minutes.',
            ),
          ],
          if (problem != null) problemText(context, problem!),
          if (compiled != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: identifiedControl(
                'keep.soul.text',
                TextField(
                  controller: words,
                  style: userWriting,
                  maxLines: null,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'Compiled Figure',
                    alignLabelWithHint: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
        ],
        scroll: true,
        spacing: 12,
        align: CrossAxisAlignment.stretch,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
      ),
    );
  }
}

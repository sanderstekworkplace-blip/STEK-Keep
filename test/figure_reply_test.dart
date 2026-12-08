import 'package:flutter_test/flutter_test.dart';
import 'package:keep/figure_reply.dart';

// Narration reads as {text}, bold as [text], both as {[text]}. Paragraphs are
// joined with " / ".
String shown(String source, {bool partial = false}) =>
    readReply(source, partial: partial)
        .map(
          (paragraph) => paragraph.map((run) {
            final text = run.bold ? '[${run.text}]' : run.text;
            return run.beat ? '{$text}' : text;
          }).join(),
        )
        .join(' / ');

void main() {
  group('Well-formed replies', () {
    test('narration lines and speech lines', () {
      expect(
        shown(
          '*I set my coffee down and look at you.*\n'
          'You could have told me that earlier.\n'
          '*I fold my arms.*',
        ),
        '{I set my coffee down and look at you.} / '
        'You could have told me that earlier. / '
        '{I fold my arms.}',
      );
    });

    test('narration and speech share a line', () {
      expect(
        shown('*I nod.* Fine. *I shrug.* If you say so.'),
        '{I nod.} Fine. {I shrug.} If you say so.',
      );
    });

    test('emphasis inside speech, from a live DeepSeek V4.1 Flash reply', () {
      expect(
        shown(
          'The trawler *Bessie Hodge* came in on the flood. It means '
          '*here is where the rock is, it is under the light.* A light '
          'can’t do more than that.',
        ),
        'The trawler {Bessie Hodge} came in on the flood. It means '
        '{here is where the rock is, it is under the light.} A light '
        'can’t do more than that.',
      );
    });

    test('quotation marks leave speech', () {
      expect(
        shown('“All.” That’s the word. *I say it twice.*'),
        'All. That’s the word. {I say it twice.}',
      );
    });

    test('an inch mark and an apostrophe stay in narration', () {
      expect(
        shown('*I cut a 6" plank and don\'t look up.*'),
        '{I cut a 6" plank and don\'t look up.}',
      );
    });

    test('narration across paragraphs inside one pair', () {
      expect(
        shown('*I set the lantern down.\n\nThe wind turns.*\nCome up.'),
        '{I set the lantern down.} / {The wind turns.} / Come up.',
      );
    });

    test('bold, and bold with narration', () {
      expect(shown('That is **not** mine.'), 'That is [not] mine.');
      expect(shown('***Now.***'), '{[Now.]}');
    });

    test('emphasis inside narration', () {
      expect(
        shown('*I look at you, **really** look, and wait.*'),
        '{I look at you, }{[really]}{ look, and wait.}',
      );
      expect(
        shown('**Listen. *I lean in.* Now.**'),
        '[Listen. ]{[I lean in.]}[ Now.]',
      );
    });
  });

  group('Marks that are prose', () {
    test('a mark with a space on both sides', () {
      expect(shown('Two * three is six.'), 'Two * three is six.');
    });

    test('marks inside words', () {
      expect(shown('f*ck this s*it'), 'f*ck this s*it');
      expect(shown('2*3 is 6 and 4*5 is 20'), '2*3 is 6 and 4*5 is 20');
    });

    test('a list and a rule', () {
      expect(
        shown('* north shutter\n* south shutter\n* * *\n*****'),
        '* north shutter / * south shutter / * * * / *****',
      );
    });

    test('an escaped mark', () {
      expect(shown(r'\*not narration\*'), r'\*not narration\*');
    });

    test('bold left open', () {
      expect(shown('**Note the time.'), '**Note the time.');
    });
  });

  group('Marks a model dropped or misplaced', () {
    test('no closing mark: narration to the end of the line', () {
      expect(
        shown('*I set my coffee down.\nYou could have told me.'),
        '{I set my coffee down.} / You could have told me.',
      );
      expect(shown('Sure. *I nod and smile.'), 'Sure. {I nod and smile.}');
    });

    test('no closing mark, and the next paragraph is well formed', () {
      expect(
        shown('*I set my coffee down.\nFine.\n*I fold my arms.*'),
        '{I set my coffee down.} / Fine. / {I fold my arms.}',
      );
    });

    test('no closing mark, and the next narration follows a quotation', () {
      expect(
        shown('*I set my coffee down.\n"Fine."*I fold my arms.*'),
        '{I set my coffee down.} / Fine.{I fold my arms.}',
      );
    });

    test('no opening mark: narration from the start of the line', () {
      expect(
        shown('I set my coffee down.*\nYou could have told me.'),
        '{I set my coffee down.} / You could have told me.',
      );
      expect(
        shown('*I nod.* Fine. I shrug.* If you say so.'),
        '{I nod.}{ Fine. I shrug.} If you say so.',
      );
    });

    test('a space inside the marks', () {
      expect(shown('*I nod. *\nFine.'), '{I nod. } / Fine.');
      expect(shown('* I nod.*\nFine.'), '{ I nod.} / Fine.');
    });

    test('no space after the closing mark', () {
      expect(shown('*I nod.*Fine.'), '{I nod.}Fine.');
      expect(
        shown('*nods*Sure, *shrugs*if you say so.'),
        '{nods}Sure, {shrugs}if you say so.',
      );
    });

    test('an unclosed mark inside narration stays in the prose', () {
      expect(shown('*I say **no and wait.*'), '{I say **no and wait.}');
    });
  });

  // Live replies from DeepSeek V4.1 Flash in a What If room, December 8, 2026.
  group('Speech a model put inside the narration marks', () {
    test('quoted speech in a wrapped paragraph reads as speech', () {
      expect(
        shown(
          '*And the heel of his right hand is shiny with oil.*\n\n'
          '*"Rope," I say. "Fresh. And he\'s had his hands in the drum." '
          'I tip my chin at the oil store.*\n\n'
          '*I stay crouched.*\n\n'
          '*"Was there anyone else on her?"*',
        ),
        '{And the heel of his right hand is shiny with oil.} / '
        'Rope,{ I say. }Fresh. And he\'s had his hands in the drum.'
        '{ I tip my chin at the oil store.} / '
        '{I stay crouched.} / '
        'Was there anyone else on her?',
      );
    });

    test('a quotation that runs over several wrapped paragraphs', () {
      expect(
        shown(
          '*"Tonight he stays here," I whisper. "Door barred on this side.*\n\n'
          '*The oil comes up to the house tonight on the cart.*\n\n'
          '*Trim the lamp and burn it dusk to two."*\n\n'
          '*I straighten up.*',
        ),
        'Tonight he stays here,{ I whisper. }Door barred on this side. / '
        'The oil comes up to the house tonight on the cart. / '
        'Trim the lamp and burn it dusk to two. / '
        '{I straighten up.}',
      );
    });

    test('curly marks, a quoted word, and bold inside the quotation', () {
      expect(
        shown('*I mouth “thank you” and go.*'),
        '{I mouth }thank you{ and go.}',
      );
      expect(
        shown('*"I said **no**," I tell him.*'),
        'I said [no],{ I tell him.}',
      );
    });

    test('plain speech ends a quotation the narration left open', () {
      expect(
        shown('*I say "wait.*\nCome back.\n*I hold the door.*'),
        '{I say }wait. / Come back. / {I hold the door.}',
      );
    });

    test('narration inside quoted plain speech stays narration', () {
      expect(
        shown('"Fine, *I shrug.* whatever."'),
        'Fine, {I shrug.} whatever.',
      );
    });
  });

  group('A reply that is still arriving', () {
    test('every prefix of a reply shows no raw narration mark', () {
      const reply =
          '*I set my coffee down.*\nYou could have told me, *really*.\n'
          '*I fold my arms.*';
      for (var end = 1; end <= reply.length; end++) {
        final text = shown(reply.substring(0, end), partial: true);
        expect(text.contains('*'), isFalse, reason: 'at $end: $text');
      }
    });

    test('open narration shows as narration', () {
      expect(shown('Sure. *I nod and', partial: true), 'Sure. {I nod and}');
      expect(shown('Sure. *', partial: true), 'Sure. ');
    });

    test('open bold shows as bold until the reply ends', () {
      expect(shown('It is **not', partial: true), 'It is [not]');
      expect(shown('It is **not'), 'It is **not');
    });

    test('the finished reply reads like its last partial frame', () {
      const reply = '*I set my coffee down.\nYou could have told me.';
      expect(shown(reply, partial: true), shown(reply));
    });
  });
}

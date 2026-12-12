import 'dart:io' show Platform;
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'keyboard_shortcuts.dart';
import 'room_tools.dart';

// This guide ships in the package so a new installation can explain model
// setup, offline recovery and credential ownership before it has an account or
// a working connection.
const _topics = {
  'Getting started': {
    'Your profile':
        'Open Room tools → Your profile to set your name, pronouns and the facts you want Figures to know. Settings also opens your profile. A nickname in Figure editor changes what that Figure calls you. In Identity, Share my birthday gives that Figure the month and day from the date you entered in this vault. Your profile stays in your vault when you export an editable Figure.',
    'Finding tools and sizing the room':
        'Room tools groups actions by what they change. Search for a tool or a Figure from the first screen. With a keyboard, Ctrl+K opens the search. Type a Figure’s name and press Enter when one match remains. Press Ctrl+/ in a chat for the shortcut list. On a portrait phone the menu beside the Figure’s name opens Room tools. Tap the name to edit the Figure. The + at the start of your draft opens the composer menu. Use it to switch Director mode, attach a file, or open Conversation and Models. On a phone, the arrow at the top of a submenu takes you back. On an upright phone, Balanced frames faces nearly square above the chat. The keyboard tucks the portrait away while you write. On wide layouts, Auto puts 16:9 and wider portraits or crops in a banner when there is room. Narrower portraits sit beside the conversation. Settings → Portrait placement lets you override Auto with Top or Side. Fit entire top portrait shows the complete image in the banner. On a phone, drag the name row to resize the portrait. On desktop, drag the divider or tap it for sizes. Settings can bring back a hidden portrait. Portrait size and placement stay with each device. Portrait fit applies across paired devices.',
    'Windows startup, taskbar and window size':
        'Open Settings → Windows → Run Keep at startup to launch Keep when you sign in. Pin Keep from Start or its taskbar button. The pin opens the current installed version after updates. Resize and close Keep to remember its size and position. Keep restores the same share of the monitor’s usable width and height. A maximized window reopens maximized. If you disconnect that monitor, Keep uses the primary monitor.',
    'Appearance and message actions':
        'Open Settings → Appearance → Color scheme. Keep purple is the default. Choose Keep, Fuji, Robot, Electric Sheep or Voldemort to change room colors and controls immediately. The vault remembers your palette and shares it with paired devices. Select the name and dots below a message for actions such as Revise or Regenerate.',
    'Portraits and the album':
        'Use Add portrait on the Identity tab when you create or edit a Figure. Save adds the image to the Album and uses it as the portrait. Choose Crop portrait after selecting a photo, or open the room portrait and tap Crop portrait. Drag the image to position it. Zoom with the mouse wheel on desktop or pinch on mobile. The image fills the crop frame at every zoom level. Each photo can have one crop for Desktop, Mobile portrait and Mobile landscape. The Desktop crop has a shape. Original keeps the photo’s own shape. Tall, Medium and Square cut a narrower frame, so a wide photo beside the conversation fills the height of the window. Reset restores automatic framing for that view. Keep retains the original image and syncs saved crop coordinates with the encrypted vault. Use the Album to add more photos or select a different portrait.',
  },
  'Figures': {
    'Opening and editing Figures':
        'Choose a name or portrait in Figures to open its chat. On a phone, each Figure has its own row. A wide window shows two large portraits side by side. Use the pencil to edit a Figure and return to the chat you were in.\n\nKeep remembers the last Figure or What If chat you visited on this device, separately for each vault. If that chat is deleted, you return to the most recent one that still exists. A restored vault starts with its latest conversation until you visit a chat yourself.',
    'Figure identity':
        'Prompt colors distinguish completed cues such as [quiet], {{variables}}, asides and emphasis as you write. Start with a name. The text you save in Figure editor is the identity used for replies, daily reflection and new What If rooms. Identity covers appearance, tastes and interaction. Use the male or female symbol beside the Figure name to set their sex for the prompt. Select the same symbol again to clear it. Voice holds speaking style and dialogue examples. Scene & world holds action narration, setting and knowledge. Prompt shows the exact Figure portion of the next request using your current edits. Your profile is shared across Figures. A Figure’s knowledge, relationships, scene and writing voices belong to that Figure. Enter lore as keywords separated by commas, a vertical bar and a passage. For a regex use regex:pattern | passage. Try it in the editor. The current message participates immediately, including when you revise a turn or retake a reply. Choose Figures → Import Figure to open an editable Keep export in this vault. Review the Soul, pictures and documents, then choose Import and open. A name collision offers a separate copy. Export editable Figure saves a ZIP holding Keep Figure.yaml, a text card you can read and edit in any text editor, with its pictures, documents and provider and model selection. Album files keep their file type, such as photos/0.png. Conversation-derived records stay in encrypted backups. Each export asks whether to include the current conversation as a readable transcript. Leave the option off to share with RC 1.0.13. Turn it on to add a private, readable transcript. The transcript does not restore the conversation. It is the file Conversation transcript.txt in the ZIP: what you and the Figure wrote in the chat that is open, readable by anyone who has the ZIP. Other branches, attachments, reply directions, exchanges left out of future replies, memories and the diary are not in it. Import Figure never reads that file, and Keep RC 1.0.13 and earlier will not import a ZIP that holds it until the file is deleted from the ZIP. Import Figure also opens exports made before the YAML card. To delete a Figure, open its conversation and choose Room tools → Vault & sync → Delete Figure. This also deletes its What If rooms. A Figure deleted on a paired device leaves this device’s What If rooms as standalone conversations. Erase history keeps the Figure and its pinned memories.',
    'Memory, recollection and diaries':
        'New memories you write start pinned. System-written memories start unpinned. Use the pin in the upper-right of a memory card to change it without changing its horizon. Erase history keeps pinned memories, removes their old transcript links and clears unpinned memories. Deleting a memory removes it permanently, even when it was pinned. Recollection compresses older exchanges for the model while the transcript stays readable. Keep writes it in the background after a reply. If you send while it is being written and your account has no free request, Keep sets it aside so your reply goes first, then writes it after a later reply. If writing it fails, Keep waits more replies before each new attempt.In Memory & diary, keep facts, impressions, promises and corrections distinct. Search ignores case and accents. Promise and correction searches also include linked original wording. Set a retrieval regex to control when an unpinned memory matches. Pins remain eligible across turns on the same eligible branch. Close a chapter to move its memories to Lifetime. Retire a memory to keep it in the library but stop using it in replies. The Actor can recall dated diary impressions even with proactive memories off. Only passages eligible on this branch compete for context. Last Request lists what the Actor received.',
    'Tastes, instincts and voice':
        'Figure editor → Identity holds the pleasures, sore spots and habits that shape a Figure’s reactions. In Voice, give one example of how they sound. The example goes into the request as a voice reference. Scene & world holds narration, current circumstances, who knows what and any triggered lore. Prompt previews the Figure instructions with your unsaved edits.',
    'What If':
        'In a conversation, choose + → Create What If and enter a scene premise. You can also start one from the Figure’s tools. The room starts with a snapshot of the Figure and model. Its events, memories, and selected branch belong to that room. Choose + → Director mode to guide successive turns from outside the scene. Turn it off to write as your character. With the cursor in your What If draft, Shift+Tab switches modes and keeps your text in place. The premise and events decide who is present. You can direct a scene while your character is there or while the Figure is alone. Each What If remembers its composer mode on this device. Keep reopens the last Figure or What If chat you visited in this vault.',
  },
  'Conversation': {
    'Sending and changing a turn':
        'Shift+X inserts one asterisk at the cursor. Shift+Tab switches the draft between writing as your character and directing the scene. Each chat remembers your choice on this device. With a keyboard, Ctrl+Enter sends from your draft. On Windows, Enter also sends. Shift+Enter adds a line. On a touch keyboard, use the send button. A box that asks for one thing, such as Regenerate, Revise, Edit reply or a What If premise, opens with the cursor in its field, and the same keys send it. A reply starts typing as soon as its first text arrives and keeps to the pace the provider sends it.If a reply grows too tall, the room stops following so you can start at the opening and scroll down when ready. Standalone narration has a left rule. When a reply leaves an asterisk without its partner, the narration runs to the end of that line, or back to its start when the opening one is missing. Spoken dialogue appears without its surrounding quotation marks, and words a reply quotes inside its narration read as speech. Last Request keeps the provider’s text. Put a direction in double parentheses to attach it to the current question for one reply. To correct an invented event, choose Regenerate and describe what actually happened. The pending reply takes the old reply’s place while it arrives. If the attempt fails, the saved conversation returns. Edit reply lets you supply the exact correction. Both start a new branch at that reply, and Revise does the same from one of your own messages. On an earlier message, the box says how many later messages will leave the chat before you save. They are not deleted. Conversation history marks the row where each other branch ends, and choosing that row brings its whole chat back. While a reply is on its way, the send button becomes Stop. Esc does the same with a keyboard. Stop ends the request and discards the partial reply. Your message stays in the chat, so you can change the Actor model and choose Retry, or Unsay it. Stopping a regeneration leaves the saved reply in place. Unsay withdraws an unanswered turn into the composer. Select a reply to regenerate, edit it or leave it out of future requests. History reopens an earlier path.',
    'Reply language and phrase rules':
        'Settings → Conversation → Reply language applies to every Figure. Choose Automatic to leave the language to the conversation. Figure editor → Voice → Reply rules applies to that Figure. Write one rule per line, such as very cold / freezing, icy. Put the word, phrase or regex before the slash. Separate your replacement choices with commas. Keep shuffles the choices before using them again. Leave the slash last to remove the matched text, as in literally /. If a pattern contains a slash or a replacement contains a comma, put double quotes around that pattern or replacement. Inside quotes, write a literal double quote twice. Patterns ignore capitalization and match next to punctuation. Use \\b at the edges for whole words. Character classes, alternatives and exact repeats are supported. Each alternative can match up to 48 characters, with up to 64 alternatives. Keep holds a short tail of incoming text to finish checking phrases, so a reply with rules can start typing a little later. The edited prose goes into chat, speech and history. Last Request keeps the provider’s original text. Update both paired apps before using reply language or rules in a synced vault.',
    'Documents and images':
        'When your Actor accepts images, choose + → Attach a picture in the composer. Send the picture by itself or with a message. Keep tells the Figure you are showing them the picture and includes its pixels. Choose + → Attach a document for UTF-8 text or Markdown. One turn holds four documents and one picture. Text and Markdown stay with their message in the active conversation and are available to recollection when older exchanges are condensed. Keep redraws the picture before sending it. A compatible model receives the picture directly. Pick an image-capable model to send a picture. Keep turns on Model accepts images by itself when the provider’s model list says the model takes them. When the list does not say, or for a manual model, enable image input in Generation settings. Last Request shows the actual destination and payload.',
    'After Dark':
        'Figure editor → After Dark holds the switch and five fields for that one Figure: what you love about its body, what you want the two of you to do, who runs it, kinks and dynamic, and looks and dirty talk. Write them in your own words. Each Figure has its own, and every field can stay empty. With the switch on, porn is the reply: the Figure starts it whatever you were talking about, and takes the hint when you give one. Keep writes the direction for the two of you from the Figure’s sex on the Identity tab and the pronouns in Your profile, he/him or she/her. Without both it is written without naming bodies. After Dark takes the place of the Figure’s usual narration style. The Figure continues to speak in their authored voice. Turn the switch off to return to their own narration. The Prompt tab and Last Request → Prompt show what reaches the model.',
    'Soul Engine':
        'The Soul model is a third model beside the Actor and the Director. Choose it in Settings → Models & providers → Soul model, or for one Figure under Models in the composer menu. Room tools → Figure editor → Soul Engine sends that Figure, as you wrote it, to the Soul model when you press Compile. The Soul model writes the Figure out for the Actor in the Figure’s own voice, with sample replies. The Actor then reads the compiled Figure in place of your identity and voice fields. Your fields stay as you wrote them, and the page shows the compiled Figure in full. It is yours to change: edit the text on that page and press Save edits, and the Actor reads your version. Nothing compiles on its own. After you edit the Figure, the page says the compiled Figure is older than your edit, and the Actor keeps reading it until you compile again. Compile again writes the whole text afresh and asks first when you have edited it. Remove compiled Figure returns the Actor to your fields. Keep holds one compiled Figure with After Dark on and one with it off. With After Dark on, the Soul model is told to write hotter than you did, because an Actor lands below what it reads. Choose Light when the Actor is a small local model. A compile is one request to the Soul model’s provider and a full Figure can take a few minutes. Give the Soul model a large output allowance. Last Request shows the request and the answer.',
    'Wandering Thoughts':
        'Turn on Prepare wandering thoughts in Settings on each device where you want Keep to use the Actor automatically. When the room is open, a thought can be prepared after 1, 3, 6, 10, 15 and 21 hours since the last reply. Opening the room later picks up the latest eligible time. Quiet hours follow local time. Set both times alike to allow thoughts at any hour. Tap the small bubble by the portrait to read. Tap outside it or use × to close it. Reopening shows the same words until a newer thought is ready. The bookmark saves the thought to Memory as a Figure interpretation. Pin it there to keep it through an erase.',
    'Voice and dictation':
        'Choose a system voice, a local Pocket TTS clone from a WAV, Google Cloud or xAI. Selecting a cloud service sends the text you play to that service. Set its voice and speed and enter its credential on this device. Stop interrupts playback and drops queued passages. Model files download on demand. On Windows, the microphone in the composer records local dictation after Parakeet setup. Hold the microphone button to choose an input. Finish dictation to put its words in the draft. On Android, use the microphone supplied by your chosen keyboard. Its language support and data handling depend on that keyboard.',
    'Weather':
        'In Settings → Weather choose the town and units for the open Figure. Android can use approximate location when you tap the location button. The forecast provider receives rounded coordinates. Current temperature and conditions can reach the Actor.',
    'Date and time':
        'A Figure is told nothing about the real date or time unless you turn on Real date and time in Figure editor → Scene & world. It is off for every Figure until you do. With it on, Keep marks your messages with the date and time you sent them, like a chat log: the oldest message the Actor still reads, and after that a message sent in a later half hour than your one before it. The mark uses this device’s clock and time zone. It is sent to the Actor’s provider with the conversation, and Last Request shows it. Most replies are written without a new mark, so the Figure can be up to half an hour behind. A reply to a freshly marked message is the one most likely to remark on the hour. What If rooms never get the real date or time.',
  },
  'Models & data': {
    'Models, providers and charges':
        'In Settings → Models & providers, choose the Actor for replies and a Director for reflection. Each has its own provider, model, context, output allowance and supported generation controls. The conversation tools offer overrides for this Figure. In Providers choose Export Provider Template. Ask a web-enabled AI to fill it out for your service, then Import Provider Configuration. Review the credential destination, enter the API credential and select your account limits. Keep cannot tell which service writes adult fiction without refusing, so you say. Turn on Permissive for a provider you know is permissive. Keep shows that note where you choose a model. On a router, a service that passes your request on to other companies, the switch is Permissive hosts only: choose the serving hosts you trust, and Keep sends requests only to those hosts and lists only the models they serve. The hosts offered come from the provider file, which lists the zero-retention hosts each model may use. The file can mark hosts its author found permissive. Keep lists those first and selects them when you first turn the switch on, and you keep the ones that write for you. Keep names the listed hosts on every router request and lists only the models that have one. For a new router, model or host, import a newer provider file. An OpenRouter or NanoGPT connection saved from an older file is refused until you import the current one. A NanoGPT request that names its hosts is billed pay-as-you-go, and NanoGPT does not say which of the named hosts answered. A model none of your hosts serves is refused before anything is sent. Pick the provider in the role editor and browse its catalog or type a model ID. Popular shows up to twelve online models by reported 48-hour token usage when available. Search includes all models and their categories. Provider timings may include reasoning. Last Request measures when visible content arrives. Previously assigned connections are shown for reassignment until you choose a replacement. Provider credentials and connections stay on each device. On a phone, localhost refers to the phone.',
    'Vault and sync':
        'Vault saves a password-protected backup. Enter a password of at least eight characters, then enter it again to confirm; Keep rejects common or trivially guessable choices. Restoring opens a separate local vault and accepts the backup’s original password, whatever its strength. A portable vault can move to either platform. In Device sync, enter your Firebase project and choose Save project. Keep signs in to it and reads the database the way pairing will, and says which console step is missing if one is. Then create a synced vault. Save the offline recovery code privately with the project settings. Choose Show pairing QR on a paired device and Scan pairing QR on the new Galaxy. Either device can open a QR image or paste an invitation. Choose Request access, compare the fingerprint on both devices, then approve the matching device. On the new device check approval and confirm the merge. Paired devices then exchange changes without being asked. On Windows and Ubuntu that goes on for as long as Keep is running, with its window minimized too. On Android it happens while Keep is open and now and then in the background. An invitation expires after about 14 minutes. Removing a device rotates the key for future changes. It keeps previously downloaded content. Recovery makes the recovering device the only member and issues a replacement offline code. What you delete or erase leaves your project at the next sync. The encrypted record is removed, and no note that it existed stays there. Each paired device drops it when it next syncs. Your project holds what exists now and a short list of recent changes, not a history. Every paired device needs RC 1.0.17 or later. Replace synced vault with this device makes your project hold this device’s vault and nothing else.',
    'Providers on a new device':
        'A provider’s connection and API key are saved on the device where you entered them, and sync does not carry them. To give a paired device the providers you already set up, open Device sync on the device that has them and choose Send providers beside the other device. Its ID is the one Device sync shows as This device on the receiving device. Keep seals your providers and their API keys so that only that device can open them, and leaves them in your sync project. On the receiving device, open Device sync and choose Add to this device, or Discard. A provider that device already has keeps its own settings and key. Either choice removes the sealed copy from your project. Removing a device removes a copy it has not collected.',
    'Updates':
        'Settings → Updates shows the version you are running. Check for a new version asks GitHub which Keep release is current and, when there is a newer one, shows the line to paste on Windows or Ubuntu, or opens the download on Android. Check when Keep opens does the same each time Keep starts and is off until you turn it on. With it off, Keep contacts GitHub only when you press Check. The check sends nothing about you or your vault. GitHub sees an address and a time, as with any download. On Ubuntu, a Keep installed with its one-line installer is also updated by Ubuntu with the rest of the system, whatever this switch says.',
    'Enthusiast stats':
        'Settings → Diagnostics → Enthusiast stats measures completed conversation replies on this device, including regenerated replies. Each provider’s speed divides all readable reply tokens by all elapsed time for its completed replies, including preparation, queueing, first-token latency, mid-reply pauses and saving. A slow reply counts for every second you waited. Keep uses the provider’s separate text count when available for the delivered prose. An ≈ marks a rate that includes estimates from the final reply text. A block holds 30 replies and restarts at reply 31. Lifetime starts with the new measurement history on this device. Other model operations, failures and cancellations appear in the request totals. Each field has a copy button. First readable text marks when Keep could show dialogue. Stream gaps measure time between content-bearing events. An em dash means the measurement was unavailable. The latest request retains its measurements when you close Keep.',
    'Last Request':
        'The receipt button opens the latest operation. Prompt shows the messages in order and the exact request. Reply shows the saved prose and the raw response. Keep changes em dashes in new Figure prose to conversational punctuation. Trace lists the change. Trace shows routing, retrieved context, timing and usage. Open Request history to inspect another operation. The raw response can include provider reasoning and private appendices. Inspect failures here, including partial responses. Credentials belong to the installation’s secure store. Clear the session inspector when you wish to remove sensitive evidence.',
  },
  'Memory & diary': {
    'Reflect now and automatic writing':
        'Choose a Director model, then open Diary to reflect manually. Automatic diary and proactive memory start off. Enable either or both to assign this device. Keep prefers your quiet hours and can catch up when next idle. The Director starts with the oldest outstanding exchange and stops at the context limit. A diary and memory due together share a call. Coverage shows what each output has examined. A failed or cancelled call leaves the exchanges outstanding. A valid empty memory list completes the examined exchanges. Increase the Director context or reduce its output allowance if the first exchange cannot fit.',
  },
};

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});
  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(title: const Text('Help')),
    body: ToolIndex([
      for (final MapEntry(key: group, value: articles) in _topics.entries)
        ToolGroup(group, group, null, [
          if (group == 'Getting started')
            (
              controlId: 'keep.help.shortcuts',
              label: 'Keyboard shortcuts',
              detail:
                  'Type *action*, switch Director mode, or jump to another chat. Ctrl+/ opens this list from a chat.',
              run: () => openPage<void>(
                context,
                const KeyboardShortcutsPage(),
                name: 'keyboard-shortcuts',
              ),
            ),
          for (final MapEntry(key: title, value: text) in articles.entries)
            (
              controlId: null,
              label: title,
              detail: text,
              run: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => ReadingPage(
                    appBar: PageBar(title: Text(group)),
                    body: ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: heading.copyWith(fontSize: 28),
                          ),
                        ),
                        const SizedBox(height: 16),
                        SelectableText(text, style: reading),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ]),
    ], choose: (open) => open()),
  );
}

class KeyboardShortcutsPage extends StatelessWidget {
  const KeyboardShortcutsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget caps(KeepShortcut shortcut) => Wrap(
      spacing: 4,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      children: [
        for (final key in shortcut.keys)
          Container(
            constraints: const BoxConstraints(minWidth: 28),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(5),
              border: Border(
                bottom: BorderSide(color: colors.outlineVariant, width: 2),
              ),
            ),
            child: Text(
              key,
              textAlign: TextAlign.center,
              style: technical.copyWith(color: colors.onSurface),
            ),
          ),
      ],
    );
    Widget group(String title, List<KeepShortcut> shortcuts) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: heading.copyWith(fontSize: 21)),
        ),
        const SizedBox(height: 8),
        for (final shortcut in shortcuts)
          Semantics(
            label:
                '${shortcut.label}, ${shortcut.keys.join(' plus ').replaceAll('←', 'left arrow')}',
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.outline)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    flex: 3,
                    child: Text(shortcut.label, style: reading),
                  ),
                  const SizedBox(width: 8),
                  Flexible(flex: 2, child: caps(shortcut)),
                ],
              ),
            ),
          ),
      ],
    );
    final writing = group('In your draft', [
      KeepShortcut.asterisk,
      KeepShortcut.director,
      KeepShortcut.line,
      KeepShortcut.send,
      if (Platform.isWindows) KeepShortcut.enter,
    ]);
    final room = group('From a chat', [
      KeepShortcut.tools,
      KeepShortcut.compose,
      KeepShortcut.stop,
      KeepShortcut.figures,
      KeepShortcut.create,
      KeepShortcut.settings,
      KeepShortcut.help,
      KeepShortcut.guide,
    ]);
    final other = group('On other screens', [
      KeepShortcut.save,
      KeepShortcut.back,
    ]);
    final page = ReadingPage(
      appBar: PageBar(title: const Text('Keyboard shortcuts')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
        children: [
          Card(
            margin: EdgeInsets.zero,
            color: colors.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '*leans closer*',
                    style: reading.copyWith(
                      fontStyle: FontStyle.italic,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Press Shift+X before and after an action. Press Shift+Tab in your draft to switch between playing your character and directing the scene. These keys work on Windows and with a keyboard attached to your phone.',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (_, box) {
              final editing = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [writing, const SizedBox(height: 22), other],
              );
              if (box.maxWidth < 680 ||
                  MediaQuery.textScalerOf(context).scale(16) > 21) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [editing, const SizedBox(height: 22), room],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: editing),
                  const SizedBox(width: 32),
                  Expanded(child: room),
                ],
              );
            },
          ),
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {KeepShortcut.guide.binding: () => Navigator.maybePop(context)},
      child: Focus(autofocus: true, skipTraversal: true, child: page),
    );
  }
}

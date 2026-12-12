import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'media.dart' show AssetImageView, pickFigurePhoto;
import 'portrait_crop.dart' show editPortraitCrop;
import 'prompt_field.dart';
import 'reply_rules.dart';
import 'conversation.dart';
import 'sync.dart';
import 'recollection.dart';
import 'after_dark.dart';
import 'soul_engine.dart' show soulOutdated, soulOutputBudget;
import 'vault.dart';
import 'providers.dart';
import 'model_picker.dart';
import 'navigation.dart';
export 'model_picker.dart' show openProviders;

Future<bool> declareBirthday(
  BuildContext context,
  Vault vault, {
  bool edit = false,
}) async {
  final birth = await vault.declaredBirthday();
  final now = DateTime.now();
  final latest = DateTime(now.year - 18, now.month, now.day);
  if (!edit && birth != null && !birth.isAfter(latest)) return true;
  if (!context.mounted) return false;
  final initial = birth != null && !birth.isAfter(now) && birth.year >= 1900
      ? birth
      : now;
  var selection = initial;
  final picked = Platform.isAndroid || Platform.isIOS
      ? await showModalBottomSheet<DateTime>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (c) => SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Your date of birth',
                  style: Theme.of(c).textTheme.titleLarge,
                ),
                Text(
                  'Keep is for adults aged 18 and over.',
                  style: Theme.of(c).textTheme.bodyMedium,
                ),
                SizedBox(
                  height: (MediaQuery.sizeOf(c).height * .32).clamp(
                    120.0,
                    220.0,
                  ),
                  child: CupertinoDatePicker(
                    mode: CupertinoDatePickerMode.date,
                    initialDateTime: initial,
                    minimumDate: DateTime(1900),
                    maximumDate: now,
                    minimumYear: 1900,
                    maximumYear: now.year,
                    onDateTimeChanged: (date) => selection = date,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: saveActions(
                      c,
                      () => Navigator.pop(c, selection),
                      label: 'Set date',
                    ),
                  ),
                ),
              ],
            ),
          ),
        )
      : await showDatePicker(
          context: context,
          helpText: 'Keep is for adults. Enter your date of birth.',
          initialEntryMode: DatePickerEntryMode.input,
          firstDate: DateTime(1900),
          lastDate: now,
          initialDate: birth == null ? null : initial,
        );
  if (picked == null) return false;
  await vault.db.execute(
    "INSERT OR REPLACE INTO preferences VALUES('profile.birthdate',?)",
    [picked.toIso8601String().split('T').first],
  );
  if (picked.isAfter(latest)) {
    throw StateError(
      'Keep conversations are available to adults aged 18 and over.',
    );
  }
  return true;
}

Future<String?> editPrompt(
  BuildContext context,
  String title,
  String original, {
  String? label,
  String action = 'Save',
  int minLines = 3,
  int maxLines = 8,
  bool nonEmpty = false,
  String? restoreDefault,
  String? note,
}) => editText(
  context,
  title,
  original,
  (draft) {
    final value = restoreDefault == null ? draft.trim() : draft;
    return nonEmpty && value.isEmpty ? null : value;
  },
  label: label,
  action: action,
  minLines: minLines,
  maxLines: maxLines,
  width: restoreDefault == null ? 420 : 640,
  prompt: true,
  // A prompt with a default to restore is long authored text, where Enter
  // starts a new line. The others are one thing to type and send.
  enterSends: restoreDefault == null,
  restoreDefault: restoreDefault,
  note: note,
);

enum _DetailStyle { prose, prompt, exact, raw }

extension on BuildContext {
  Widget detail(String label, String text, [_DetailStyle style = .prose]) {
    final title = Text(
      label,
      style: technical.copyWith(color: Theme.of(this).colorScheme.primary),
    );
    final exact = style == .exact || style == .raw;
    final copy = exact
        ? IconButton(
            tooltip: 'Copy ${label.toLowerCase()}',
            icon: const Icon(Icons.copy_outlined, size: 17),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (mounted) notify(this, '$label copied');
            },
          )
        : null;
    final body = Builder(
      builder: (_) => style == .prompt
          ? SelectableText.rich(promptSpan(text))
          : SelectableText(
              text,
              style: exact ? technical.copyWith(color: paper) : null,
            ),
    );
    final tile = style == .raw
        ? ExpansionTile(
            title: title,
            leading: copy,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            childrenPadding: const EdgeInsets.all(12),
            children: [body],
          )
        : ListTile(title: title, trailing: copy, subtitle: body);
    return Card(child: tile);
  }
}

Future<void> showText(BuildContext context, String title, String text) =>
    dialog<void>(
      context,
      (c) => AlertDialog(
        content: SingleChildScrollView(child: c.detail(title, text)),
        actions: [dialogButton(c, 'Close')],
      ),
    );

Iterable<Widget> _sourceLinks(
  BuildContext context,
  Vault vault,
  String figure,
  Memory memory,
) sync* {
  for (final id in (jsonDecode(memory.sources) as List).cast<String>()) {
    yield actionButton('Open source $id', () async {
      final (title, body) = await vault.db.readTransaction((tx) async {
        final row = await tx.getOptional(
          'SELECT role,body FROM messages WHERE figure=? AND id=?',
          [figure, id],
        );
        if (row == null) return ('Source', 'Source has been deleted.');
        final speaker = await vault.figure(figure, snapshot: tx);
        return (
          row['role'] == 'user' ? speaker.userDisplayName : speaker.name,
          row['body'] as String,
        );
      });
      if (context.mounted) await showText(context, title, body);
    });
  }
}

Future<bool> editUserProfile(BuildContext context, Vault vault) async {
  final profile = await vault.sharedProfile();
  if (!context.mounted) return false;
  final opened = {
    for (final key in ['name', 'pronouns', 'about'])
      key: profile?[key] as String? ?? '',
  };
  final values = Map.of(opened);
  final save = await dialog<bool>(
    context,
    (c) => editorDialog(
      c,
      title: 'Your profile',
      save: () => Navigator.pop(c, true),
      fields: [
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            'Shared with every Figure in this vault and included in conversation requests.',
          ),
        ),
        for (final (key, label) in [
          ('name', 'Your name'),
          ('pronouns', 'Pronouns (optional)'),
        ]) ...[
          draftField(
            'keep.profile.$key',
            label,
            values[key]!,
            (v) => values[key] = v,
          ),
          const SizedBox(height: 14),
        ],
        identifiedControl(
          'keep.profile.about',
          PromptInput(
            initialValue: values['about']!,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(
              labelText: 'What Figures should know about you',
              hintText:
                  'Facts, appearance, interests or context you want to share.',
            ),
            onChanged: (v) => values['about'] = v,
          ),
        ),
      ],
    ),
    name: 'profile',
  );
  if (save != true) return false;
  // Update only what this dialog changed. A field another device changed
  // while the dialog was open keeps its newer value.
  final changed = [
    for (final key in values.keys)
      if (values[key]!.trim() != opened[key]!.trim()) '$key=excluded.$key',
  ];
  await vault.db.execute(
    "INSERT INTO profile(id,name,pronouns,about) VALUES('every',?,?,?) ON CONFLICT(id) DO ${changed.isEmpty ? 'NOTHING' : 'UPDATE SET ${changed.join(',')}'}",
    [for (final value in values.values) value.trim()],
  );
  return true;
}

const figureSections = {
  'identity': 'Identity',
  'voice': 'Voice',
  'scene': 'Scene & world',
  'after-dark': 'After Dark',
  'prompt': 'Prompt',
};

// Draft identity, portrait and crop editing stays in this route until Save.
// The vault receives only the changes made against the opening snapshot;
// writing each keystroke to SQLite would turn Cancel into a misleading action
// and can publish half-edited identity or orphaned photos through sync.
// Prompt preview uses the real identity compiler rather than a second template.
class FigureEditor extends StatefulWidget {
  final Figure figure;
  final Vault vault;
  final bool creating;
  final String section;
  final String replyLanguage;
  final DateTime? birthday;
  const FigureEditor(
    this.vault,
    this.figure, {
    super.key,
    required this.creating,
    this.replyLanguage = '',
    this.birthday,
    this.section = 'identity',
  });
  @override
  State<FigureEditor> createState() => _FigureEditorState();
}

const _figureHints = {
  'soul':
      'Write to the Figure as “you.” You restore greenhouse glass. You kept the first pane you ever broke.',
  'appearance':
      'Give one visible detail. You push your glasses up with a knuckle when your hands are dirty.',
  'instincts':
      'Give a tell. You love a bad bet. You count the change twice anyway.',
  'relationship':
      'Name the people. You and Sam bought the shop together. Sam has the spare key.',
  'partner': 'Optional nickname. Defaults to your profile name.',
  'interaction':
      'Describe a habit. You offer a chair before you ask what went wrong.',
  'style':
      'Describe how they speak. Short sentences. Dry humor. When you worry, you get very precise.',
  'voiceExample':
      'Write their exact words. I said the hinge would hold. I made no promises about the door.',
  'thoughtVoice':
      'Try a private first-person line. I should have held the door. Of course I thought of that now.',
  'scene':
      'Use names and the present tense. Iris and Sam are closing the greenhouse. One pane is still missing.',
  'narration':
      'Write a first-person action between asterisks. *I catch the loose pane with my sleeve. The glass is cold through the cloth.*',
  'knowledge':
      'Say who knows. Sam saw the crack. Iris suspects frost but has never asked.',
  'lore':
      'Keywords | fact or regex:pattern | fact, one per line.\ngreenhouse, glasshouse | The north door sticks in winter.',
  'darkBody': 'Her fat white tits, soft belly and long legs.',
  'darkActs': 'Tit jobs, blowjobs, mating press.',
  'darkRoles':
      'I’m on top and she’s a loud bottom. Until then she can climb on me all she likes.',
  'darkKinks': 'She calls herself mama. Praise. A little rough.',
  'darkTalk': 'Eastern European looks, filthy mouth, Polish when she comes.',
};

// What each After Dark field does with the words, shown under the field.
const _figureHelp = {
  'darkBody':
      'This Figure leads with one of these and brings the rest along. Say it the way you would say it.',
  'darkActs': 'What this Figure goes for first when it starts on you.',
  'darkRoles':
      'Who is on top and who takes it once the fucking starts. Until then the Figure starts things itself.',
  'darkKinks':
      'Anything that sets the mood between the two of you: names, power, pace.',
  'darkTalk':
      'The look, the accent and the words you want to see and hear from this Figure.',
};

class _FigureEditorState extends State<FigureEditor>
    with PageOperation<FigureEditor> {
  Figure get f => widget.figure;
  // The opening values decide which fields this editor owns at save time.
  // Editable fields pass through the same normalization as [authored], so a
  // field the owner never touched cannot replace a newer value from elsewhere.
  late final Map<String, String> openedFields;
  @override
  void initState() {
    super.initState();
    openedFields = {
      for (final e in f.fields.entries)
        if (e.key != 'id') e.key: '${e.value}',
      ...authored,
    };
  }

  late final initialRules = replyRulesEditorText(f.replyRules);
  late final fields = {
    for (final MapEntry(:key, :value) in f.fields.entries)
      if (key != 'id' && key != 'sex')
        key: switch (key) {
          'name' => TextEditingController(text: '$value'),
          'partner' => TextEditingController(
            text: '$value'.toLowerCase() == 'you' ? '' : '$value',
          ),
          'replyRules' => TextEditingController(text: initialRules),
          _ => PromptController(text: '$value'),
        },
  };
  bool pickingPortrait = false;
  FigurePhoto? portrait;
  Map<PortraitVariant, Rect> portraitCrops = {};
  String? portraitProblem;
  late bool afterDark = f.afterDark, shareBirthday = f.shareBirthday;
  late bool realTime = f.realTime;
  late String sex = f.sex;
  late String section = widget.section;
  String loreSample = '';
  String lorePreview() {
    try {
      final matches = matchingLore(fields['lore']!.text, loreSample).toList();
      return matches.isEmpty ? 'No matching lore' : matches.join('\n');
    } on FormatException catch (e) {
      return e.message;
    }
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  String val(String key) => fields[key]!.text.trim();
  Map<String, String> get authored => {
    for (final key in fields.keys)
      if (key != 'replyRules') key: val(key),
    'partner': val('partner').isEmpty ? 'You' : val('partner'),
    'soul': fields['soul']!.text,
  };

  // Preview and Save consume the same draft fields.
  String preview() => figureIdentity(
    Figure.fromRow({
      'id': f.id,
      ...authored,
      'sex': sex,
      'userName': f.userName,
      'scenarioTitle': f.roomLabel,
      'pronouns': f.pronouns,
      'about': f.about,
      'afterDark': afterDark ? 'on' : '',
      'shareBirthday': shareBirthday ? 'on' : '',
      'realTime': realTime ? 'on' : '',
      // The compiled Figure for the mode the switch is in now. A draft that
      // moves the switch has none until it is saved and compiled.
      if (afterDark == f.afterDark) 'compiled': f.compiledRecord,
    }),
    replyLanguage: widget.replyLanguage,
    birthday: widget.birthday,
  );

  Widget field(String name) {
    final (label, lines) = figureFieldLabels[name]!;
    final hint = _figureHints[name];
    return Padding(
      padding: EdgeInsets.only(
        top: 4 + MediaQuery.textScalerOf(context).scale(12),
        bottom: 8,
      ),
      child: identifiedControl(
        'keep.figure.$name',
        TextField(
          key: ValueKey('edit-$name'),
          controller: fields[name],
          style: fields[name] is PromptController ? userWriting : null,
          minLines: lines,
          maxLines: lines == 1 ? 1 : lines + 4,
          decoration: InputDecoration(
            labelText: label,
            floatingLabelBehavior: hint == null
                ? null
                : FloatingLabelBehavior.always,
            alignLabelWithHint: lines > 1,
            hintText: hint,
            helperText: name == 'narration' && afterDark
                ? 'After Dark is on. This style applies when you turn it off.'
                : _figureHelp[name],
            helperMaxLines: 3,
            hintMaxLines: lines == 1 ? 1 : null,
            maintainHintSize: false,
          ),
        ),
      ),
    );
  }

  // A new photo, or none, starts without crops or a reported failure.
  void usePortrait(FigurePhoto? photo) => setState(() {
    portrait = photo;
    portraitCrops = {};
    portraitProblem = null;
  });

  Future<void> choosePortrait() async {
    setState(() {
      pickingPortrait = true;
      portraitProblem = null;
    });
    try {
      final selected = await pickFigurePhoto();
      if (mounted && selected != null) usePortrait(selected);
    } catch (_) {
      photoFailed();
    } finally {
      if (mounted) setState(() => pickingPortrait = false);
    }
  }

  Future<void> cropDraftPortrait(FigurePhoto selected) async {
    try {
      final edited = await editPortraitCrop(
        context,
        selected.bytes,
        portraitCrops,
      );
      if (mounted &&
          edited != null &&
          identical(selected.bytes, portrait?.bytes)) {
        setState(() => portraitCrops.addAll(edited));
      }
    } catch (_) {
      photoFailed();
    }
  }

  void photoFailed() {
    if (mounted) setState(() => portraitProblem = 'Could not open this photo.');
  }

  Widget portraitPicker() {
    final selected = portrait;
    final current = f.portrait;
    final unavailable = busy || pickingPortrait;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      onTap: unavailable ? null : choosePortrait,
      leading: ClipRRect(
        borderRadius: portraitCorners,
        child: SizedBox.square(
          dimension: 44,
          child: selected != null
              ? Image.memory(selected.bytes, cacheWidth: 132, fit: BoxFit.cover)
              : current != null
              ? AssetImageView(
                  widget.vault,
                  current,
                  width: 44,
                  fit: BoxFit.cover,
                )
              : const Icon(Icons.add_photo_alternate_outlined),
        ),
      ),
      title: Text(
        selected == null && current == null
            ? 'Add portrait'
            : 'Change portrait',
      ),
      subtitle: switch (portraitProblem ?? selected?.name) {
        final note? => Text(note, maxLines: 1, overflow: TextOverflow.ellipsis),
        null => null,
      },
      trailing: selected == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                actionIcon(
                  'Crop portrait',
                  Icons.crop,
                  unavailable ? null : () => cropDraftPortrait(selected),
                ),
                actionIcon(
                  'Undo portrait selection',
                  Icons.close,
                  unavailable ? null : () => usePortrait(null),
                ),
              ],
            ),
    );
  }

  // Save is only offered while no save or photo pick is running.
  Future<void> save() => attempt(() async {
    if (val('name').isEmpty) {
      throw const FormatException('Enter a Figure name.');
    }
    matchingLore(val('lore'), '').toList();
    final rules = fields['replyRules']!.text;
    await widget.vault.saveFigure(
      f.id,
      {
        ...authored,
        if (rules != initialRules) 'replyRules': replyRulesFromEditor(rules),
        if (sex != f.sex) 'sex': sex,
        if (afterDark != f.afterDark) 'afterDark': afterDark ? 'on' : '',
        if (shareBirthday != f.shareBirthday)
          'shareBirthday': shareBirthday ? 'on' : '',
        if (realTime != f.realTime) 'realTime': realTime ? 'on' : '',
      },
      expected: widget.creating ? null : f.soul,
      opened: widget.creating ? null : openedFields,
      portrait: portrait,
      crops: portraitCrops,
    );
    return f.id;
  });

  void selectSection(String id) {
    FocusScope.of(context).unfocus();
    setState(() => section = id);
  }

  String sectionAddress(String id) => widget.creating
      ? (id == 'identity' ? 'figure.create' : 'figure.create.$id')
      : 'figure.$id';

  @override
  Widget build(BuildContext context) {
    keepNavigation.sections(
      context,
      current: () => sectionAddress(section),
      saving: () => busy,
      choices: {
        for (final id in figureSections.keys)
          sectionAddress(id): () => selectSection(id),
      },
    );
    final editor = editorDialog(
      context,
      title: widget.creating ? 'Create a Figure' : 'Figure editor',
      problem: problem,
      save: busy || pickingPortrait ? null : save,
      fieldsKey: ValueKey(section),
      header: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: choiceBand(
          figureSections.keys,
          section,
          (id) => figureSections[id]!,
          selectSection,
          identifier: (id) => 'keep.figure.section.$id',
          compact: MediaQuery.sizeOf(context).width < 400,
        ),
      ),
      fields: [
        if (section == 'identity') ...[
          Row(
            spacing: 4,
            children: [
              Expanded(child: field('name')),
              for (final (value, label, symbol, color) in [
                ('male', 'Male', Icons.male, Colors.blue),
                ('female', 'Female', Icons.female, Colors.pink),
              ])
                identifiedControl(
                  'keep.figure.sex.$value',
                  IconButton.filledTonal(
                    tooltip: label,
                    isSelected: sex == value,
                    icon: Icon(
                      symbol,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? color.shade300
                          : color.shade800,
                    ),
                    onPressed: busy
                        ? null
                        : () => setState(() => sex = sex == value ? '' : value),
                  ),
                ),
            ],
          ),
          portraitPicker(),
          field('soul'),
          field('appearance'),
          field('instincts'),
          field('relationship'),
          field('partner'),
          switchRow(
            'Share my birthday',
            shareBirthday,
            (value) => setState(() => shareBirthday = value),
            detail: 'Month and day only',
            padding: EdgeInsets.zero,
          ),
          field('interaction'),
        ],
        if (section == 'voice') ...[
          field('style'),
          field('voiceExample'),
          field('thoughtVoice'),
          TextField(
            controller: fields['replyRules'],
            minLines: 3,
            maxLines: 10,
            autocorrect: false,
            enableSuggestions: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            decoration: const InputDecoration(
              labelText: 'Reply rules',
              hintText: 'very cold / freezing, icy\nliterally /',
              helperText:
                  'One rule per line. Put the word, phrase or regex before a slash and separate replacement choices with commas. Leave the slash last to remove the text. Replies may start typing a little later.',
              helperMaxLines: 5,
            ),
          ),
        ],
        if (section == 'scene') ...[
          if (f.roomLabel == null)
            switchRow(
              'Real date and time',
              realTime,
              (value) => setState(() => realTime = value),
              detail: 'This Figure sees when your messages were sent',
              padding: EdgeInsets.zero,
            ),
          field('scene'),
          field('narration'),
          field('knowledge'),
          field('lore'),
          TextFormField(
            initialValue: loreSample,
            decoration: const InputDecoration(
              labelText: 'Try a message against lore',
            ),
            onChanged: (v) => setState(() => loreSample = v),
          ),
          ValueListenableBuilder(
            valueListenable: fields['lore']!,
            builder: (_, _, _) => Text(lorePreview()),
          ),
        ],
        if (section == 'after-dark') ...[
          identifiedControl(
            'keep.figure.afterDark',
            switchRow(
              'After Dark',
              afterDark,
              (value) => setState(() => afterDark = value),
              detail:
                  'Porn is the reply. ${val('name').isEmpty ? 'This Figure' : val('name')} starts it, whatever you were talking about.',
              padding: EdgeInsets.zero,
            ),
          ),
          Text(
            'Tell this Figure what you like about it, in your own words. Each Figure has its own answers, and every field can stay empty. '
            '${afterDarkPairing(Figure.fromRow({'sex': sex, 'pronouns': f.pronouns}))}',
            style: technical,
          ),
          for (final name in afterDarkColumns) field(name),
        ],
        if (section == 'prompt') ...[
          Text(
            f.compiled != null && afterDark == f.afterDark
                ? soulOutdated(f)
                      ? 'The Actor reads the compiled Figure, written before your last saved edit. Open Soul Engine in Room tools to compile again or remove it. Each turn adds relevant memories, lore, directions and transcript.'
                      : 'The Actor reads the compiled Figure from the Soul Engine in place of your identity and voice fields. Each turn adds relevant memories, lore, directions and transcript.'
                : 'Figure prompt with your current edits. Each turn adds relevant memories, lore, directions and transcript.',
            style: technical,
          ),
          const SizedBox(height: 12),
          SelectableText.rich(promptSpan(preview())),
        ],
      ],
    );
    return PopScope(canPop: !busy, child: editor);
  }
}

class ModelEditor extends StatefulWidget {
  final Vault vault;
  final String scope;
  final String title;
  final ModelSettings initial;
  final bool following;
  final ModelRole role;
  const ModelEditor(
    this.vault,
    this.scope,
    this.title,
    this.initial, {
    super.key,
    this.following = false,
    this.role = ModelRole.actor,
  });
  @override
  State<ModelEditor> createState() => _ModelEditorState();
}

// Model settings are draft controls for a particular offering, not universal
// controls for the Figure. Switching provider/model may change supported
// reasoning, context and sampler settings. Keep the offering's own preference
// identity so returning to it restores choices without carrying incompatible
// controls from another model. The shared model and each Figure override are
// independent, including a deliberately unspecified temperature.
class _OfferingDraft {
  final String provider;
  String model, budget, capacity, temperature, effort;
  bool images, thinking;

  _OfferingDraft(ModelSettings saved, {String? ref, String? id})
    : provider = ref ?? saved.endpoint,
      model = id ?? saved.model,
      budget = '${saved.budget}',
      capacity = '${saved.capacity}',
      temperature = saved.temperature?.toString() ?? '',
      effort = saved.effort,
      images = saved.acceptsImages,
      thinking = !saved.pin.endsWith('no-thinking');

  void typeModel(String id) {
    model = id;
    effort = 'default';
    images = false;
    thinking = true;
  }

  ModelSettings settings(ProviderAccount? a) {
    if (a == null || model.trim().isEmpty) {
      throw const FormatException('Choose a configured provider and model.');
    }
    final cap = positive(capacity),
        out = positive(budget),
        temp = double.tryParse(temperature);
    if (cap == null ||
        out == null ||
        out >= cap ||
        (a.context != null && out >= a.context!)) {
      throw const FormatException(
        'Output must fit inside both model and account context limits.',
      );
    }
    if (temperature.isNotEmpty &&
        (temp == null || !temp.isFinite || temp < 0 || temp > 2)) {
      throw const FormatException('Temperature must be between 0 and 2.');
    }
    if (!a.config.efforts.contains(effort)) {
      throw const FormatException('Select a supported reasoning level.');
    }
    return ModelSettings(
      endpoint: provider,
      model: model.trim(),
      capacity: cap,
      budget: out,
      pin: [if (images) 'vision', if (!thinking) 'no-thinking'].join('-'),
      temperature: a.config.parameters.contains('temperature') ? temp : null,
      effort: effort,
    );
  }
}

class _ModelEditorState extends State<ModelEditor>
    with PageOperation<ModelEditor> {
  late var draft = _OfferingDraft(widget.initial);
  int fieldRevision = 0;
  List<ProviderAccount> accounts = [];
  ProviderAccount? get account =>
      accounts.where((a) => a.config.ref == draft.provider).firstOrNull;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      final rows = await ProviderAccount.all();
      if (mounted) setState(() => accounts = rows);
    } catch (e) {
      if (mounted) setState(() => problem = e.toString());
    }
  }

  Future<void> selectProvider(String ref) async {
    final next = _OfferingDraft(ModelSettings(endpoint: ref));
    setState(() {
      draft = next;
      fieldRevision++;
      problem = null;
    });
    // Suggest only what the account can send with its permissive hosts.
    final chosen = account!;
    final choices = (await recommendations(
      widget.vault,
      chosen.config.id,
      widget.role,
    ).first).where(chosen.offers).toList();
    if (mounted &&
        identical(next, draft) &&
        next.model.isEmpty &&
        choices.isNotEmpty) {
      setState(() {
        draft.model = choices.first;
        fieldRevision++;
      });
    }
  }

  Future<void> pick() async {
    final a = account!, opened = draft;
    final m = await dialog<CatalogModel>(
      context,
      (_) => ModelPicker(a, widget.vault, widget.role),
      name: 'model.catalog',
    );
    if (m == null || !mounted) return;
    var next = opened;
    if (m.id != opened.model) {
      final scope = widget.role.scope(widget.scope);
      final row = await widget.vault.db.getOptional(
        'SELECT value FROM preferences WHERE key=?',
        [modelPreference(scope, a.config.ref, m.id)],
      );
      // The picker and the preference read can both outlive their opening draft.
      // A later provider selection owns the controls even if this older read
      // finishes last.
      if (!mounted || !identical(opened, draft)) return;
      final saved = row == null
          ? ModelSettings(
              endpoint: a.config.ref,
              model: m.id,
              capacity: m.context ?? 16384,
              // A compiled Figure with its reasoning runs far past a reply.
              budget: widget.role == ModelRole.soul ? soulOutputBudget : 4300,
              pin: m.vision == true ? 'vision' : '',
            )
          : ModelSettings.from(jsonDecode(row['value']));
      next = _OfferingDraft(saved, ref: a.config.ref, id: m.id);
    }
    // Re-selecting the open model keeps unsaved controls. A remembered model
    // uses this role's settings, bounded by the account and current catalog.
    final cap = int.tryParse(next.capacity) ?? m.context ?? 16384;
    final ceiling = a.context != null && a.context! < cap ? a.context! : cap;
    next.capacity = cap.toString();
    if (ceiling > 1) {
      final budget = int.tryParse(next.budget) ?? 4300;
      next.budget = budget.clamp(1, ceiling - 1).toString();
    }
    next.thinking = m.thinking ?? true;
    if (!next.thinking || !a.config.efforts.contains(next.effort)) {
      next.effort = 'default';
    }
    setState(() {
      draft = next;
      fieldRevision++;
    });
  }

  Future<void> save() => attempt(() async {
    await widget.vault.saveModel(
      widget.scope,
      draft.settings(account),
      role: widget.role,
    );
    return true;
  });

  @override
  Widget build(BuildContext context) {
    final a = account;
    final browse = a != null && a.config.json.containsKey('discovery');
    Future<void> manageProviders() async {
      await openProviders(context, widget.vault);
      if (mounted) await reload();
    }

    Future<void> browseModels() => run('Browse models', pick);
    keepNavigation.links(context, {
      'providers': manageProviders,
      if (browse && !busy) 'model.catalog': browseModels,
    });
    return editorDialog(
      context,
      title: widget.title,
      fieldsKey: ValueKey(fieldRevision),
      problem: problem,
      save: busy ? null : save,
      fields: [
        if (widget.scope != everyFigureId)
          actionRow(
            widget.following ? 'Following Every Figure' : 'Figure override',
            null,
            detail: 'Save to use these settings for this Figure.',
            trailing: widget.following
                ? null
                : actionButton(
                    'Use default',
                    busy
                        ? null
                        : () => attempt(() async {
                            await widget.vault.useDefault(
                              widget.scope,
                              role: widget.role,
                            );
                            return true;
                          }),
                  ),
          ),
        if (a == null && draft.model.isNotEmpty)
          actionRow(
            'Reassign ${draft.model}',
            null,
            icon: Icons.link_off,
            detail: [
              draft.provider,
              widget.initial.pin,
            ].where((s) => s.isNotEmpty).join(' · '),
          ),
        if (accounts.isNotEmpty)
          identifiedControl(
            'keep.model.provider',
            optionField(
              'Provider',
              a?.config.ref,
              accounts.map((p) => p.config.ref),
              selectProvider,
              expanded: true,
              display: (v) =>
                  accounts.firstWhere((p) => p.config.ref == v).label,
            ),
          ),
        actionRow(
          'Manage providers',
          manageProviders,
          trailing: const Icon(Icons.settings_outlined),
        ),
        if (a != null) ...[
          if (browse)
            identifiedControl(
              'keep.model.browse',
              actionRow(
                'Browse models',
                busy ? null : browseModels,
                icon: Icons.search,
                detail: a.config.name,
              ),
            ),
          draftField(
            'keep.model.id',
            'Model ID',
            draft.model,
            (id) => setState(() => draft.typeModel(id)),
          ),
          if (draft.thinking && a.config.efforts.length > 1)
            optionField(
              'Reasoning',
              a.config.efforts.contains(draft.effort) ? draft.effort : null,
              a.config.efforts,
              (v) => setState(() => draft.effort = v),
              display: (v) => v == 'default' ? 'Provider default' : v,
            ),
          ExpansionTile(
            title: const Text('Generation settings'),
            subtitle: Text(
              '${draft.budget} output · ${draft.capacity} context',
            ),
            children: [
              draftField(
                'keep.model.budget',
                'Completion token budget',
                draft.budget,
                (v) => draft.budget = v,
              ),
              draftField(
                'keep.model.capacity',
                'Model context (tokens)',
                draft.capacity,
                (v) => draft.capacity = v,
              ),
              if (a.config.parameters.contains('temperature'))
                draftField(
                  'keep.model.temperature',
                  'Temperature',
                  draft.temperature,
                  (v) => draft.temperature = v,
                ),
              switchRow(
                'Model accepts images',
                draft.images,
                (v) => setState(() => draft.images = v),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

const _horizons = ['Weekly', 'Season', 'Lifetime'];
List<DropdownMenuItem<String>> _choices(List<String> values) => [
  for (final v in values) DropdownMenuItem(value: v, child: Text(v)),
];

// This library is a live view of committed memories. A one-shot initial query
// once left a fresh Galaxy showing an empty library after successful writes;
// the subscription fixed additions and forgetting (VERIFICATION.md). Saving,
// pinning, retirement and forgetting have different meanings for retrieval and
// erase; do not treat a missing row as permission to recreate it from a stale editor.
class MemoriesPage extends StatefulWidget {
  final Figure figure;
  final Vault vault;
  final Conversation session;
  final VaultSync sync;
  const MemoriesPage(
    this.vault,
    this.figure,
    this.session,
    this.sync, {
    super.key,
  });
  @override
  State<MemoriesPage> createState() => _MemoriesPageState();
}

class _MemoriesPageState extends State<MemoriesPage> {
  bool suggesting = false, pinnedOnly = false;
  String query = '', sort = 'Pinned first', horizonFilter = 'All';
  // The outcome or the failure is reported the same way.
  Future<void> suggest() async {
    setState(() => suggesting = true);
    final outcome = await widget.session
        .reflect(widget.figure.id, widget.sync, memoryOnly: true)
        .then<Object>((summary) => summary, onError: (Object e) => e);
    if (!mounted) return;
    setState(() => suggesting = false);
    notify(context, outcome);
  }

  // Promise and correction reviews can start with the original speaker's
  // wording. Keep this potentially large text in the library query alone.
  // Local saves, Director writes, and sync all change this library. Observe
  // the commit itself so an open page cannot retain an earlier empty result.
  late final entries = widget.vault.db
      .watch(
        """
      SELECT m.*, CASE WHEN m.kind IN ('Promise','Correction') THEN
        (SELECT group_concat(msg.body, char(10)) FROM json_each(m.sources) src
         JOIN messages msg ON msg.id=src.value AND msg.figure=m.figure)
        END AS original FROM memories m WHERE m.figure=? ORDER BY m.pinned DESC,m.rowid DESC""",
        parameters: [widget.figure.id],
      )
      .map(
        (rows) => [
          // Fold case and accents once per commit, not on every keystroke.
          for (final row in rows)
            (
              memory: Memory.fromRow(row),
              text: searchText(
                '${row['kind']} ${row['body']} ${row['chapter']} ${row['original'] ?? ''}',
              ),
              body: searchText(row['body']),
            ),
        ],
      );
  Future<void> edit([Memory? m]) async {
    var body = m?.body ?? '',
        kind = m?.kind ?? Memory.kinds.first,
        trigger = m?.trigger ?? '',
        sample = '',
        horizon = m?.horizon ?? 'Weekly',
        chapter = m?.chapter ?? '',
        retired = m?.retired ?? false;
    String regexPreview() {
      if (trigger.isEmpty) return '';
      try {
        final pattern = RegExp(trigger, caseSensitive: false, unicode: true);
        return pattern.hasMatch(sample) ? 'Matches' : 'No match';
      } on FormatException catch (e) {
        return e.message;
      }
    }

    final save = await editDraft<bool>(
      context,
      m == null ? 'Add memory' : 'Edit memory',
      fields: (context, change, _) => [
        draftField(
          'keep.memory.body',
          'Memory',
          body,
          (v) => body = v,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
        ),
        optionField(null, kind, Memory.kinds, (v) => kind = v),
        optionField('Horizon', horizon, _horizons, (v) => horizon = v),
        draftField(
          'keep.memory.chapters',
          'Chapters (one per line)',
          chapter,
          (v) => chapter = v,
          maxLines: 3,
        ),
        draftField(
          'keep.memory.trigger',
          'Retrieval regex (optional)',
          trigger,
          (v) => change(() => trigger = v),
        ),
        if (trigger.isNotEmpty)
          draftField(
            'keep.memory.sample',
            'Try a message',
            sample,
            (v) => change(() => sample = v),
            helper: regexPreview(),
          ),
        if (m != null)
          ..._sourceLinks(context, widget.vault, widget.figure.id, m),
        switchRow('Retired', retired, (v) => change(() => retired = v)),
      ],
      accept: () =>
          body.trim().isNotEmpty &&
              (trigger.isEmpty ||
                  ['Matches', 'No match'].contains(regexPreview()))
          ? true
          : null,
    );
    if (save != true) return;
    final saved = await widget.vault.saveMemory(
      widget.figure.id,
      id: m?.id,
      kind: kind,
      body: body.trim(),
      trigger: trigger,
      horizon: horizon,
      chapter: distinctLines(chapter),
      retired: retired,
    );
    if (!saved && mounted) {
      notify(context, 'This memory was deleted while you were editing.');
    }
  }

  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(
      title: Text('Memory · ${widget.figure.name}'),
      actions: [
        actionIcon(
          'Suggest a memory from recent conversation',
          Icons.auto_awesome_outlined,
          suggesting ? null : suggest,
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton(
      onPressed: edit,
      tooltip: 'Add memory',
      child: const Icon(Icons.add),
    ),
    body: watchData(entries, (rows) {
      if (rows.isEmpty) {
        return const Center(child: Text('No memories yet.'));
      }
      final matches = rows
          .where(
            (e) =>
                (!pinnedOnly || e.memory.pinned) &&
                (horizonFilter == 'All' || e.memory.horizon == horizonFilter) &&
                e.text.contains(query),
          )
          .toList();
      if (sort == 'Alphabetical') {
        matches.sort((a, b) => a.body.compareTo(b.body));
      }
      if (sort == 'Chapter') {
        matches.sort((a, b) => a.memory.chapter.compareTo(b.memory.chapter));
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 84),
        itemCount: matches.length + 1,
        itemBuilder: (_, index) {
          if (index == 0) {
            return formSection(
              [
                TextField(
                  decoration: const InputDecoration(
                    hintText: 'Find a memory',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) =>
                      setState(() => query = searchText(v.trim())),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('Pinned'),
                      selected: pinnedOnly,
                      onSelected: (v) => setState(() => pinnedOnly = v),
                    ),
                    DropdownButton<String>(
                      value: horizonFilter,
                      items: _choices(['All', ..._horizons]),
                      onChanged: (v) => setState(() => horizonFilter = v!),
                    ),
                    DropdownButton<String>(
                      value: sort,
                      items: _choices([
                        'Pinned first',
                        'Alphabetical',
                        'Chapter',
                      ]),
                      onChanged: (v) => setState(() => sort = v!),
                    ),
                  ],
                ),
                if (matches.isEmpty) const Text('No matching memories.'),
              ],
              spacing: controlGap,
              padding: const EdgeInsets.only(bottom: controlGap),
            );
          }
          final m = matches[index - 1].memory;
          final remove = actionIcon(
            'Delete memory',
            Icons.delete_outline,
            () async {
              if (await confirm(context, 'Delete this memory?')) {
                await widget.vault.deleteMemory(widget.figure.id, m.id);
              }
            },
          );
          final pin = IconButton(
            isSelected: m.pinned,
            tooltip: m.pinned ? 'Unpin memory' : 'Pin memory',
            icon: const Icon(Icons.push_pin_outlined),
            selectedIcon: const Icon(Icons.push_pin),
            onPressed: () => widget.vault
                .setMemoryPin(widget.figure.id, m.id, !m.pinned)
                .catchError((Object e) {
                  if (context.mounted) notify(context, e);
                }),
          );
          final content = formSection([
            Text(m.body, style: reading),
            Text(
              [
                m.kind,
                m.horizon,
                if (m.chapter.isNotEmpty) m.chapter,
                if (m.retired) 'Retired',
              ].join(' · '),
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: muted),
            ),
            if (m.horizon != 'Lifetime')
              for (final name in const LineSplitter().convert(m.chapter))
                actionButton('Close $name', () async {
                  if (await confirm(
                    context,
                    'Move chapter “$name” to Lifetime?',
                    action: 'Close chapter',
                  )) {
                    await widget.vault.db.execute(
                      "UPDATE memories SET horizon='Lifetime' WHERE figure=? AND instr(char(10)||chapter||char(10),char(10)||?||char(10))>0",
                      [widget.figure.id, name],
                    );
                  }
                }),
          ], spacing: 4);
          return Card(
            child: InkWell(
              borderRadius: curve,
              onTap: () => edit(m),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: LayoutBuilder(
                  builder: (_, box) {
                    final narrow = box.maxWidth < 480;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Expanded(child: content),
                        Wrap(
                          direction: narrow ? Axis.vertical : Axis.horizontal,
                          spacing: 4,
                          children: narrow ? [pin, remove] : [remove, pin],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
        },
      );
    }),
  );
}

const requestTabs = {'prompt': 'Prompt', 'reply': 'Reply', 'trace': 'Trace'};

class Inspector extends StatefulWidget {
  final Conversation session;
  final String initialTab;
  const Inspector(this.session, {this.initialTab = 'prompt', super.key});
  @override
  State<Inspector> createState() => _InspectorState();
}

class _InspectorState extends State<Inspector> {
  Inference? selected;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final records = widget.session.evidence;
      final e = records.contains(selected) ? selected : records.lastOrNull;
      if (e == null) {
        keepNavigation.sections(
          context,
          current: () => 'last-request',
          choices: const {},
        );
      }
      return ReadingPage(
        appBar: PageBar(
          title: const Text('Last Request'),
          actions: [
            if (records.length > 1)
              PopupMenuButton<Inference>(
                tooltip: 'Request history',
                icon: const Icon(Icons.history),
                onSelected: (r) => setState(() => selected = r),
                itemBuilder: (_) => [
                  for (final r in records.reversed)
                    CheckedPopupMenuItem(
                      value: r,
                      checked: r == e,
                      child: Text(
                        '${TimeOfDay.fromDateTime(r.started).format(context)} · ${r.operation}',
                      ),
                    ),
                ],
              ),
            if (e != null)
              PopupMenuButton<String>(
                tooltip: 'Evidence options',
                onSelected: (_) {
                  selected = null;
                  widget.session.forgetEvidence();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'clear',
                    child: Text('Clear session evidence'),
                  ),
                ],
              ),
          ],
        ),
        body: e == null
            ? const Center(child: Text('No requests in this session.'))
            : _RequestDetails(
                e,
                widget.session.vault,
                widget.initialTab,
                key: ObjectKey(e),
              ),
      );
    },
  );
}

class _RequestDetails extends StatefulWidget {
  final Inference record;
  final Vault vault;
  final String initialTab;
  const _RequestDetails(this.record, this.vault, this.initialTab, {super.key});
  @override
  State<_RequestDetails> createState() => _RequestDetailsState();
}

class _RequestDetailsState extends State<_RequestDetails> {
  late final Map<String, dynamic> request = jsonDecode(widget.record.request);
  late final messages = [
    if (request['system'] != null)
      {'role': 'system', 'content': request['system']},
    if (request['systemInstruction'] case {'parts': final parts})
      {'role': 'system', 'content': parts},
    for (final item in request['contents'] ?? [])
      {'role': item['role'], 'content': item['parts']},
    ...?(request['messages'] ?? request['input']) as List?,
  ];

  String promptContent(dynamic content) => content is List
      ? content
            .map(
              (part) => part['text'] ?? '[${part["type"]} · see exact request]',
            )
            .join('\n')
      : content.toString();

  @override
  Widget build(BuildContext context) {
    final e = widget.record;
    final block = context.detail;
    const inset = EdgeInsets.all(8);
    final prompt = ListView.builder(
      padding: inset,
      itemCount: 1 + messages.length,
      itemBuilder: (_, i) {
        if (i == 0) return block('Exact request', e.request, .raw);
        final message = messages[i - 1];
        return block(
          message['role'].toString().toUpperCase(),
          promptContent(message['content']),
          .prompt,
        );
      },
    );
    return DefaultTabController(
      length: requestTabs.length,
      initialIndex: requestTabs.keys
          .toList()
          .indexOf(widget.initialTab)
          .clamp(0, requestTabs.length - 1),
      child: ListenableBuilder(
        listenable: e,
        child: prompt,
        builder: (context, prompt) {
          final controller = DefaultTabController.of(context);
          final ids = [
            'last-request',
            'last-request.reply',
            'last-request.trace',
          ];
          keepNavigation.sections(
            context,
            current: () => ids[controller.index],
            choices: {
              for (final (i, id) in ids.indexed)
                id: () => controller.animateTo(i),
            },
          );
          return formSection([
            ListTile(
              title: Text(
                e.model ?? request['model'] ?? 'Model request',
                style: heading.copyWith(fontSize: 20),
              ),
              subtitle: Text(
                [
                  e.operation,
                  if (e.status != null) 'HTTP ${e.status}',
                  ?e.provider,
                  if (e.elapsed != null) '${e.elapsed} ms',
                  ?e.finish,
                ].join(' · '),
                style: technical,
              ),
            ),
            TabBar(
              tabs: [
                for (final tab in requestTabs.entries)
                  Semantics(
                    identifier: 'keep.request.${tab.key}',
                    child: Tab(text: tab.value),
                  ),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  prompt!,
                  ListView(
                    padding: inset,
                    children: [
                      if (e.error case final failure?)
                        block('Failure', failure),
                      if ((e.visible ?? (e.error == null ? e.preview : null))
                          case final reply?)
                        block('Visible reply', reply)
                      else if (e.error == null)
                        const ListTile(title: Text('Waiting for the reply…')),
                      if (e.response case final response?)
                        block('Raw response', response, .raw),
                      if (e.saved case final saved?) block('Storage', saved),
                    ],
                  ),
                  Builder(
                    builder: (_) => ListView(
                      padding: inset,
                      children: [
                        block(
                          'Dispatch',
                          [
                            e.endpoint,
                            for (final key in [
                              'provider',
                              'reasoning',
                              'reasoning_effort',
                              'temperature',
                              'max_tokens',
                              'max_completion_tokens',
                            ])
                              if (request.containsKey(key))
                                '$key  ${jsonEncode(request[key])}',
                          ].join('\n'),
                          .exact,
                        ),
                        block(
                          'Timing',
                          [
                            for (final (label, ms) in [
                              ('Preparation', e.preparationMs),
                              ('Connection', e.connectionMs),
                              ('Headers', e.headersMs),
                              ('Account queue', e.queueMs),
                              (
                                'First visible content (including queue)',
                                e.firstTextMs,
                              ),
                              ('Last byte', e.receiveMs),
                            ])
                              if (ms != null) '$label  $ms ms',
                          ].join('\n'),
                        ),
                        if (e.usage != null)
                          block(
                            'Usage and cost',
                            const JsonEncoder.withIndent('  ').convert(e.usage),
                            .exact,
                          ),
                        if (e.retrieved.isNotEmpty)
                          const ListTile(title: Text('Retrieved memories')),
                        for (final m in e.retrieved) ...[
                          block(m.kind, '${m.body}\nSource ${m.id}'),
                          ..._sourceLinks(context, widget.vault, e.figure, m),
                        ],
                        if (e.recollection case final note?)
                          block('Recollection', note),
                        if (e.changes.isNotEmpty)
                          block('Transformations', e.changes.join('\n')),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ], align: CrossAxisAlignment.stretch);
        },
      ),
    );
  }
}

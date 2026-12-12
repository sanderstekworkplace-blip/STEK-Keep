import 'package:material_ui/material_ui.dart';
import 'keep_menu.dart';
import 'keyboard_shortcuts.dart';
import 'navigation.dart';
import 'vault.dart' show narratorAsides;

class ComposerMenu extends StatelessWidget {
  const ComposerMenu({
    required this.draft,
    required this.directing,
    required this.toggleMode,
    required this.attachDocument,
    required this.acceptsImages,
    required this.attachPicture,
    required this.addAside,
    required this.screens,
    super.key,
  });

  final TextEditingController draft;
  final bool directing, acceptsImages;
  final VoidCallback? toggleMode, attachDocument, attachPicture, addAside;
  final KeepDestinations screens;

  @override
  Widget build(BuildContext context) => KeepMenu(
    id: 'keep.room.composer-menu',
    tooltip: 'Composer menu',
    icon: ValueListenableBuilder<TextEditingValue>(
      valueListenable: draft,
      builder: (_, value, _) => Badge(
        isLabelVisible: narratorAsides.hasMatch(value.text),
        backgroundColor: Theme.of(context).colorScheme.primary,
        child: const Icon(Icons.add),
      ),
    ),
    sections: [
      [
        KeepMenuAction(
          'Director mode',
          Icons.movie_outlined,
          toggleMode,
          id: 'keep.room.director-mode',
          toggled: directing,
          shortcut: KeepShortcut.director.keys.join('+'),
        ),
        KeepMenuAction('Attach a document', Icons.attach_file, attachDocument),
        if (acceptsImages)
          KeepMenuAction(
            'Attach a picture',
            Icons.image_outlined,
            attachPicture,
            id: 'keep.room.attach-image',
          ),
        KeepMenuAction(
          'Create What If',
          Icons.call_split,
          screens['what-if.create'],
          id: 'keep.room.create-what-if',
        ),
      ],
      [
        KeepSubmenu('Conversation', Icons.forum_outlined, [
          if (!directing)
            KeepMenuAction('Add narrator aside', Icons.edit_note, addAside),
          KeepMenuAction(
            'Scene & narration',
            Icons.theater_comedy_outlined,
            screens['figure.scene'],
          ),
          KeepMenuAction(
            'Conversation history',
            Icons.history,
            screens['history'],
          ),
          KeepMenuAction(
            'Last Request',
            Icons.receipt_long_outlined,
            screens['last-request'],
          ),
        ]),
        KeepSubmenu('Models', Icons.tune, [
          KeepMenuAction(
            'Actor model',
            Icons.person_outline,
            screens['figure.actor'],
          ),
          KeepMenuAction(
            'Director model',
            Icons.movie_outlined,
            screens['figure.director'],
          ),
          KeepMenuAction(
            'Soul model',
            Icons.auto_awesome_outlined,
            screens['figure.soul'],
          ),
        ]),
        KeepMenuAction('Room tools', Icons.more_horiz, screens['tools']),
      ],
    ],
  );
}

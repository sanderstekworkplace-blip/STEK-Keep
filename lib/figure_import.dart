import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite_async/sqlite_async.dart';
import 'appearance.dart';
import 'figure_file.dart';
import 'vault.dart';

// Name collision is a review decision, not identity matching. A Figure's
// display name is not its primary key. Import creates a separate Figure with
// new IDs and the displayed content; a peer can add a namesake between preview
// and Save, so the transaction checks again instead of overwriting the peer.
class ImportFigurePage extends StatefulWidget {
  final Vault vault;
  const ImportFigurePage(this.vault, {super.key});
  @override
  State<ImportFigurePage> createState() => _ImportFigurePageState();
}

Future<bool> _taken(SqliteReadContext db, String name) async =>
    await db.getOptional(
      'SELECT id FROM figures WHERE name=? COLLATE NOCASE LIMIT 1',
      [name],
    ) !=
    null;

class _ImportFigurePageState extends State<ImportFigurePage>
    with PageOperation<ImportFigurePage> {
  String? fileName;
  EditableFigure? figure;
  bool collision = false;

  Future<void> pick() => run('Reading the selected export…', () async {
    fileName = null;
    final picked = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'Keep Figure ZIP',
          extensions: ['zip'],
          mimeTypes: ['application/zip', 'application/x-zip-compressed'],
        ),
      ],
    );
    if (!mounted || picked == null) return;
    setState(() => fileName = picked.name);
    final card = await EditableFigure.read(picked.path);
    final matches = await _taken(widget.vault.db, card.name);
    if (!mounted) return;
    figure = card;
    collision = matches;
  });

  // A peer can create a namesake while the preview is open.
  Future<void> save() => attempt(
    () => widget.vault.db.writeTransaction((tx) async {
      final f = figure!;
      if (!collision && await _taken(tx, f.name)) {
        collision = true;
        throw StateError(
          'A Figure with this name was just added. You can import a separate copy.',
        );
      }
      // A copy takes the first free "(copy)", "(copy 2)", … name.
      var name = f.name, n = 0;
      while (collision && (n == 0 || await _taken(tx, name))) {
        name = ++n == 1 ? '${f.name} (copy)' : '${f.name} (copy $n)';
      }
      return f.insert(tx, name);
    }),
  );

  @override
  Widget build(BuildContext context) {
    final f = figure;
    return PopScope(
      canPop: !busy,
      child: ReadingPage(
        appBar: PageBar(title: const Text('Import Figure')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (fileName != null) Text(fileName!, style: technical),
            if (busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
              if (fileName != null) Text(working!),
            ],
            if (f == null && !busy) ...[
              const Text('Choose a Keep Figure ZIP.'),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: actionButton(
                  'Choose file',
                  pick,
                  button: FilledButton.icon,
                  icon: Icons.folder_open,
                ),
              ),
            ],
            if (f != null) ...[
              if (f.assets.where((a) => a.portrait).firstOrNull
                  case final photo?)
                SizedBox(
                  height: 144,
                  child: Image.memory(
                    photo.bytes,
                    fit: BoxFit.contain,
                    cacheHeight: 288,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
              const SizedBox(height: 12),
              Text(f.name, style: heading.copyWith(fontSize: 24)),
              if (f.soul.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    f.soul,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (f.assets.isNotEmpty)
                ExpansionTile(
                  title: Text('Included files (${f.assets.length})'),
                  children: [
                    for (final asset in f.assets) actionRow(asset.name, null),
                  ],
                ),
              if (collision)
                const Text(
                  'A Figure with this name already exists. Import a separate copy or go back to keep the existing Figure.',
                ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: actionButton(
                  collision ? 'Import separate copy' : 'Import and open',
                  busy ? null : save,
                  button: FilledButton.icon,
                ),
              ),
            ],
            if (problem != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SelectableText(problem!),
              ),
          ],
        ),
      ),
    );
  }
}

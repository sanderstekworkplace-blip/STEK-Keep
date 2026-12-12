import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart' show compute;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite_async/sqlite_async.dart';
import 'figure_card.dart';
import 'vault.dart';
import 'reply_rules.dart';

// Export and import enforce the same bounds so every archive Keep writes is
// an archive Keep can read. The card text has its own smaller cap.
const _mib = 1024 * 1024;
const figureEntryLimit = 32 * _mib;
const figureArchiveLimit = 512 * _mib;
const _cardLimit = 8 * _mib;
const _entryCountLimit = 4096; // Includes the card itself.
// Identity is parsed explicitly; remaining authored fields use the shared field map.
const _cardIdentity = {'id', 'name', 'soul'};

// Imported legacy files can contain more than pictures and source documents.
// This list identifies legacy conversation artifacts which must not travel
// with an editable card. When adding a legacy record kind, review the paired
// history erase logic in vault.dart: a record omitted there might outlive the
// transcript; one wrongly exported here would be disclosed with a character.
const conversationRecordPrefixes = [
  'canonical.',
  'reply.',
  'card.',
  'inner.',
  'reflection.',
  'recall.',
  'memory.',
  'diary.',
  'maintenance.',
  'turn.',
  'recovery.turns',
  'wire.edits',
  'scene.bodies',
  'whatif.private.',
  'whatif.event.',
  'whatif.branch.',
  'whatif.scene.cursor',
];

// The one file an editable archive may hold beside its card and the album
// files the card lists. Export writes it only when the owner ticks the box
// for that export. Import never reads it and a card cannot list it, so a
// conversation never enters a vault through a Figure ZIP. Keep before this
// file existed refuses a ZIP that holds it ("files unaccounted for").
const figureTranscriptName = 'Conversation transcript.txt';

/// The open conversation as text a person can read. [path] is the selected
/// branch, oldest first; [omitted] holds the user message of each exchange
/// left out of future replies.
///
/// What is written is what the two of them said on that path. A user's
/// `((reply direction))` is an instruction to the model, so it is removed; a
/// turn that was nothing else leaves no line. An exchange the owner left out
/// of future replies stays out and is marked, so the gap is not hidden.
/// Attachments are named neither by file nor by content. The owner's profile
/// name is not in an editable Figure, so their lines are headed "You".
String writeTranscript(
  Figure f,
  List<Message> path,
  Set<String> omitted,
  DateTime now,
) {
  final out = StringBuffer();
  var written = 0;
  for (final m in path) {
    if (omitted.contains(m.id)) {
      out.write(
        '[An exchange left out of future replies is not included.]\n\n',
      );
      continue;
    }
    if (m.role == 'assistant' && omitted.contains(m.parent)) continue;
    final text = m.publicText.trim();
    if (text.isEmpty && m.files.isEmpty) continue;
    out.write(
      '${m.directed
          ? 'Director'
          : m.role == 'user'
          ? 'You'
          : f.name}:\n',
    );
    if (m.files.isNotEmpty) out.write('[Attached file not included.]\n');
    if (text.isNotEmpty) out.write('$text\n');
    out.write('\n');
    written++;
  }
  final day =
      '${now.year}-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}';
  return 'Conversation with ${f.name}\n'
      'Written by Keep on $day.\n\n'
      'This is the conversation that was open when the Figure was exported: '
      '${written == 1 ? '1 message' : '$written messages'}. Other branches, '
      'earlier versions of revised or regenerated messages, attachments, '
      'reply directions, exchanges left out of future replies, memories and '
      'the diary are not in this file. Keep '
      'does not read this file when the ZIP is imported.\n\n'
      '${out.toString().trimRight()}\n';
}

// The editable archive is a publication format, not a disguised vault export.
// It carries authored text and album material, not a user's entire relationship,
// diary/history or personal device configuration. The previous Tavern-style
// JSON writer was replaced with a readable YAML card in 3.2.0; retain its reader
// for existing archives. Any new portable field needs an explicit decision here
// and in figure_card.dart, rather than copying the database row verbatim.
// [transcript] is that decision for the open conversation: off unless the
// owner asks for it on this export, and then one text file, never a record.
Future<Uint8List> encodeFigure(
  Vault vault,
  Figure selected, {
  bool transcript = false,
}) async {
  // Read identity and its photos at one revision.
  final archive = await vault.db.readTransaction((tx) async {
    final f = await vault.figure(selected.id, snapshot: tx);
    final archive = Archive();
    final eligible =
        "FROM assets WHERE figure=? AND (kind IN ('photo','Original document','Figure source') OR kind='legacy record' AND NOT (${conversationRecordPrefixes.map((_) => 'name GLOB ?').join(' OR ')}))";
    final args = [f.id, ...conversationRecordPrefixes.map((p) => '$p*')];
    // SQLite can read a BLOB length from its record header. Reject an
    // oversized album before transferring its payload to the Dart isolate.
    // The single MAX also selects the name of an entry of that size.
    final sizes = await tx.get(
      'SELECT count(*) AS entries, max(length(body)) AS largest, name, total(length(body)) AS bytes $eligible',
      args,
    );
    if ((sizes['entries'] as int) >= _entryCountLimit) {
      throw StateError(
        'This Figure has too many files for one editable export.',
      );
    }
    // Enforce the importer's bounds before writing an archive Keep itself
    // would refuse to open. The owner keeps the full Figure in the vault.
    if ((sizes['largest'] as int? ?? 0) > figureEntryLimit) {
      throw StateError(
        '“${sizes['name']}” exceeds the 32 MiB per-file limit for editable '
        'exports. Remove it from the album or share an encrypted vault '
        'backup instead.',
      );
    }
    final total = sizes['bytes'] as num;
    if (total > figureArchiveLimit) throw StateError(_archiveTooLarge);
    final photos = await tx.getAll(
      'SELECT id,kind,name,body $eligible ORDER BY rowid',
      args,
    );
    final pictures = <CardPhoto>[];
    for (final row in photos) {
      final body = row['body'] as Uint8List;
      final kind = row['kind'] as String, name = row['name'] as String;
      final path = 'photos/${pictures.length}${_extension(body, kind, name)}';
      archive.addFile(ArchiveFile.bytes(path, body));
      pictures.add((
        file: path,
        kind: kind,
        name: name,
        portrait: row['id'] == f.portrait,
      ));
    }
    final overrides = {
      for (final role in [ModelRole.director, ModelRole.soul])
        role.card: await tx.getOptional(
          'SELECT * FROM ${role.table} WHERE id=? AND model IS NOT NULL',
          [f.id],
        ),
    };
    final card = utf8.encode(
      writeFigureCard(
        FigureCard(
          {
            for (final MapEntry(:key, :value) in f.fields.entries)
              if (key != 'id') key: value as String,
          },
          pictures,
          {
            if (!f.followsDefault)
              'route': isProviderRef(f.route.endpoint)
                  ? f.route.fields
                  : {...f.route.fields, ...privateConnection},
            for (final MapEntry(key: role, value: row) in overrides.entries)
              if (row != null && isProviderRef(row['endpoint']))
                role: ModelSettings.from(row).fields,
          },
        ),
      ),
    );
    // The importer counts the card in the expansion total and caps it
    // separately.
    if (card.length > _cardLimit) {
      throw StateError(
        'This Figure’s text exceeds the 8 MiB editable card limit. Share an '
        'encrypted vault backup instead.',
      );
    }
    var size = total + card.length;
    if (transcript) {
      // The same snapshot as the card: the branch that is open now, and the
      // exchanges left out of it.
      final text = utf8.encode(
        writeTranscript(f, await vault.history(f.id, f.head, snapshot: tx), {
          for (final r in await tx.getAll(
            'SELECT id FROM omissions WHERE figure=?',
            [f.id],
          ))
            r['id'] as String,
        }, DateTime.now()),
      );
      if (text.length > figureEntryLimit) {
        throw StateError(
          'This conversation exceeds the 32 MiB per-file limit for editable '
          'exports. Export the Figure without the transcript.',
        );
      }
      size += text.length;
      archive.addFile(ArchiveFile.bytes(figureTranscriptName, text));
    }
    if (size > figureArchiveLimit) throw StateError(_archiveTooLarge);
    archive.addFile(ArchiveFile.bytes(figureCardName, card));
    return archive;
  });
  // A closure in this scope can capture the transaction's unsendable vault
  // handle. A top-level worker receives only completed archive contents.
  final zipped = await compute(_zipFigure, archive);
  // The importer also bounds the file itself, including ZIP headers and any
  // deflate overhead on already-compressed photos.
  if (zipped.length > figureArchiveLimit) throw StateError(_archiveTooLarge);
  return zipped;
}

const _archiveTooLarge =
    'This Figure’s files exceed the 512 MiB editable export limit. '
    'Remove large album items or share an encrypted vault backup instead.';

Uint8List _zipFigure(Archive archive) => ZipEncoder().encodeBytes(archive);

// An album file is named by its position, with the extension its contents
// call for so the extracted file opens: the image format from its leading
// bytes, else the extension of its album name, else .txt for Keep's text
// records.
String _extension(Uint8List body, String kind, String name) {
  bool starts(List<int> magic, [int at = 0]) =>
      body.length >= at + magic.length &&
      Iterable<int>.generate(
        magic.length,
      ).every((i) => body[at + i] == magic[i]);
  if (starts([0x89, 0x50, 0x4e, 0x47])) return '.png';
  if (starts([0xff, 0xd8, 0xff])) return '.jpg';
  if (starts(ascii.encode('GIF8'))) return '.gif';
  if (starts(ascii.encode('RIFF')) && starts(ascii.encode('WEBP'), 8)) {
    return '.webp';
  }
  if (starts(ascii.encode('ftyp'), 4)) {
    return starts(ascii.encode('avif'), 8) ? '.avif' : '.heic';
  }
  if (starts(ascii.encode('%PDF'))) return '.pdf';
  final named = RegExp(r'\.([A-Za-z0-9]{1,8})$').firstMatch(name);
  if (named != null) return '.${named[1]!.toLowerCase()}';
  return kind == 'photo' ? '.bin' : '.txt';
}

typedef CardAsset = ({
  String kind,
  String name,
  Uint8List bytes,
  bool portrait,
});

// This decoded representation is the boundary between untrusted file contents
// and the vault transaction. Validation/preview must describe the same material
// Save inserts; do not reopen the chosen path on confirmation because the file
// could have changed. The generated vault/asset IDs belong to the destination,
// not the source archive, so importing a card does not take over another Figure.
class EditableFigure {
  final Map<String, Object?> fields;
  final List<CardAsset> assets;
  final Map<String, ModelSettings> models;
  const EditableFigure(this.fields, this.assets, this.models);
  String get name => fields['name'] as String;
  String get soul => fields['soul'] as String;

  static Future<EditableFigure> read(String path) => compute(_readCard, path);

  // Preview and save share the decoded archive. Nothing is written until the
  // destination name and both role overrides can commit with all its assets.
  Future<String> insert(SqliteWriteContext tx, String name) async {
    final id = randomId();
    await Figure.insertFields(tx, {...fields, 'id': id, 'name': name});
    for (final entry in models.entries) {
      await entry.value.save(
        tx,
        id,
        role: ModelRole.values.firstWhere((r) => r.card == entry.key),
      );
    }
    for (final asset in assets) {
      final assetId = randomId();
      await tx.execute('INSERT INTO assets VALUES(?,?,?,?,?)', [
        assetId,
        id,
        asset.kind,
        asset.name,
        asset.bytes,
      ]);
      if (asset.portrait) {
        await tx.execute('UPDATE figures SET portrait=? WHERE id=?', [
          assetId,
          id,
        ]);
      }
    }
    return id;
  }
}

EditableFigure _readCard(String path) {
  final input = InputFileStream(path);
  try {
    if (input.length > figureArchiveLimit) {
      throw const FormatException('Figure archives can contain up to 512 MiB.');
    }
    final entries = <String, ZipFileHeader>{};
    final paths = <String>{};
    var size = 0;
    // Inspect the central directory before materializing any image. Enforce
    // a total expansion bound and normalize path aliases once for the archive.
    for (final h in ZipDirectory().headers(input, verify: true)) {
      size += h.uncompressedSize;
      final name = h.filename.replaceAll('\\', '/');
      final parts = name.split('/');
      if (size > figureArchiveLimit ||
          entries.length >= _entryCountLimit ||
          name.startsWith('/') ||
          name.contains(':') ||
          parts.contains('..') ||
          parts.contains('.') ||
          !paths.add(name.toLowerCase()) ||
          (h.externalFileAttributes >> 16) & 0xf000 == 0xa000) {
        throw const FormatException(
          'Figure ZIP contains an unsafe, repeated or oversized entry.',
        );
      }
      entries[name] = h;
    }
    final yamlCard = entries[figureCardName];
    final jsonCard = entries[legacyFigureCardName];
    if (yamlCard != null && jsonCard != null) {
      throw const FormatException(
        'This ZIP holds two Figure cards. Keep only Keep Figure.yaml.',
      );
    }
    final card = yamlCard ?? jsonCard;
    if (card == null) {
      throw const FormatException(
        'This ZIP holds no Keep Figure card. Select a fresh Figure export.',
      );
    }
    final cardName = yamlCard != null ? figureCardName : legacyFigureCardName;
    Uint8List read(ZipFileHeader h, int limit) {
      if (h.uncompressedSize > limit) {
        throw const FormatException('An entry exceeds the supported size.');
      }
      final source = h.file!..verify = true;
      return source.getStream().toUint8List();
    }

    final source = utf8.decode(read(card, _cardLimit));
    final parsed = yamlCard != null
        ? readFigureCard(source)
        : readLegacyFigureCard(jsonDecode(source));
    final name = parsed.text['name'], soul = parsed.text['soul'];
    if (name == null || name.trim().isEmpty || soul == null) {
      throw const FormatException('The Figure needs a name and a Soul field.');
    }
    final fields = Figure(id: '', name: name, soul: soul).fields;
    for (final key in fields.keys) {
      if (!_cardIdentity.contains(key) && parsed.text[key] != null) {
        fields[key] = parsed.text[key];
      }
    }
    ReplyRules(fields['replyRules'] as String);
    final models = <String, ModelSettings>{};
    final supporting = <CardAsset>[];
    void retain(String name, String body) => supporting.add((
      kind: 'Figure source',
      name: name,
      bytes: utf8.encode(body),
      portrait: false,
    ));
    // Older writers carried an extra authored identity in the card itself.
    if (parsed.portrayal case final text?
        when text.isNotEmpty && text != soul) {
      retain('portrayal', text);
    }
    for (final role in [for (final r in ModelRole.values) r.card]) {
      if (parsed.models[role] == null) continue;
      final model = ModelSettings.from(parsed.models[role]);
      if (model.endpoint.isEmpty) {
        // A reviewed card can carry the choice of model without giving the
        // recipient a connection to the author's device.
        retain(
          'Imported model selection',
          jsonEncode({...model.fields, ...privateConnection}),
        );
        continue;
      }
      if (!isProviderRef(model.endpoint) ||
          model.model.isEmpty ||
          model.budget <= 0 ||
          model.capacity <= model.budget) {
        throw const FormatException('The card has an invalid model choice.');
      }
      models[role] = model;
    }
    final files = <String, CardAsset>{};
    var portraits = 0;
    for (final asset in parsed.photos) {
      final key = asset.file;
      final h = entries[key];
      if (h == null || key == cardName || files.containsKey(key)) {
        throw FormatException(
          'The card lists “$key”, which is missing from the ZIP or listed twice.',
        );
      }
      // Listing the transcript as an album file would bring a conversation
      // in as a source document.
      if (key == figureTranscriptName) {
        throw const FormatException(
          'The card lists the conversation transcript as an album file. '
          'Remove that entry from Keep Figure.yaml.',
        );
      }
      if (!const {
            'photo',
            'Original document',
            'Figure source',
            'legacy record',
          }.contains(asset.kind) ||
          (asset.portrait && asset.kind != 'photo') ||
          (asset.portrait && ++portraits > 1)) {
        throw FormatException(
          '“$key” has an unknown kind, or more than one photo is the portrait.',
        );
      }
      files[key] = (
        kind: asset.kind,
        name: asset.name,
        bytes: read(h, figureEntryLimit),
        portrait: asset.portrait,
      );
    }
    // The transcript is the one unlisted file allowed. It is bounded with
    // the other entries above and never opened.
    if (entries.keys.any(
      (k) =>
          !k.endsWith('/') &&
          k != cardName &&
          k != figureTranscriptName &&
          !files.containsKey(k),
    )) {
      throw const FormatException(
        'The card leaves files unaccounted for. Review the archive before importing.',
      );
    }
    return EditableFigure(fields, [...files.values, ...supporting], models);
  } on TypeError {
    throw const FormatException(
      'The card contains an invalid field. Export the Figure again.',
    );
  } on ArchiveException {
    throw const FormatException(
      'This ZIP is damaged. Export the Figure again.',
    );
  } finally {
    input.closeSync();
  }
}

// Stages in-memory export bytes for [saveStagedExport]. Returns false when the
// owner cancels the destination picker.
Future<bool> saveExport(
  Uint8List bytes,
  String filename,
  XTypeGroup type,
) async {
  final temp = File(
    '${(await getTemporaryDirectory()).path}/export-${randomId()}',
  );
  try {
    await temp.writeAsBytes(bytes);
    return await saveStagedExport(temp, filename, type);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}

// One destination picker for every export: Android's document saver, the
// Windows Save As dialog. Both platforms hand a staged file to their picker;
// the caller owns and deletes it. A Windows copy is hash-verified against the
// staged original so a truncated or altered destination fails loudly. Returns
// false when the owner cancels.
// Picker cancellation is not a successful export. Preserve that distinction
// for each caller and keep the stage alive until the destination operation
// completes. The native Save As flow is also where the file type is chosen;
// neither returning a suggested path nor staging bytes establishes delivery.
Future<bool> saveStagedExport(
  File staged,
  String filename,
  XTypeGroup type,
) async {
  if (Platform.isAndroid) {
    return await FlutterFileDialog.saveFile(
          params: SaveFileDialogParams(
            sourceFilePath: staged.path,
            fileName: filename,
          ),
        ) !=
        null;
  }
  final where = await getSaveLocation(
    suggestedName: filename,
    acceptedTypeGroups: [type],
  );
  if (where == null) return false;
  await publishWindowsExport(staged, File(where.path));
  return true;
}

/// The selected name may already hold the owner's only good backup. Copy
/// and verify beside it, then publish with one same-volume rename. Disk-full
/// and sharing errors can occur at different stages. Until rename succeeds
/// the old destination remains readable. A process kill can leave the
/// unpublished sibling behind.
Future<void> publishWindowsExport(File staged, File destination) async {
  final sibling = File('${destination.parent.path}/.keep-${randomId(8)}.tmp');
  await sibling.create(exclusive: true);
  try {
    await staged.copy(sibling.path);
    if (!await _sameContents(sibling.path, staged.path)) {
      throw StateError('The saved file failed verification.');
    }
    await sibling.rename(destination.path);
  } finally {
    if (await sibling.exists()) await sibling.delete();
  }
}

// A backup can be gigabytes. Hash both copies off the interface isolate.
Future<bool> _sameContents(String a, String b) => Isolate.run(
  () async =>
      await sha256.bind(File(a).openRead()).first ==
      await sha256.bind(File(b).openRead()).first,
);

Future<void> shareFigure(Vault v, Figure f, {bool transcript = false}) async {
  final filename =
      '${f.name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')}.zip';
  await saveExport(
    await encodeFigure(v, f, transcript: transcript),
    filename,
    const XTypeGroup(label: 'Keep Figure archive (*.zip)', extensions: ['zip']),
  );
}

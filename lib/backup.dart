import 'dart:convert';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite_async/sqlite_async.dart';
import 'vault.dart';
import 'figure_file.dart' show saveStagedExport;
import 'editors.dart' show declareBirthday;

// A password backup is a portable logical snapshot, not a copy of the live
// database or an export of a device's credential store. It preserves branches,
// drafts and user records while leaving installation-specific authority behind.
// A restored vault is a separate local profile that the owner can inspect;
// restoring it over the open profile would bypass the normal lifecycle and
// make it impossible to distinguish missing data from an intentional restore.
final _archiveTables = {
  ...portableRecords,
  'figures': [...portableRecords['figures']!, 'head'],
  'recollections': portableRecords['recollections']!
      .where((c) => c != 'id')
      .toList(),
  'drafts': ['figure', 'body'],
  'wandering': ['figure', 'head', 'slot'],
};

// Copy between the attached databases and compare both sets. Counts cannot detect a swapped author,
// truncated blob, or changed branch pointer. Compare both sets in the same
// transaction while the encrypted archive is attached and authenticated. Both
// temporary sets stay in memory (this SQLCipher build uses SQLITE_TEMP_STORE=2).
Future<void> _copyTables(
  SqliteWriteContext t, {
  required bool exporting,
  int archiveVersion = _archiveVersion,
}) async {
  final from = exporting ? 'main' : 'archive';
  final to = exporting ? 'archive' : 'main';
  // Archive 23 is the first to carry the Soul model's selections. An earlier
  // archive has no such table and restores with none chosen.
  final carriesSoul = archiveVersion >= 23;
  // Validate distinct route references inside the copy transaction. Media and
  // conversations still move entirely inside SQLCipher.
  final refs = await t.getAll(
    """SELECT endpoint COLLATE BINARY AS endpoint FROM $from.routes UNION
    SELECT endpoint COLLATE BINARY AS endpoint FROM $from.directors UNION
    ${carriesSoul ? 'SELECT endpoint COLLATE BINARY AS endpoint FROM $from.souls UNION' : ''}
    SELECT CASE WHEN json_valid(value) THEN json_extract(value,'\$.endpoint') END
    FROM $from.preferences WHERE key LIKE 'model.%'""",
  );
  final providers = jsonEncode([
    for (final row in refs)
      if (isProviderRef(row['endpoint'])) row['endpoint'],
  ]);
  const allowed = '(SELECT value FROM json_each(?1))';
  for (final MapEntry(key: table, value: columns) in _archiveTables.entries) {
    if (table == 'souls' && !carriesSoul) continue;
    final names = columns.join(',');
    // The leading portable column identifies the record or its owning Figure.
    // The archive writer uses CREATE TABLE AS, which drops constraints. Even
    // the live rowid schema admits NULL in a TEXT PRIMARY KEY and SQLite TEXT
    // affinity preserves BLOBs. Dart requires a string identity to open a room.
    if (!exporting &&
        await t.getOptional(
              "SELECT 1 FROM archive.$table WHERE typeof(${columns.first}) != 'text' LIMIT 1",
            ) !=
            null) {
      throw FormatException('The backup contains an invalid ID in $table.');
    }
    final args = <Object?>[];
    var projection = names, where = '';
    // A provider reference is portable. An endpoint entered directly on
    // another installation (including its cached sampler settings) is private.
    if (table == 'messages' && archiveVersion < 21) {
      projection = columns
          .map((c) => c == 'directed' ? '0 AS directed' : c)
          .join(',');
    } else if (table == 'figures' && archiveVersion < 23) {
      // Fields an earlier archive does not hold restore empty.
      projection = columns
          .map(
            (c) =>
                c == 'realTime' && archiveVersion < 22 ||
                    afterDarkColumns.contains(c)
                ? "'' AS $c"
                : c,
          )
          .join(',');
    } else if (ModelRole.values.any((r) => r.table == table)) {
      args.add(providers);
      projection = columns
          .map(
            (c) => privateModel.containsKey(c)
                ? "CASE WHEN endpoint IS NOT NULL AND endpoint COLLATE BINARY NOT IN $allowed THEN '${privateModel[c]}' ELSE $c END AS $c"
                : c,
          )
          .join(',');
    } else if (table == 'preferences') {
      args.add(providers);
      where =
          """WHERE key NOT IN ('room.option.prepareWandering','room.option.checkUpdates','room.option.afterDarkPrompt') AND (key NOT LIKE 'model.%' OR
        CASE WHEN json_valid(value) THEN json_extract(value,'\$.endpoint') IN $allowed
        AND substr(key,instr(key,'["'))=json_array(json_extract(value,'\$.endpoint'),json_extract(value,'\$.model')) END)""";
    }
    final source = 'SELECT $projection FROM $from.$table $where';
    await t.execute(
      exporting
          ? 'CREATE TABLE archive.$table AS $source'
          : 'INSERT INTO main.$table ($names) $source',
      args,
    );
    final saved = 'SELECT $names FROM $to.$table';
    for (final (a, b) in [(source, saved), (saved, source)]) {
      if (await t.getOptional('SELECT 1 FROM ($a EXCEPT $b) LIMIT 1', args) !=
          null) {
        throw StateError('The $table records failed comparison.');
      }
    }
  }
}

// The application id identifies a portable Keep archive independently of the
// encrypted live database. Archive 19 had no marker. Archive 20 added it,
// and archive 21 records which user turns directed a What If scene.
// Archive 22 carries each Figure's real date and time switch. Archive 23
// carries each Figure's After Dark fields and the Soul model's selections.
const _archiveId = 0x4b56504b;
const _archiveVersion = 23;

// SQLite owns the encrypted copy at both ends. The write lock spans ATTACH,
// copy and DETACH because a worker connection's attached database is local to
// that connection. Moving copy to another pool operation can produce missing
// tables or a partially exported snapshot. Do not introduce a plaintext
// intermediate file just to simplify the transfer.
Future<void> _withArchive(
  Vault vault,
  File file,
  String password,
  Future<void> Function(SqliteWriteContext) copy, {
  bool readOnly = false,
}) => vault.db.writeLock((tx) async {
  final path = readOnly
      ? file.absolute.uri.replace(query: 'mode=ro').toString()
      : file.path;
  try {
    await tx.execute('ATTACH DATABASE ? AS archive KEY ?', [path, password]);
  } catch (_) {
    if (!readOnly) rethrow;
    throw const FormatException(
      'The backup could not be opened with that password.',
    );
  }
  try {
    await tx.writeTransaction(copy);
  } finally {
    await tx.execute('DETACH DATABASE archive');
  }
});

// New exports meet a practical minimum. Restoration deliberately keeps
// accepting any non-empty password: an existing backup's strength was fixed
// when it was written and cannot be improved by refusing to open it.
const _commonPasswords = {
  'password', 'passphrase', 'password1', 'password123', 'password1234',
  '12345678', '123456789', '1234567890', '123456789a', '11111111', '00000000',
  '88888888', '87654321', 'qwertyui', 'qwerty123', 'qwertyuiop', 'asdfghjkl',
  'zxcvbnm1', 'iloveyou', 'letmein1', 'welcome1', 'welcome123', 'monkey123',
  'dragon123', 'sunshine', 'princess', 'football', 'baseball', 'superman',
  'batman123', 'trustno1', 'whatever', 'starwars', 'computer', 'internet',
  'samsung1', 'android1', 'google123', 'keepvault', 'keep1234', 'sanderstek',
  'changeme', 'secret123', 'abcd1234', 'abc12345', 'a1b2c3d4', 'pass1234',
  'test1234', 'admin123', 'administrator', 'master123', 'hello123', 'freedom1',
  'shadow123', 'michael1', 'jennifer', 'pokemon1', 'nintendo', 'minecraft',
  'fortnite', 'blink182', 'metallica',
  // Bases and keyboard walks. The base comparison below makes qwerty12 and
  // welcome2024 match these.
  'qwerty', 'letmein', 'welcome', 'zxcvbnm', 'asdfghjk', '1qaz2wsx',
  'zaq12wsx', '1q2w3e4r', '1q2w3e4r5t', 'qazwsxedc', 'qwer1234', 'asdf1234',
};

/// Rejects elementary mistakes only: short, common, repeated or uniformly
/// stepping passwords. Spaces, passphrases, Unicode and punctuation are
/// ordinary password material. The exact entered text is used as the key;
/// nothing here trims or normalizes it. Folding below shapes comparisons only.
void checkBackupPassword(String password) {
  // Characters are Unicode code points: four emoji are four characters, not
  // the eight UTF-16 units String.length would count.
  final runes = password.runes.toList();
  if (runes.length < 8) {
    throw const FormatException(
      'Use at least eight characters for the backup password.',
    );
  }
  // Fold case and strip separators so PaSs WoRd! and password fail alike.
  // The base also drops a trailing run of digits and separators: aaaaaaa1,
  // abcdefgh! and password2024 are a weak core with something appended.
  // A leet mapping before stripping catches p@ssw0rd; digits stay digits in
  // the plain comparison because Password1 is common on its own.
  final lower = password.toLowerCase();
  final base = lower.replaceFirst(_trailingNumber, '');
  final stripped = _fold(lower), core = _fold(base);
  for (final form in [runes, stripped.runes.toList(), core.runes.toList()]) {
    if (form.length < 4) continue;
    if (form.every((r) => r == form.first)) {
      throw const FormatException(
        'A repeated character is not a password. Mix letters, words or numbers.',
      );
    }
    final step = form[1] - form[0];
    if (step.abs() == 1 &&
        form.indexed.every((e) => e.$2 == form.first + e.$1 * step)) {
      throw const FormatException(
        'A simple sequence like 12345678 or abcdefgh is easy to guess.',
      );
    }
  }
  if ({
    stripped,
    core,
    _leet(lower),
    _leet(base),
  }.any(_commonPasswords.contains)) {
    throw const FormatException(
      'This password is too common. Choose words or a phrase only you would use.',
    );
  }
}

final _passwordSeparators = RegExp(r'[\p{P}\p{S}\p{Z}\s]', unicode: true);
final _trailingNumber = RegExp(r'[\d\p{P}\p{S}\p{Z}\s]+$', unicode: true);
String _fold(String text) => text.replaceAll(_passwordSeparators, '');
// Each look-alike maps to the letter at the same position in 'aoiesst'.
String _leet(String text) => _fold(
  text.replaceAllMapped(
    RegExp(r'[@013$57]'),
    (m) => 'aoiesst'[r'@013$57'.indexOf(m[0]!)],
  ),
);

/// Writes an encrypted backup. Both entries are checked here, at the export
/// boundary, so no caller can write a backup protected by a weak or mistyped
/// password. Restoration never applies this standard.
Future<void> exportVault(
  Vault vault,
  File file,
  String password,
  String confirmation,
) async {
  checkBackupPassword(password);
  if (password != confirmation) {
    throw const FormatException(
      'The two passwords differ. Enter the same password in both fields.',
    );
  }
  if (await file.exists()) {
    throw StateError('Choose a fresh backup file.');
  }
  await _withArchive(vault, file, password, (t) async {
    await _copyTables(t, exporting: true);
    await t.execute('PRAGMA archive.application_id=$_archiveId');
    await t.execute('PRAGMA archive.user_version=$_archiveVersion');
  });
}

// Restore into a fresh database and validate the complete portable snapshot
// before activation. A wrong password, damaged archive or incompatible schema
// must leave the current profile unchanged. Earlier writers used archive
// version 19; the explicit reader below preserves their authored material.
// Treat backup format changes as migrations of populated data, not merely
// successful parsing of an empty vault.
Future<void> importVault(Vault empty, File source, String passphrase) async {
  if (!await source.exists() || passphrase.isEmpty) {
    throw StateError('Select the encrypted backup and enter its password.');
  }
  await _withArchive(empty, source, passphrase, (t) async {
    final populated = [
      for (final table in _archiveTables.keys) 'SELECT 1 FROM main.$table',
      'SELECT 1 FROM main.sync_meta WHERE epoch IS NOT NULL',
    ].join(' UNION ALL ');
    if (await t.getOptional('$populated LIMIT 1') != null) {
      throw StateError('Restoration requires a new destination vault.');
    }
    // A live database carries installation-specific state and has a
    // different restore contract. Accept only what exportVault writes.
    final version = (await t.get('PRAGMA archive.user_version')).values.first;
    final marker = (await t.get('PRAGMA archive.application_id')).values.first;
    if (!{19, 20, 21, 22, _archiveVersion}.contains(version) ||
        version != 19 && marker != _archiveId ||
        version == 19 &&
            (marker != 0 ||
                await t.getOptional(
                      "SELECT 1 FROM archive.sqlite_schema WHERE type!='table' OR name IN ('router_sessions','eras') LIMIT 1",
                    ) !=
                    null)) {
      throw const FormatException('Unsupported backup version.');
    }
    if ((await t.get('PRAGMA archive.integrity_check')).values.first != 'ok') {
      throw const FormatException(
        'The backup failed SQLite integrity checking.',
      );
    }
    if ((await t.getAll('PRAGMA archive.cipher_integrity_check')).isNotEmpty) {
      throw const FormatException('The backup failed authentication.');
    }
    await t.execute('PRAGMA defer_foreign_keys=ON');
    // A missing archive table fails its INSERT and rolls the restore back.
    await _copyTables(t, exporting: false, archiveVersion: version as int);
    if (version == 19) {
      // Retain nonredundant authoring text from the old writer as Figure
      // documents. Its adjudicated identity, when present, was authoritative.
      for (final field in ['portrayal', 'activePortrayal']) {
        await t.execute(
          """INSERT INTO assets SELECT lower(hex(randomblob(16))),
              id,'Figure source',?,CAST($field AS BLOB) FROM archive.figures WHERE $field!=''""",
          [field],
        );
      }
      await t.execute("""INSERT INTO assets SELECT lower(hex(randomblob(16))),
            f.id,'Figure source','Earlier Soul',CAST(f.soul AS BLOB) FROM figures f
            JOIN archive.identities i ON i.id=f.id WHERE i.body!=f.soul""");
      await t.execute(
        'UPDATE figures SET soul=i.body FROM archive.identities i WHERE i.id=figures.id AND figures.soul!=i.body',
      );
    }
    if ((await t.getAll('PRAGMA main.foreign_key_check')).isNotEmpty) {
      throw const FormatException('The backup contains broken references.');
    }
    // Foreign keys verify that each parent exists. They cannot verify that
    // each branch reaches a root. Walking outwards from roots visits all
    // valid messages once, including inactive branches, before activation.
    if (await t.getOptional('''
      WITH RECURSIVE rooted(id) AS (
        SELECT id FROM main.messages WHERE parent IS NULL
        UNION ALL SELECT m.id FROM main.messages m JOIN rooted r ON m.parent=r.id
      ) SELECT 1 WHERE (SELECT count(*) FROM rooted)!=(SELECT count(*) FROM main.messages)
    ''') !=
        null) {
      throw const FormatException(
        'The backup contains circular message ancestry.',
      );
    }
  }, readOnly: true);
}

class VaultPage extends StatefulWidget {
  final Vault vault;
  final Future<void> Function(Vault) select;
  const VaultPage(this.vault, this.select, {super.key});
  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> with PageOperation<VaultPage> {
  final password = TextEditingController();
  final confirmation = TextEditingController();
  // Restoring needs the one password the backup was written with. It has its
  // own field so the export pair keeps its confirm-again wording.
  final restorePassword = TextEditingController();
  late var profiles = Vault.profiles();
  @override
  void dispose() {
    password.dispose();
    confirmation.dispose();
    restorePassword.dispose();
    super.dispose();
  }

  Future<void> export() async {
    final temp = await getTemporaryDirectory();
    final file = File('${temp.path}/keep-${randomId(5)}.keepvault');
    try {
      // exportVault checks strength and the exact match before any vault work.
      await exportVault(widget.vault, file, password.text, confirmation.text);
      // The encrypted file is already staged; hand it to the picker directly.
      // A canceled picker saves nothing and keeps both entries.
      if (!await saveStagedExport(
        file,
        'Keep.keepvault',
        const XTypeGroup(
          label: 'Encrypted Keep vault (*.keepvault)',
          extensions: ['keepvault'],
        ),
      )) {
        return;
      }
      problem = 'Encrypted backup saved.';
      password.clear();
      confirmation.clear();
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  // Restore into a separate profile. The active vault and its device key stay
  // usable if decoding fails or the owner dismisses the preview. Only switching
  // profiles adopts the result.
  Future<void> restore() async {
    final picked = await openFile();
    if (picked == null) return;
    final destination = await Vault.open(profile: 'restore-${randomId(6)}');
    try {
      await importVault(destination, File(picked.path), restorePassword.text);
      await destination.markRestored();
    } catch (_) {
      await destination.deleteLocalRestore();
      rethrow;
    }
    await switchTo(destination);
  }

  Future<void> deleteRestore(String profile) async {
    if (profile == widget.vault.profile) return;
    final restore = await Vault.open(profile: profile, savedRestore: true);
    var confirmed = false;
    try {
      final dates = await restore.restoreDates();
      final figures = await restore.db.getAll(
        'SELECT coalesce(scenarioTitle, name) AS label FROM figures ORDER BY name COLLATE NOCASE, id',
      );
      final int messages = (await restore.db.get(
        'SELECT count(*) AS total FROM messages',
      ))['total'];
      if (!mounted) return;
      final locale = MaterialLocalizations.of(context);
      final names = figures.isEmpty
          ? 'None'
          : figures.map((figure) => figure['label']).join(', ');
      confirmed = await confirm(
        context,
        'Delete restored vault?',
        action: 'Delete vault',
        detail:
            '$profile\n'
            'Restored · ${locale.formatFullDate(dates.restored.toLocal())}\n'
            'Figures · $names\n'
            'Messages · ${locale.formatDecimal(messages)}\n'
            'Last modified · ${locale.formatFullDate(dates.modified.toLocal())}\n\n'
            'This permanently deletes this local vault and its contents from this device.',
      );
    } finally {
      if (!confirmed) await restore.close();
    }
    if (!confirmed) return;
    try {
      await restore.deleteLocalRestore();
      problem = 'Restored vault deleted.';
    } finally {
      if (mounted) profiles = Vault.profiles();
    }
  }

  // The picker owns the open handle until it hands it to the room. If the picker
  // closed during the open, this is the last chance to release the profile lock.
  Future<void> switchTo(Vault next) async {
    if (!mounted) {
      await next.close();
      return;
    }
    await widget.select(next);
  }

  // Backup passwords are never suggested, corrected or shown.
  Widget secret(TextEditingController controller, String label, String help) =>
      TextField(
        controller: controller,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          helperText: help,
          helperMaxLines: 2,
        ),
      );

  Widget action(String title, IconData icon, Future<void> Function() work) =>
      actionRow(title, task(title, work), icon: icon);

  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(title: const Text('Local vault')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Current vault · ${widget.vault.profile}'),
        action(
          'Your date of birth',
          Icons.person_outline,
          () => declareBirthday(context, widget.vault, edit: true),
        ),
        const SizedBox(height: 16),
        secret(
          password,
          'Password · 1 of 2',
          'Enter a password to protect your backup. You will enter it again to confirm.',
        ),
        const SizedBox(height: 12),
        secret(
          confirmation,
          'Confirm password · 2 of 2',
          'Enter the same password again to prevent typing errors.',
        ),
        const SizedBox(height: 12),
        action('Save encrypted backup', Icons.save_alt, export),
        const SizedBox(height: 16),
        secret(
          restorePassword,
          'Backup password',
          'Enter the password the backup was saved with.',
        ),
        const SizedBox(height: 12),
        action('Open backup in a separate vault', Icons.restore, restore),
        if (busy) const LinearProgressIndicator(),
        if (problem case final message?)
          SelectableText(
            message.replaceFirst(
              RegExp(r'^(FormatException: |Bad state: )'),
              '',
            ),
          ),
        FutureBuilder(
          future: profiles,
          builder: (context, s) => Column(
            children: [
              for (final p in s.data ?? <String>[])
                if (p != widget.vault.profile)
                  actionRow(
                    'Open $p',
                    task(
                      'Open vault',
                      () => Vault.open(
                        profile: p,
                        savedRestore: p != 'studio',
                      ).then(switchTo),
                    ),
                    trailing: p == 'studio'
                        ? null
                        : actionIcon(
                            'Delete $p',
                            Icons.close,
                            task('Delete vault', () => deleteRestore(p)),
                          ),
                  ),
            ],
          ),
        ),
      ],
    ),
  );
}

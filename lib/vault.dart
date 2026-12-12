import 'dart:io';
import 'attachments.dart';
import 'request_stats.dart' show openRequestStats;
import 'sync.dart' show VaultSync;
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:sqlite_async/native.dart';
import 'package:sqlite_async/sqlite_async.dart';

final _random = Random.secure();
// On-disk schema, encrypted-backup format, editable Figure format and signed
// ledger protocol are independently versioned. Incrementing this number alone
// is not a migration: open() rejects a different schema rather than resetting
// or pretending that old data is empty. A previous destructive schema upgrade
// was repaired in a9723c5; populated upgrade/restore evidence matters more than
// a fresh database opening successfully.
const vaultVersion = 24;
const _roomStateSchema = '''
CREATE TABLE room_state(figure TEXT PRIMARY KEY REFERENCES figures ON DELETE CASCADE,
  opened INTEGER NOT NULL, directing INTEGER NOT NULL DEFAULT 0)''';
typedef FigurePhoto = ({String name, Uint8List bytes});

enum PortraitVariant {
  desktop('Desktop'),
  mobilePortrait('Mobile portrait'),
  mobileLandscape('Mobile landscape');

  const PortraitVariant(this.label);
  final String label;
}

const fullPortrait = Rect.fromLTRB(0, 0, 1, 1);

String randomId([int bytes = 16]) => List.generate(
  bytes,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

final class _EncryptedFile extends NativeSqliteOpenFactory {
  final String key;
  _EncryptedFile(String path, this.key) : super(path: path);
  @override
  void configureConnection(
    sqlite.Database database,
    SqliteOpenOptions options,
  ) {
    if (database.select('PRAGMA cipher_version').isEmpty) {
      throw StateError('The encrypted database driver is unavailable.');
    }
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) {
      throw StateError('The vault key is unreadable.');
    }
    database.execute('PRAGMA key = "x\'$key\'"');
    database.execute('PRAGMA foreign_keys=ON');
    database.execute('PRAGMA secure_delete=ON');
    database.execute('PRAGMA trusted_schema=OFF');
    super.configureConnection(database, options);
  }
}

final secure = _DeviceCredentials();

class _DeviceCredentials {
  static const store = FlutterSecureStorage();

  // The Windows plugin rewrites one DPAPI file for all vaults. Its own lock
  // covers one process. Serialize readers too, since a legacy read can migrate a key.
  Future<T> _access<T>(Future<T> Function() operation) async {
    if (!Platform.isWindows) return operation();
    final dir = await getApplicationSupportDirectory();
    final lock = await File(
      '${dir.path}/credentials.lock',
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive, 0, 1);
      return await operation();
    } finally {
      await lock.close();
    }
  }

  Future<String?> read({required String key}) =>
      _access(() => store.read(key: key));
  Future<void> write({required String key, required String value}) =>
      _access(() => store.write(key: key, value: value));
  Future<void> update(String key, String Function(String?) change) =>
      _access(() async {
        final next = change(await store.read(key: key));
        await store.write(key: key, value: next);
      });
  Future<void> delete({required String key}) =>
      _access(() => store.delete(key: key));
}

class Vault {
  // This vault family starts fresh. Never inherit the previous family's
  // active restore, encryption key or signed pairing on either platform.
  static const activeProfileKey = 'keep.vaults.active';
  static final _restoreProfile = RegExp(r'^restore-[a-f0-9]{12}$');
  final String profile;
  final SqliteDatabase db;
  final Directory _directory;
  final RandomAccessFile _lock;
  Vault._(this.profile, this.db, this._directory, this._lock);
  static Future<Vault> active() async {
    final profile = await secure.read(key: activeProfileKey) ?? 'studio';
    return open(profile: profile, savedRestore: profile != 'studio');
  }

  static Future<List<String>> profiles() async {
    final root = await getApplicationSupportDirectory();
    final names = <String>[];
    await for (final child in Directory(
      '${root.path}/vaults',
    ).list(followLinks: false)) {
      if (child is! Directory) continue;
      final name = child.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (name == 'studio' ||
          (_restoreProfile.hasMatch(name) &&
              await File('${child.path}/ready').exists())) {
        names.add(name);
      }
    }
    return names;
  }

  static Future<Vault> open({
    String profile = 'studio',
    bool savedRestore = false,
  }) async {
    if (!RegExp(r'^[a-z0-9-]{1,60}$').hasMatch(profile)) {
      throw ArgumentError('Invalid vault profile');
    }
    final root = await getApplicationSupportDirectory();
    final dir = Directory('${root.path}/vaults/$profile');
    if (!savedRestore) await dir.create(recursive: true);
    final lock = await File(
      '${dir.path}/vault.lock',
    ).open(mode: FileMode.append);
    try {
      try {
        await lock.lock();
      } on PathAccessException catch (e) {
        if (!Platform.isWindows || e.osError?.errorCode != 33) rethrow;
        throw StateError(
          'This vault is open in another Keep window. Close that window and try again.',
        );
      }
      final file = File('${dir.path}/vault.sqlite');
      if (!savedRestore &&
          _restoreProfile.hasMatch(profile) &&
          await file.exists()) {
        throw StateError('This restore destination already exists.');
      }
      if (savedRestore &&
          (!await File('${dir.path}/ready').exists() || !await file.exists())) {
        throw StateError('This restored vault is no longer available.');
      }
      final slot = 'keep.vaults.$profile.sqlcipher';
      var key = await secure.read(key: slot);
      if (key == null) {
        // A missing secure-store entry can coexist with an intact encrypted
        // file after a restore. Generating a replacement here would strand it.
        if (await file.exists()) {
          throw StateError('This vault needs its original key or a backup.');
        }
        key = randomId(32);
        await secure.write(key: slot, value: key);
      }
      final db = SqliteDatabase.withFactory(_EncryptedFile(file.path, key));
      try {
        // The profile lock also owns schema creation.
        final version =
            (await db.get('PRAGMA user_version')).values.first as int;
        if (version == 0) {
          await db.writeTransaction((tx) async {
            await tx.executeMultiple(_schema);
            await tx.execute(
              'INSERT INTO sync_meta(id,device,seed) VALUES(1,?,?)',
              [randomId(), randomId(32)],
            );
          });
        } else if (version >= 20 && version < vaultVersion) {
          await db.writeTransaction((tx) async {
            if (version == 20) {
              await tx.execute('ALTER TABLE wandering ADD COLUMN body TEXT');
            }
            if (version < 22) {
              await tx.execute(
                'ALTER TABLE messages ADD COLUMN directed INTEGER NOT NULL DEFAULT 0',
              );
              await tx.execute(_roomStateSchema);
            }
            // Schema 23 adds the Figure's real date and time switch, off for
            // every existing Figure. Adding a column leaves the table and
            // its child references in place. A paired vault's update trigger
            // names the columns that publish a Figure edit, so it is created
            // again with the new column. An unpaired vault has no trigger.
            if (version < 23) {
              await tx.execute(
                "ALTER TABLE figures ADD COLUMN realTime TEXT NOT NULL DEFAULT '' CHECK(realTime IN ('','on'))",
              );
              final tracked = await tx.getOptional(
                "SELECT sql FROM sqlite_master WHERE type='trigger' AND name='sync_figures_UPDATE'",
              );
              if (tracked != null) {
                final old = tracked['sql'] as String;
                final sql = old.replaceFirst(
                  'shareBirthday,',
                  'shareBirthday,realTime,',
                );
                if (sql == old) {
                  throw StateError(
                    'This vault tracks Figure edits in a form this version cannot upgrade.',
                  );
                }
                await tx.execute('DROP TRIGGER sync_figures_UPDATE');
                await tx.execute(sql);
              }
            }
            // Schema 24 gives each Figure its own After Dark fields, empty
            // for every existing Figure, and publishes their edits from a
            // paired vault. The vault-wide After Dark prompt they replace is
            // removed with its setting.
            for (final column in afterDarkColumns) {
              await tx.execute(
                "ALTER TABLE figures ADD COLUMN $column TEXT NOT NULL DEFAULT ''",
              );
            }
            final edits = await tx.getOptional(
              "SELECT sql FROM sqlite_master WHERE type='trigger' AND name='sync_figures_UPDATE'",
            );
            if (edits != null) {
              final old = edits['sql'] as String;
              final sql = old.replaceFirst(
                'voiceExample,',
                'voiceExample,${afterDarkColumns.join(',')},',
              );
              if (sql == old) {
                throw StateError(
                  'This vault tracks Figure edits in a form this version cannot upgrade.',
                );
              }
              await tx.execute('DROP TRIGGER sync_figures_UPDATE');
              await tx.execute(sql);
            }
            await tx.execute(
              "DELETE FROM preferences WHERE key='room.option.afterDarkPrompt'",
            );
            // It also adds the Soul model's selections: the same table the
            // Actor and Director have, empty until the owner chooses one. A
            // paired vault publishes it the way it publishes the Director's,
            // so its three triggers are the Director's with the table's name
            // changed. A deleted Figure's remembered Soul model controls go
            // with its other remembered controls.
            await tx.execute(_modelTable('souls'));
            await tx.execute('DROP TRIGGER remove_figure_preferences');
            await tx.execute(_removeFigurePreferences);
            for (final tracked in await tx.getAll(
              "SELECT sql FROM sqlite_master WHERE type='trigger' AND name GLOB 'sync_directors_*'",
            )) {
              await tx.execute(
                (tracked['sql'] as String).replaceAll('directors', 'souls'),
              );
            }
            await tx.execute('PRAGMA user_version=$vaultVersion');
          });
        } else if (version != vaultVersion) {
          throw StateError('Unsupported vault version $version.');
        }
        await openRequestStats(db);
        return Vault._(profile, db, dir, lock);
      } catch (_) {
        await db.close();
        rethrow;
      }
    } catch (_) {
      await lock.close();
      rethrow;
    }
  }

  Future<void> close() async {
    try {
      await db.close();
    } finally {
      await _lock.close();
    }
  }

  Future<void> markRestored() => File('${_directory.path}/ready').create();

  // A newly opened candidate owns its lock until the active-profile pointer
  // commits. If the credential store is unavailable, release that candidate
  // so a retry can reopen it. The current room is still running at this point.
  Future<void> activate() async {
    try {
      await secure.write(key: activeProfileKey, value: profile);
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<({DateTime restored, DateTime modified})> restoreDates() async {
    final restored = await File('${_directory.path}/ready').lastModified();
    final main = await File('${_directory.path}/vault.sqlite').lastModified();
    final wal = await File('${_directory.path}/vault.sqlite-wal').stat();
    return (
      restored: restored,
      modified: wal.size > 0 && wal.modified.isAfter(main)
          ? wal.modified
          : main,
    );
  }

  Future<void> deleteLocalRestore() async {
    if (!_restoreProfile.hasMatch(profile)) {
      throw StateError('Choose a restored vault to delete.');
    }
    final path = _directory.path;
    try {
      await db.close();
      if (await secure.read(key: activeProfileKey) == profile) {
        throw StateError('Switch to another vault before deleting this one.');
      }
      final saved = await File('$path/ready').exists();
      // Keep the lock through deletion. A stale vault-list entry checks the
      // ready marker under this same lock before it can open a saved restore.
      for (final name in [
        'vault.sqlite',
        'vault.sqlite-shm',
        'vault.sqlite-wal',
        'ready',
      ]) {
        final file = File('$path/$name');
        if (await file.exists()) await file.delete();
      }
      await secure.delete(key: 'keep.vaults.$profile.sqlcipher');
      if (saved) await VaultSync.removeLocalRestoreCredentials(profile);
    } finally {
      await _lock.close();
    }
    await File('$path/vault.lock').delete();
    await _directory.delete();
  }

  Future<Map<String, dynamic>?> sharedProfile() => db.getOptional(
    "SELECT name,pronouns,about FROM profile WHERE id='every'",
  );

  Future<DateTime?> declaredBirthday() async => DateTime.tryParse(
    (await db.getOptional(
          "SELECT value FROM preferences WHERE key='profile.birthdate'",
        ))?['value'] ??
        '',
  );

  Future<ModelSettings> everyFigure() async => ModelSettings.from(
    await db.getOptional('SELECT * FROM routes WHERE id=?', [everyFigureId]),
  );

  Future<void> saveModel(
    String id,
    ModelSettings selected, {
    ModelRole role = ModelRole.actor,
  }) => db.writeTransaction((tx) async {
    final row = await tx.getOptional(
      'SELECT * FROM ${role.table} WHERE id=? AND model IS NOT NULL',
      [id],
    );
    // Remember the controls of the offering being replaced, and forget any
    // remembered copy of the one now selected.
    final scope = role.scope(id);
    if (row != null &&
        (row['model'] != selected.model ||
            row['endpoint'] != selected.endpoint)) {
      await tx.execute('INSERT OR REPLACE INTO preferences VALUES(?,?)', [
        modelPreference(scope, row['endpoint'], row['model']),
        jsonEncode(ModelSettings.from(row).fields),
      ]);
      await tx.execute('DELETE FROM preferences WHERE key=?', [
        modelPreference(scope, selected.endpoint, selected.model),
      ]);
    }
    await selected.save(tx, id, role: role);
  });

  // The Director and the Soul model resolve the same way: the Figure's own
  // selection, else Every Figure's, else none.
  Future<ModelSettings> modelFor(
    ModelRole role,
    String id, {
    SqliteReadContext? snapshot,
  }) async => ModelSettings.from(
    await (snapshot ?? db).getOptional(
      'SELECT * FROM ${role.table} WHERE id IN (?,?) AND model IS NOT NULL ORDER BY id=? DESC LIMIT 1',
      [id, everyFigureId, id],
    ),
  );

  Future<ModelSettings> directorFor(String id, {SqliteReadContext? snapshot}) =>
      modelFor(ModelRole.director, id, snapshot: snapshot);

  Future<bool> followsDefault(ModelRole role, String id) async =>
      await db.getOptional(
        'SELECT id FROM ${role.table} WHERE id=? AND model IS NOT NULL',
        [id],
      ) ==
      null;

  Future<void> useDefault(
    String id, {
    ModelRole role = ModelRole.actor,
  }) => db.execute(
    'UPDATE ${role.table} SET ${modelColumns.map((c) => '$c=NULL').join(',')} WHERE id=?',
    [id],
  );

  // One compiled Figure is kept for After Dark and one for the Figure
  // without it. The Soul model wrote it from the authored fields, which stay
  // as the owner wrote them. It is a Figure asset, so it reaches paired
  // devices and backups with the Figure and leaves with it.
  Future<void> saveSoulCompile(
    String figure,
    SoulCompile compile,
  ) => db.writeTransaction((tx) async {
    await tx.execute(
      "DELETE FROM assets WHERE figure=? AND kind='$soulCompileKind' AND name=?",
      [figure, compile.mode],
    );
    await tx.execute('INSERT INTO assets VALUES(?,?,?,?,?)', [
      randomId(),
      figure,
      soulCompileKind,
      compile.mode,
      utf8.encode(jsonEncode(compile.fields)),
    ]);
  });

  Future<void> removeSoulCompile(String figure, String mode) => db.execute(
    "DELETE FROM assets WHERE figure=? AND kind='$soulCompileKind' AND name=?",
    [figure, mode],
  );

  // An explicit choice owns the whole route, including a deliberately unset sampler.
  static final _resolvedFigures =
      '''SELECT f.*,
    coalesce(rs.directing,0) AS directing,
    COALESCE(p.about,'') AS about, COALESCE(p.name,'') AS userName, COALESCE(p.pronouns,'') AS pronouns, r.id AS route_owner,
    (SELECT CAST(a.body AS TEXT) FROM assets a WHERE a.figure=f.id AND a.kind='$soulCompileKind'
      AND a.name=CASE WHEN f.afterDark='on' THEN 'afterDark' ELSE 'plain' END) AS compiled,
    ${modelColumns.map((c) => 'r.$c').join(',')}
    FROM figures f LEFT JOIN room_state rs ON rs.figure=f.id LEFT JOIN profile p ON p.id='every' LEFT JOIN routes r ON r.id=COALESCE(
      (SELECT id FROM routes WHERE id=f.id AND model IS NOT NULL),'$everyFigureId')''';
  Future<List<Figure>> figures({SqliteReadContext? snapshot}) async =>
      (await (snapshot ?? db).getAll(
        '$_resolvedFigures ORDER BY f.name,f.id',
      )).map(Figure.fromRow).toList();
  Future<Figure> figure(String id, {SqliteReadContext? snapshot}) async =>
      Figure.fromRow(
        await (snapshot ?? db).get('$_resolvedFigures WHERE f.id=?', [id]),
      );

  // A restored or pre-selection-history vault can have conversations before
  // this device has recorded its first visit. A local visit always wins.
  Future<String?> lastRoom(SqliteReadContext tx) async =>
      (await tx.get('''SELECT coalesce(
        (SELECT figure FROM room_state ORDER BY opened DESC LIMIT 1),
        (SELECT figure FROM messages ORDER BY created DESC,id DESC LIMIT 1)
      ) AS figure'''))['figure']
          as String?;

  Future<void> rememberRoom(String id) => db.execute(
    '''INSERT INTO room_state(figure,opened) SELECT id,(SELECT coalesce(max(opened),0)+1 FROM room_state)
       FROM figures WHERE id=? AND id IS NOT (SELECT figure FROM room_state ORDER BY opened DESC LIMIT 1)
       ON CONFLICT(figure) DO UPDATE SET opened=excluded.opened''',
    [id],
  );

  Future<void> toggleDirecting(String id) => db.execute(
    '''INSERT INTO room_state(figure,opened,directing)
       SELECT id,(SELECT coalesce(max(opened),0)+1 FROM room_state),1 FROM figures WHERE id=?
       ON CONFLICT(figure) DO UPDATE SET directing=1-room_state.directing''',
    [id],
  );

  // A message's parent never changes. Selecting an earlier branch changes only the cursor.
  Future<List<Message>> history(
    String id,
    String? head, {
    SqliteReadContext? snapshot,
  }) async {
    if (head == null) return [];
    // Deduplicate only the ancestry keys. Foreign keys permit a closed loop
    // in damaged data. Including a changing depth in the recursive row
    // prevents deduplication and also makes SQLite sort the full message text.
    final rows = await (snapshot ?? db).getAll(
      '''WITH RECURSIVE path(id,parent) AS (
      SELECT id,parent FROM messages WHERE figure=?1 AND id=?2
      UNION SELECT m.id,m.parent FROM messages m JOIN path p ON m.id=p.parent WHERE m.figure=?1
    ) SELECT m.*, (SELECT json_group_array(name) FROM attachments WHERE message=m.id) AS filenames
      FROM path JOIN messages m ON m.id=path.id''',
      [id, head],
    );
    if (rows.isEmpty) return [];
    final messages = {for (final row in rows) row['id']: Message.fromRow(row)};
    final branch = <Message>[];
    for (String? cursor = head; cursor != null;) {
      final message = messages.remove(cursor);
      if (message == null) {
        throw const FormatException(
          'The conversation has broken message ancestry.',
        );
      }
      branch.add(message);
      cursor = message.parent;
    }
    return branch.reversed.toList();
  }

  // Represent the act of sharing a picture on every eligible branch, even
  // after its pixels are no longer in the current multimodal request. Derive
  // it from committed attachment MIME, never a filename or invented user prose.
  Future<Map<String, String>> attachmentContextFor(
    Figure figure,
    List<Message> messages,
  ) async {
    final attached = {
      for (final m in messages)
        if (m.files.isNotEmpty) m.id: m,
    };
    final documents = <String, String>{};
    if (attached.isEmpty) return documents;
    final partner = figure.partner.toLowerCase() == 'you'
        ? 'Your partner'
        : figure.partner;
    for (final r in await db.getAll(
      "SELECT message, name, mime, CASE WHEN mime LIKE 'text/%' THEN body END AS body "
      "FROM attachments WHERE message IN (SELECT value FROM json_each(?)) ORDER BY rowid",
      [jsonEncode(attached.keys.toList())],
    )) {
      final String message = r['message'];
      final mime = r['mime'] as String;

      final context = mime.startsWith('image/')
          ? (attached[message]!.directed
                ? '[Scene reference picture supplied by the director.]'
                : '[$partner shows you a picture.]')
          : mime.startsWith('text/')
          ? 'Attached ${r['name']}\n${utf8.decode(r['body'])}'
          : null;
      if (context != null) {
        documents[message] = [?documents[message], context].join('\n\n');
      }
    }
    return documents;
  }

  // Parent describes ancestry; expectedHead describes concurrent cursor ownership.
  // They are deliberately different during edits and alternative branches.
  // The compare-and-advance and all message bytes commit together; a failed CAS
  // must not leave a phantom turn, and moving the cursor must not mutate earlier
  // messages used in recollection fingerprints, diary coverage or sync.
  Future<String> append(
    String figure,
    String? parent,
    String? expectedHead,
    String role,
    String body, {
    List<TurnFile> files = const [],
    bool directed = false,
  }) => db.writeTransaction((tx) async {
    final id = randomId();
    if ((await tx.execute(
      'UPDATE figures SET head=? WHERE id=? AND head IS ? RETURNING id',
      [id, figure, expectedHead],
    )).isEmpty) {
      throw StateError(
        'The active conversation changed. Select the intended branch and retry.',
      );
    }
    await tx.execute(
      'INSERT INTO messages(id,figure,parent,role,body,created,directed) VALUES(?,?,?,?,?,?,?)',
      [
        id,
        figure,
        parent,
        role,
        body,
        DateTime.now().microsecondsSinceEpoch,
        directed ? 1 : 0,
      ],
    );
    for (final file in files) {
      await tx.execute('INSERT INTO attachments VALUES(?,?,?,?,?,?)', [
        randomId(),
        figure,
        id,
        file.name,
        file.mime,
        file.bytes,
      ]);
    }
    return id;
  });

  Future<List<Memory>> memories(String id) async => (await db.getAll(
    'SELECT * FROM memories WHERE figure=? ORDER BY pinned DESC,rowid DESC',
    [id],
  )).map(Memory.fromRow).toList();

  // A reply belongs to the user turn sent to the provider. A cursor move
  // during inference may change what is on screen, but cannot orphan it.
  Future<bool> saveReply(
    String figure,
    String parent,
    String? expectedHead,
    String body, {
    required String id,
  }) => db.writeTransaction((tx) async {
    if ((await tx.execute(
      """INSERT INTO messages(id,figure,parent,role,body,created)
        SELECT ?,figure,id,'assistant',?,? FROM messages WHERE id=? AND figure=? AND role='user' RETURNING id""",
      [id, body, DateTime.now().microsecondsSinceEpoch, parent, figure],
    )).isEmpty) {
      throw StateError('The originating user message was deleted.');
    }
    return (await tx.execute(
      'UPDATE figures SET head=? WHERE id=? AND head IS ? RETURNING id',
      [id, figure, expectedHead],
    )).isNotEmpty;
  });

  Future<({String text, List<TurnFile> files})?> unsay(
    String figure,
    String id,
  ) => db.writeTransaction((tx) async {
    final row = await tx.getOptional(
      """SELECT body,parent FROM messages WHERE id=? AND figure=? AND role='user'
      AND id=(SELECT head FROM figures WHERE id=?) AND NOT EXISTS(SELECT 1 FROM messages WHERE parent=?)""",
      [id, figure, figure, id],
    );
    if (row == null) return null;
    await tx.execute('UPDATE figures SET head=? WHERE id=?', [
      row['parent'],
      figure,
    ]);
    final files = await messageFiles(tx, id);
    await tx.execute('DELETE FROM messages WHERE id=?', [id]);
    return (text: row['body'] as String, files: files);
  });

  // OpenRouter uses this opaque value for routing and cache affinity. This
  // table stays outside backup and sync. A new Figure, What If, or erased
  // conversation must never disclose an earlier conversation's identity.
  // The no-op upsert keeps an existing token and lets RETURNING report it.
  Future<String> routerSession(String figure) async => (await db.execute(
    'INSERT INTO router_sessions(figure,token) VALUES(?,?) '
    'ON CONFLICT(figure) DO UPDATE SET token=token RETURNING token',
    [figure, randomId(16)],
  )).single['token'];

  // Erase is neither Figure deletion nor merely clearing the active cursor.
  // It removes all branches and other conversation-derived content, not the
  // owner's authored identity/album or pinned memories. The era identifies
  // obsolete history across devices; the sync projection and local deletion
  // triggers must agree about it. A retained pin becomes standalone, so dropping
  // its old source links matters for Actor eligibility after the transcript dies.
  // Explicit memory deletion is still terminal even for a pinned memory.
  Future<void> eraseHistory(String figure) => db.writeTransaction((tx) async {
    await tx.execute(
      'INSERT INTO eras VALUES(?,?) ON CONFLICT(id) DO UPDATE SET generation=excluded.generation',
      [figure, randomId()],
    );
    for (final statement in [
      'UPDATE figures SET head=NULL WHERE id=?',
      'DELETE FROM messages WHERE figure=?',
      'DELETE FROM diaries WHERE figure=?',
      'DELETE FROM memories WHERE figure=? AND pinned=0',
      // Retained memories are standalone after an erase. Publish the detached
      // row with the transcript's deletion so peers also lose its source links.
      "UPDATE memories SET sources='[]' WHERE figure=? AND sources!='[]'",
      """DELETE FROM assets WHERE figure=? AND
        (kind IN ('fictional thought','excluded transcript','source transcript','attachment','memory for review')
          OR kind='legacy record' AND substr(name,1,instr(name,'.')-1) IN
          ('canonical','reply','card','inner','reflection','recall','memory','diary','maintenance','turn')
          OR kind='legacy record' AND (name GLOB 'recovery.turns*' OR name GLOB 'wire.edits*'
          OR name GLOB 'scene.bodies*' OR name GLOB 'whatif.private.*' OR name GLOB 'whatif.event.*'
          OR name GLOB 'whatif.branch.*' OR name GLOB 'whatif.scene.cursor*'))""",
      'DELETE FROM drafts WHERE figure=?',
    ]) {
      await tx.execute(statement, [figure]);
    }
  });

  // A scenario is an independently authored Figure, not a transcript fork
  // that continues inheriting the main room's live identity or model selection.
  // Snapshot the effective routes (including shared defaults), portrait and
  // voice together; a later settings edit must not rewrite the earlier scenario.
  // Privacy/spending switches are not blindly cloned via the text field map.
  Future<String> createWhatIf(
    Figure selected,
    String premise,
  ) => db.writeTransaction((tx) async {
    final id = randomId();
    // Copy the committed identity and route together. The room widget may
    // predate a sync pull or an owner edit made while naming the branch.
    final parent = await figure(selected.id, snapshot: tx);
    await Figure.insertFields(tx, {
      ...parent.fields,
      'id': id,
      'parentFigure': parent.parentFigure ?? parent.id,
      'scenarioTitle': 'What if · ${parent.name}',
      'scene': premise,
    });
    await parent.route.save(tx, id);
    final director = await directorFor(parent.id, snapshot: tx);
    if (director.model.isNotEmpty) {
      await director.save(tx, id, role: ModelRole.director);
    }
    for (final asset in await tx.getAll(
      "SELECT id,kind,name FROM assets WHERE figure=? AND (id=? OR kind='voice sample')",
      [parent.id, parent.portrait],
    )) {
      final copy = randomId();
      await tx.execute(
        'INSERT INTO assets SELECT ?,?,kind,name,body FROM assets WHERE id=?',
        [copy, id, asset['id']],
      );
      if (asset['id'] == parent.portrait) {
        await tx.execute('UPDATE figures SET portrait=? WHERE id=?', [
          copy,
          id,
        ]);
        await tx.execute(
          '''INSERT INTO portraitCrops
            SELECT ?||'.'||variant,?,?,variant,x0,y0,x1,y1 FROM portraitCrops WHERE photo=?''',
          [copy, id, copy, parent.portrait],
        );
      }
    }
    return id;
  });

  Future<void> saveFigure(
    String id,
    Map<String, String> fields, {
    String? expected,
    Map<String, String>? opened,
    FigurePhoto? portrait,
    Map<PortraitVariant, Rect> crops = const {},
  }) => db.writeTransaction((tx) async {
    if (expected == null) {
      await Figure.insertFields(tx, {'id': id, ...fields});
    } else {
      final before = await tx.getOptional('SELECT * FROM figures WHERE id=?', [
        id,
      ]);
      if (before == null) {
        throw StateError('This Figure was deleted. Close the Figure editor.');
      }
      // Write only what this editor actually changed. A field another editor
      // or device already updated keeps its newer value; the opening snapshot
      // decides ownership, not the whole-row write.
      final changed = {
        for (final entry in fields.entries)
          if (opened == null ||
              entry.value != (opened[entry.key] ?? before[entry.key]))
            entry.key: entry.value,
      };
      // A newer identity from elsewhere blocks only an editor that changes
      // the identity; other fields merge.
      if (changed.containsKey('soul') && before['soul'] != expected) {
        throw StateError('This identity changed. Reopen the Figure editor.');
      }
      if (changed.isNotEmpty) {
        await tx.execute(
          'UPDATE figures SET ${changed.keys.map((k) => "$k=?").join(",")} WHERE id=?',
          [...changed.values, id],
        );
      }
    }
    // Commit the original photo and active reference with the editor save so
    // Barghest sees a complete Figure and a canceled draft leaves no asset.
    if (portrait != null) {
      final photo = await insertPhoto(tx, id, portrait, select: true);
      await _storePortraitCrops(tx, photo, id, crops);
    }
  });

  static Future<String> insertPhoto(
    SqliteWriteContext tx,
    String figure,
    FigurePhoto photo, {
    bool select = false,
  }) async {
    final id = randomId();
    await tx.execute('INSERT INTO assets VALUES(?,?,?,?,?)', [
      id,
      figure,
      'photo',
      photo.name,
      photo.bytes,
    ]);
    await tx.execute(
      'UPDATE figures SET portrait=${select ? '?' : 'COALESCE(portrait,?)'} WHERE id=?',
      [id, figure],
    );
    return id;
  }

  static const _portraitCrops =
      'SELECT variant,x0,y0,x1,y1 FROM portraitCrops WHERE photo=?';

  static Map<PortraitVariant, Rect> _readPortraitCrops(
    Iterable<Map<String, Object?>> rows,
  ) => {
    for (final row in rows)
      PortraitVariant.values.byName(row['variant'] as String): Rect.fromLTRB(
        (row['x0'] as num).toDouble(),
        (row['y0'] as num).toDouble(),
        (row['x1'] as num).toDouble(),
        (row['y1'] as num).toDouble(),
      ),
  };

  Future<Map<PortraitVariant, Rect>> portraitCrops(String photo) async =>
      _readPortraitCrops(await db.getAll(_portraitCrops, [photo]));

  Stream<Map<PortraitVariant, Rect>> watchPortraitCrops(String photo) =>
      db.watch(_portraitCrops, parameters: [photo]).map(_readPortraitCrops);

  Future<void> savePortraitCrops(
    String photo,
    Map<PortraitVariant, Rect> crops,
  ) => db.writeTransaction((tx) async {
    final asset = await tx.getOptional(
      "SELECT figure FROM assets WHERE id=? AND kind='photo'",
      [photo],
    );
    if (asset == null) throw StateError('This photo was deleted.');
    await _storePortraitCrops(tx, photo, asset['figure'], crops);
  });

  static Future<void> _storePortraitCrops(
    SqliteWriteContext tx,
    String photo,
    String figure,
    Map<PortraitVariant, Rect> crops,
  ) async {
    // Reset is a full-image rectangle, an ordinary edit. A deletion would
    // outrank a crop made on another device before the two had synced.
    for (final entry in crops.entries) {
      final rect = entry.value, variant = entry.key.name;
      await tx.execute(
        '''INSERT INTO portraitCrops VALUES(?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET x0=excluded.x0,y0=excluded.y0,x1=excluded.x1,y1=excluded.y1
        WHERE x0!=excluded.x0 OR y0!=excluded.y0 OR x1!=excluded.x1 OR y1!=excluded.y1''',
        [
          '$photo.$variant',
          figure,
          photo,
          variant,
          rect.left,
          rect.top,
          rect.right,
          rect.bottom,
        ],
      );
    }
  }

  Future<void> deleteMemory(String figure, String id) =>
      db.execute('DELETE FROM memories WHERE id=? AND figure=?', [id, figure]);

  Future<void> setMemoryPin(String figure, String id, bool pinned) =>
      db.execute(
        'UPDATE memories SET pinned=? WHERE id=? AND figure=? AND pinned!=?',
        [pinned ? 1 : 0, id, figure, pinned ? 1 : 0],
      );

  Future<bool> saveMemory(
    String figure, {
    String? id,
    required String kind,
    required String body,
    required String trigger,
    required String horizon,
    required String chapter,
    required bool retired,
  }) async {
    // This is the owner authoring path, independent of the selected kind.
    // An open editor must never put back a pin or source list changed by sync.
    return (await db.execute(
      id != null
          ? 'UPDATE memories SET kind=?,body=?,trigger=?,horizon=?,chapter=?,retired=? WHERE id=? AND figure=? RETURNING id'
          : 'INSERT INTO memories(kind,body,trigger,horizon,chapter,retired,id,figure,pinned) VALUES(?,?,?,?,?,?,?,?,1) RETURNING id',
      [
        kind,
        body,
        trigger,
        horizon,
        chapter,
        retired ? 'yes' : '',
        id ?? randomId(),
        figure,
      ],
    )).isNotEmpty;
  }
}

final _providerRef = RegExp(r'^provider:[a-z][a-z0-9-]{0,47}$');
// Portability is a positive identifier test shared by backup, sync and card
// export. The real connection and its credentials are configured locally;
// a model label alone is not a destination. Do not widen this to arbitrary
// endpoint strings to fix an import: private connection behavior intentionally
// differs among encrypted backup, peer merge and editable card (see audit).
bool isProviderRef(Object? value) =>
    value is String && _providerRef.hasMatch(value);

const privateConnection = {'endpoint': '', 'pin': ''};
const privateModel = {...privateConnection, 'model': 'Custom model'};

String modelPreference(String figure, String url, String model) =>
    'model.$figure.${jsonEncode([url, model])}';

// User records shared by encrypted backup and signed sync. The explicit
// column lists are the authorized wire projections. Backups additionally
// preserve local drafts and thought schedules. Signed branch cursors and
// erasure generations are ledger projections rather than portable tables.

// Treat each added column as a data-format and disclosure decision, not simply
// a schema update. Inspect backup.dart, sync.dart, figure_file.dart and the
// protection audit: they share record definitions but intentionally differ in
// which local preferences, model selections and branch state travel. Never
// replace explicit projections with SELECT * from all tables. New fields must
// have a defined restore/default behavior and compatible receiving-side logic.
final portableRecords = <String, List<String>>{
  'figures': [
    'id',
    'name',
    'soul',
    'sex',
    'partner',
    'relationship',
    'style',
    'portrait',
    ...figureTextColumns,
    ...figureOptionColumns,
    'replyRules',
    'parentFigure',
    'scenarioTitle',
  ],
  'routes': ['id', ...modelColumns],
  'weather': ['id', 'name', 'latitude', 'longitude', 'unit', 'enabled'],
  'directors': ['id', ...modelColumns],
  'souls': ['id', ...modelColumns],
  'coverage': ['id', 'figure', 'exchange', 'output', 'day'],
  'messages': ['id', 'figure', 'parent', 'role', 'body', 'created', 'directed'],
  'memories': [
    'id',
    'figure',
    'kind',
    'body',
    'pinned',
    ...memoryDefaults.keys,
  ],
  'diaries': ['id', 'figure', 'body', 'created', 'sources'],
  'assets': ['id', 'figure', 'kind', 'name', 'body'],
  'portraitCrops': ['id', 'figure', 'photo', 'variant', 'x0', 'y0', 'x1', 'y1'],
  'profile': ['id', 'about', 'name', 'pronouns'],
  'preferences': ['key', 'value'],
  'recollections': ['id', 'figure', 'first', 'last', 'body', 'basis'],
  'omissions': ['id', 'figure'],
  'writing': ['id', 'writer', 'diary', 'learn'],
  'attachments': ['id', 'figure', 'message', 'name', 'mime', 'body'],
};

const everyFigureId = 'every';
// Authored Figure text beyond name and Soul. The schema and sync share it.
const figureTextColumns = [
  'knowledge',
  'scene',
  'lore',
  'thoughtVoice',
  'instincts',
  'appearance',
  'interaction',
  'narration',
  'voiceExample',
  ...afterDarkColumns,
];
// What the owner likes with this one Figure under After Dark, in their own
// words. Each Figure has its own (owner's direction, December 11, 2026).
const afterDarkColumns = [
  'darkBody',
  'darkActs',
  'darkRoles',
  'darkKinks',
  'darkTalk',
];
// Label and minimum editor lines for each authored Figure field. The editable
// card names its fields with the same labels.
const figureFieldLabels = {
  'name': ('Figure name', 1),
  'soul': ('Identity', 5),
  'appearance': ('Appearance', 2),
  'instincts': ('Likes, dislikes & habits', 2),
  'relationship': ('Your relationship', 2),
  'partner': ('What this Figure calls you', 1),
  'interaction': ('How you interact', 2),
  'style': ('Speaking voice & style', 3),
  'voiceExample': ('Dialogue examples', 2),
  'thoughtVoice': ('Wandering thought voice', 2),
  'scene': ('Scene', 3),
  'narration': ('Narration style', 2),
  'knowledge': ('Who knows what', 2),
  'lore': ('World lore', 2),
  'darkBody': ('What you love about this Figure’s body', 2),
  'darkActs': ('What you want the two of you to do', 2),
  'darkRoles': ('Who runs it', 2),
  'darkKinks': ('Kinks and dynamic', 2),
  'darkTalk': ('Looks and dirty talk', 2),
};
const figureOptionColumns = ['afterDark', 'shareBirthday', 'realTime'];
const memoryDefaults = {
  'trigger': '',
  'horizon': 'Weekly',
  'chapter': '',
  'sources': '[]',
  'retired': '',
};
const modelColumns = [
  'model',
  'endpoint',
  'pin',
  'effort',
  'budget',
  'capacity',
  'temperature',
];

// Recorded regression (3.0.35; repaired in a9723c5): rebuilding figures via
// rename/create/drop redirected child foreign keys to figures_v17. Dropping
// the old table cascaded through the populated vault, and the sync triggers
// marked those child deletions for publication. A local DDL mistake could reach
// peers. Do not assume an ordinary table rebuild preserves FK relationships:
// inspect the dependent schema, replication effects and populated data before
// introducing a migration, and preserve original vaults until it is verified.
// A new vault receives the whole current schema in one transaction. Sync adds
// its own tracking tables and triggers atomically at first enrollment.
String _messageChild(String key) =>
    'FOREIGN KEY(figure,$key) REFERENCES messages(figure,id) ON DELETE CASCADE';

// SQLite expresses ownership so all writers agree, including sync and restore.
// Cross-record foreign keys include the Figure; a reference to a message/photo
// in another Figure is not a valid local relationship. Defer cursor/portrait
// and replicated reference resolution where the rows arrive as one transaction.
// Do not replace constraints with UI-only checks: an offline peer or archive
// can supply rows without ever exercising that editor. Sync's reference
// settlement applies these relationships after all incoming records are known.
final _schema =
    '''
CREATE TABLE figures(id TEXT PRIMARY KEY, name TEXT NOT NULL, soul TEXT NOT NULL,
  partner TEXT NOT NULL, relationship TEXT NOT NULL, style TEXT NOT NULL, head TEXT, portrait TEXT,
  ${figureTextColumns.map((c) => "$c TEXT NOT NULL DEFAULT ''").join(',')},
  ${figureOptionColumns.map((c) => "$c TEXT NOT NULL DEFAULT '' CHECK($c IN ('','on'))").join(',')},
  replyRules TEXT NOT NULL DEFAULT '', sex TEXT NOT NULL DEFAULT '' CHECK(sex IN ('','male','female')),
  parentFigure TEXT REFERENCES figures(id) ON DELETE SET NULL, scenarioTitle TEXT,
  FOREIGN KEY(id,head) REFERENCES messages(figure,id) DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY(id,portrait) REFERENCES assets(figure,id) DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE messages(id TEXT PRIMARY KEY, figure TEXT NOT NULL REFERENCES figures ON DELETE CASCADE,
  parent TEXT CHECK(parent!=id), role TEXT NOT NULL CHECK(role IN ('user','assistant')),
  body TEXT NOT NULL, created INTEGER NOT NULL, directed INTEGER NOT NULL DEFAULT 0, UNIQUE(figure,id),
  FOREIGN KEY(figure,parent) REFERENCES messages(figure,id));
CREATE INDEX message_order ON messages(figure,created);
CREATE INDEX message_children ON messages(parent);
CREATE TABLE memories(id TEXT PRIMARY KEY, figure TEXT NOT NULL REFERENCES figures ON DELETE CASCADE,
  kind TEXT NOT NULL, body TEXT NOT NULL, pinned INTEGER NOT NULL,
  ${memoryDefaults.entries.map((e) => "${e.key} TEXT NOT NULL DEFAULT '${e.value}'").join(',')});
CREATE INDEX memory_figure ON memories(figure);
CREATE TABLE diaries(id TEXT PRIMARY KEY, figure TEXT NOT NULL REFERENCES figures ON DELETE CASCADE,
  body TEXT NOT NULL, created INTEGER NOT NULL, sources TEXT NOT NULL DEFAULT '[]');
CREATE INDEX diary_order ON diaries(figure,created,id);
CREATE TABLE recollections(figure TEXT NOT NULL, first TEXT NOT NULL, last TEXT NOT NULL,
  body TEXT NOT NULL, id TEXT GENERATED ALWAYS AS (first||'~'||last) VIRTUAL,
  basis TEXT NOT NULL DEFAULT '', PRIMARY KEY(figure,first,last), ${_messageChild('first')}, ${_messageChild('last')});
CREATE UNIQUE INDEX recall_id ON recollections(id);
CREATE TABLE preferences(key TEXT PRIMARY KEY, value TEXT NOT NULL);
-- The current witness and the owner's decision to pair belong to this file.
-- Pairing activation and local disconnect never depend on another store.
CREATE TABLE sync_meta(id INTEGER PRIMARY KEY CHECK(id=1),device TEXT NOT NULL,seed TEXT NOT NULL,
  pulling INTEGER NOT NULL DEFAULT 0, paired INTEGER NOT NULL DEFAULT 0, epoch TEXT, rev INTEGER, digest TEXT);
CREATE TABLE assets(id TEXT PRIMARY KEY, figure TEXT NOT NULL REFERENCES figures ON DELETE CASCADE,
  kind TEXT NOT NULL, name TEXT NOT NULL, body BLOB NOT NULL, UNIQUE(figure,id));
CREATE INDEX figure_assets ON assets(figure,kind);
${ModelRole.values.map((r) => '${_modelTable(r.table)};').join('\n')}
CREATE TABLE profile(id TEXT PRIMARY KEY CHECK(id='every'), about TEXT NOT NULL,
  name TEXT NOT NULL DEFAULT '', pronouns TEXT NOT NULL DEFAULT '');
CREATE TABLE drafts(figure TEXT PRIMARY KEY REFERENCES figures ON DELETE CASCADE, body TEXT NOT NULL);
$_roomStateSchema;
CREATE TABLE omissions(id TEXT PRIMARY KEY, figure TEXT NOT NULL, ${_messageChild('id')});
CREATE TABLE attachments(id TEXT PRIMARY KEY, figure TEXT NOT NULL,
  message TEXT NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL, body BLOB NOT NULL, ${_messageChild('message')});
CREATE INDEX attachment_message ON attachments(message);
CREATE TABLE writing(id TEXT PRIMARY KEY REFERENCES figures ON DELETE CASCADE,
  writer TEXT NOT NULL, diary INTEGER NOT NULL, learn INTEGER NOT NULL);
CREATE TABLE wandering(figure TEXT PRIMARY KEY, head TEXT NOT NULL, slot INTEGER NOT NULL, body TEXT, ${_messageChild('head')});
CREATE TABLE coverage(id TEXT PRIMARY KEY, figure TEXT NOT NULL,
  exchange TEXT NOT NULL, output TEXT NOT NULL, day TEXT NOT NULL, UNIQUE(exchange,output), ${_messageChild('exchange')});
CREATE TABLE weather(id TEXT PRIMARY KEY REFERENCES figures ON DELETE CASCADE, name TEXT NOT NULL,
  latitude REAL NOT NULL, longitude REAL NOT NULL, unit TEXT NOT NULL, enabled INTEGER NOT NULL);
CREATE TABLE portraitCrops(id TEXT PRIMARY KEY NOT NULL,
  figure TEXT NOT NULL, photo TEXT NOT NULL,
  variant TEXT NOT NULL CHECK(variant IN ('desktop','mobilePortrait','mobileLandscape')),
  x0 REAL NOT NULL, y0 REAL NOT NULL, x1 REAL NOT NULL, y1 REAL NOT NULL, CHECK(id=photo||'.'||variant),
  CHECK(x0>=0 AND x1-x0>=0.049 AND x1<=1 AND y0>=0 AND y1-y0>=0.049 AND y1<=1),
  FOREIGN KEY(figure,photo) REFERENCES assets(figure,id) ON DELETE CASCADE);
CREATE INDEX portrait_crops_photo ON portraitCrops(photo);
-- The router session stays on this installation, outside backup and sync. A
-- synced erase marker still invalidates it on every peer.
CREATE TABLE router_sessions(figure TEXT PRIMARY KEY REFERENCES figures(id) ON DELETE CASCADE,
  token TEXT NOT NULL);
CREATE TABLE eras(id TEXT PRIMARY KEY REFERENCES figures(id) ON DELETE CASCADE, generation TEXT NOT NULL);
CREATE TRIGGER reset_router_INSERT AFTER INSERT ON eras
  BEGIN DELETE FROM router_sessions WHERE figure=NEW.id; END;
CREATE TRIGGER reset_router_UPDATE AFTER UPDATE ON eras WHEN OLD.generation!=NEW.generation
  BEGIN DELETE FROM router_sessions WHERE figure=NEW.id; END;
-- Every route scope shares one sentinel. SQLite cascades per-Figure routes.
$_removeFigurePreferences;
PRAGMA user_version=$vaultVersion;
''';

String _modelTable(String table) =>
    '''CREATE TABLE $table(id TEXT PRIMARY KEY, model TEXT, endpoint TEXT, pin TEXT,
  effort TEXT, budget INTEGER, capacity INTEGER, temperature REAL,
  figure TEXT GENERATED ALWAYS AS (NULLIF(id,'$everyFigureId')) VIRTUAL REFERENCES figures(id) ON DELETE CASCADE)''';

const _removeFigurePreferences =
    '''CREATE TRIGGER remove_figure_preferences AFTER DELETE ON figures
  BEGIN DELETE FROM preferences WHERE key='voice.'||OLD.id OR instr(key,'model.'||OLD.id||'.')=1
  OR instr(key,'model.director.'||OLD.id||'.')=1 OR instr(key,'model.soul.'||OLD.id||'.')=1; END''';

// The three model roles have the same controls and separate selections. The
// Actor writes replies, the Director writes the diary and memories, and the
// Soul model compiles a Figure for the Actor when the owner asks it to.
enum ModelRole {
  actor('routes', 'Actor', 'route'),
  director('directors', 'Director', 'director'),
  soul('souls', 'Soul', 'soulModel');

  final String table, label, card;
  const ModelRole(this.table, this.label, this.card);
  // The owner of a remembered offering's controls (modelPreference).
  String scope(String id) => this == actor ? id : '$name.$id';
}

const soulCompileKind = 'Soul compile';

// What the Soul model wrote for one Figure, with what it was written from.
// basis is the digest of the authored text it read: a different digest today
// means the owner has edited the Figure since. The owner can change the text
// itself in Soul Engine; edited is when they last did, and is absent from a
// compile nobody has touched.
class SoulCompile {
  final String mode, text, model, basis, size;
  final int at;
  final int? edited;
  const SoulCompile({
    required this.mode,
    required this.text,
    required this.model,
    required this.basis,
    required this.size,
    required this.at,
    this.edited,
  });
  static SoulCompile? from(String mode, String? stored) {
    if (stored == null) return null;
    final row = jsonDecode(stored) as Map;
    return SoulCompile(
      mode: mode,
      text: row['text'],
      model: row['model'],
      basis: row['basis'],
      size: row['size'],
      at: row['at'],
      edited: row['edited'],
    );
  }

  /// The same compile with the owner's wording in place of the model's.
  SoulCompile rewritten(String words, int when) => SoulCompile(
    mode: mode,
    text: words,
    model: model,
    basis: basis,
    size: size,
    at: at,
    edited: when,
  );

  Map<String, Object?> get fields => {
    'text': text,
    'model': model,
    'basis': basis,
    'size': size,
    'at': at,
    'edited': ?edited,
  };
}

// A model route is all-or-nothing. Null model in a Figure override means
// inherit the Every Figure row; null temperature in a selected route means
// omit that sampler. Per-column COALESCE between shared and explicit choices
// would erase this distinction. Actor and Director have identical controls
// but different independent selection rows and call purposes.
class ModelSettings {
  final String model, endpoint, pin, effort;
  final int budget, capacity;
  final double? temperature;
  // Catalog selection or the owner's manual image-input setting determines
  // the saved capability. The UI and dispatch check must agree.
  bool get acceptsImages => pin.startsWith('vision');
  const ModelSettings({
    this.model = '',
    this.endpoint = '',
    this.pin = '',
    this.effort = 'default',
    this.budget = 4300,
    this.capacity = 16384,
    this.temperature,
  });
  factory ModelSettings.from(Map? row) {
    if (row == null || row['model'] == null) return const ModelSettings();
    return ModelSettings(
      model: row['model'],
      endpoint: row['endpoint'],
      pin: row['pin'],
      effort: row['effort'],
      budget: row['budget'],
      capacity: row['capacity'],
      temperature: row['temperature'],
    );
  }
  Map<String, Object?> get fields => {
    'model': model,
    'endpoint': endpoint,
    'pin': pin,
    'effort': effort,
    'budget': budget,
    'capacity': capacity,
    'temperature': temperature,
  };
  Future<void> save(
    SqliteWriteContext tx,
    String id, {
    ModelRole role = ModelRole.actor,
  }) async {
    final values = fields;
    await tx.execute(
      'INSERT INTO ${role.table}(id,${values.keys.join(',')}) VALUES(${List.filled(values.length + 1, '?').join(',')}) '
      'ON CONFLICT(id) DO UPDATE SET ${values.keys.map((c) => '$c=excluded.$c').join(',')}',
      [id, ...values.values],
    );
  }
}

// Figure fields are authored identity; this object's route, cursor and shared
// profile fields describe a resolved read snapshot. Those latter fields are
// not all part of fields (the authoring/export projection). New Figure fields
// require an explicit decision about identity compiler, editor, persistence,
// What If snapshots, editable export, backup and sync. Do not use _row as
// the public card or whole-row save payload.
class Figure {
  // A committed row or an editor draft keyed by the same column names.
  final Map<String, dynamic> _row;
  final ModelSettings route;
  Figure.fromRow(Map<String, dynamic> row)
    : _row = row,
      route = ModelSettings.from(row);
  Figure({
    required String id,
    required String name,
    required String soul,
    String userName = '',
    String pronouns = '',
    String about = '',
    this.route = const ModelSettings(),
  }) : _row = {
         'id': id,
         'name': name,
         'soul': soul,
         'userName': userName,
         'pronouns': pronouns,
         'about': about,
       };
  String _text(String key) => _row[key] ?? '';
  String get id => _row['id'];
  String get name => _text('name');
  String get soul => _text('soul');
  String get sex => _text('sex');
  String get knowledge => _text('knowledge');
  String get scene => _text('scene');
  String get lore => _text('lore');
  String get thoughtVoice => _text('thoughtVoice');
  String get instincts => _text('instincts');
  String get appearance => _text('appearance');
  String get interaction => _text('interaction');
  String get narration => _text('narration');
  String get voiceExample => _text('voiceExample');
  String get darkBody => _text('darkBody');
  String get darkActs => _text('darkActs');
  String get darkRoles => _text('darkRoles');
  String get darkKinks => _text('darkKinks');
  String get darkTalk => _text('darkTalk');
  String get replyRules => _text('replyRules');
  String get relationship => _text('relationship');
  String get style => _text('style');
  String get about => _text('about');
  String get userName => _text('userName');
  String get pronouns => _text('pronouns');
  String get nickname => _row['partner'] ?? 'You';
  String? get head => _row['head'];
  String? get portrait => _row['portrait'];
  String? get parentFigure => _row['parentFigure'];
  String? get roomLabel => _row['scenarioTitle'];
  bool get directing => _row['directing'] == 1;
  bool get followsDefault => _row['route_owner'] != id;
  bool get afterDark => _row['afterDark'] == 'on';
  bool get shareBirthday => _row['shareBirthday'] == 'on';
  bool get realTime => _row['realTime'] == 'on';
  // The compiled Figure for the mode this Figure is in, when one was made.
  String get compileMode => afterDark ? 'afterDark' : 'plain';
  String? get compiledRecord => _row['compiled'];
  late final SoulCompile? compiled = SoulCompile.from(
    compileMode,
    compiledRecord,
  );
  String get userDisplayName => userName.isEmpty ? 'You' : userName;
  String get partner => nickname.isNotEmpty && nickname.toLowerCase() != 'you'
      ? nickname
      : userDisplayName;
  String get label => roomLabel ?? name;
  Map<String, Object?> get fields => {
    for (final c in [
      'id',
      'name',
      'soul',
      'sex',
      ...figureTextColumns,
      'replyRules',
      'partner',
      'relationship',
      'style',
    ])
      c: c == 'partner' ? nickname : _text(c),
  };
  static Future<void> insertFields(
    SqliteWriteContext tx,
    Map<String, Object?> values,
  ) async {
    await tx.execute(
      'INSERT INTO figures(${values.keys.join(',')}) VALUES(${List.filled(values.length, '?').join(',')})',
      values.values.toList(),
    );
  }

  Future<void> insert(SqliteWriteContext tx) async {
    await insertFields(tx, fields);
    if (!followsDefault) await route.save(tx, id);
  }
}

final narratorAsides = RegExp(r'\(\(([\s\S]*?)\)\)');

/// The last message of every branch of one Figure except the open one,
/// mapped to how many of that branch's messages the open chat does not show.
/// Revise, Edit reply and Regenerate on an earlier message add a sibling and
/// move the cursor, so the turns that followed stay on a branch that ends in
/// one of these. [all] is every message of the Figure; [head] is its cursor.
Map<String, int> otherBranchEnds(Iterable<Message> all, String? head) {
  final byId = {for (final m in all) m.id: m};
  final parents = {for (final m in all) m.parent};
  final shown = <String>{};
  for (var m = byId[head]; m != null && shown.add(m.id); m = byId[m.parent]) {}
  final ends = <String, int>{};
  for (final leaf in all) {
    if (parents.contains(leaf.id) || shown.contains(leaf.id)) continue;
    // A parent loop cannot be opened as a chat, so it is not offered as one.
    final seen = <String>{};
    Message? m = leaf;
    while (m != null && !shown.contains(m.id) && seen.add(m.id)) {
      m = byId[m.parent];
    }
    if (m == null || shown.contains(m.id)) ends[leaf.id] = seen.length;
  }
  return ends;
}

class Message {
  String get publicText => role == 'user' && !directed
      ? body.replaceAll(narratorAsides, '').trim()
      : body;
  String speaker(Figure f) => directed
      ? 'Director'
      : role == 'user'
      ? f.userDisplayName
      : f.name;
  final bool directed;
  final String id, role, body;
  final String? parent;
  final List<String> files;
  final int created;
  const Message(
    this.id,
    this.parent,
    this.role,
    this.body, [
    this.files = const [],
    this.created = 0,
    this.directed = false,
  ]);
  factory Message.fromRow(sqlite.Row r) => Message(
    r['id'],
    r['parent'],
    r['role'],
    r['body'],
    r.containsKey('filenames') && r['filenames'] != '[]'
        ? (jsonDecode(r['filenames']) as List).cast<String>()
        : const [],
    r['created'] ?? 0,
    r['directed'] == 1,
  );
}

class Memory {
  static const kinds = [
    'User-authored',
    'Established fact',
    'Observed event',
    'Figure interpretation',
    'Hypothetical',
    'Promise',
    'Unresolved thread',
    'Correction',
  ];
  final String id, kind, body;
  final bool pinned;
  final String trigger, horizon, chapter, sources;
  final bool retired;
  const Memory(
    this.id,
    this.kind,
    this.body,
    this.pinned, {
    this.trigger = '',
    this.horizon = 'Weekly',
    this.chapter = '',
    this.sources = '[]',
    this.retired = false,
  });
  factory Memory.fromRow(sqlite.Row r) => Memory(
    r['id'],
    r['kind'],
    r['body'],
    r['pinned'] == 1,
    trigger: r['trigger'],
    horizon: r['horizon'],
    chapter: r['chapter'],
    sources: r['sources'],
    retired: r['retired'] == 'yes',
  );
}

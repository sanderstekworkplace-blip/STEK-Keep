import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:keep/appearance.dart';
import 'package:keep/studio.dart';
import 'package:keep/vault.dart';
import 'package:keep/backup.dart';
import 'package:keep/providers.dart';
import 'package:keep/sync.dart' show VaultSync;
import 'package:keep/request_stats.dart';
import 'package:keep/conversation.dart' show Inference;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:sqlite_async/sqlite_async.dart' show SqliteWriteContext;
import 'package:keep/figure_file.dart';
import 'package:keep/figure_card.dart';
import 'package:archive/archive.dart';
import 'package:keep/cloned_voice.dart';

// Returns a current vault's tables and triggers to what schema 23 held.
Future<void> toSchema23(SqliteWriteContext tx) async {
  final edits = await tx.getOptional(
    "SELECT sql FROM sqlite_master WHERE name='sync_figures_UPDATE'",
  );
  if (edits != null) await tx.execute('DROP TRIGGER sync_figures_UPDATE');
  for (final column in afterDarkColumns) {
    await tx.execute('ALTER TABLE figures DROP COLUMN $column');
  }
  if (edits != null) {
    final sql = edits['sql'] as String;
    expect(
      sql,
      contains('voiceExample,${afterDarkColumns.join(',')},afterDark,'),
    );
    await tx.execute(sql.replaceFirst('${afterDarkColumns.join(',')},', ''));
    for (final event in ['INSERT', 'UPDATE', 'DELETE']) {
      await tx.execute('DROP TRIGGER sync_souls_$event');
    }
  }
  await tx.execute('DROP TABLE souls');
  await tx.execute('DROP TRIGGER remove_figure_preferences');
  await tx.execute(
    '''CREATE TRIGGER remove_figure_preferences AFTER DELETE ON figures
  BEGIN DELETE FROM preferences WHERE key='voice.'||OLD.id OR instr(key,'model.'||OLD.id||'.')=1
  OR instr(key,'model.director.'||OLD.id||'.')=1; END''',
  );
  await tx.execute('PRAGMA user_version=23');
}

// A filesystem can fail after writing the first blocks. Drive that point
// deterministically while using real files for the destination and its sibling.
class _InterruptedExport extends Fake implements File {
  @override
  Future<File> copy(String path) async {
    await File(path).writeAsString('partial');
    throw const FileSystemException('Interrupted copy');
  }
}

class _TempPaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String root;
  _TempPaths(this.root);
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getTemporaryPath() async => '$root/temp';
}

class _MemoryStore extends FlutterSecureStoragePlatform
    with MockPlatformInterfaceMixin {
  final values = <String, String>{};
  bool rejectSelection = false;
  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (rejectSelection && key == Vault.activeProfileKey) {
      throw StateError('Credential store unavailable');
    }
    values[key] = value;
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => values[key];
  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async => values.remove(key);
  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(values);
  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      values.clear();
  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => values.containsKey(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('keep-test-');
    await Directory('${root.path}/support').create(recursive: true);
    await Directory('${root.path}/temp').create(recursive: true);
    PathProviderPlatform.instance = _TempPaths(root.path);
    FlutterSecureStoragePlatform.instance = _MemoryStore();
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  Future<Vault> studio() async {
    final vault = await Vault.open();
    addTearDown(vault.close);
    return vault;
  }

  Future<String> insertFigure(Vault vault, String id, String name) async {
    await vault.db.writeTransaction(
      (tx) => Figure(id: id, name: name, soul: 'You are $name.').insert(tx),
    );
    return id;
  }

  test(
    'failed profile activation keeps the old room usable and permits retry',
    () async {
      final current = await studio();
      await current.activate();
      const profile = 'restore-123456789abc';
      final next = await Vault.open(profile: profile);
      await next.markRestored();
      final store = FlutterSecureStoragePlatform.instance as _MemoryStore;
      store.rejectSelection = true;
      await expectLater(next.activate(), throwsStateError);
      expect(store.values[Vault.activeProfileKey], current.profile);
      await insertFigure(current, 'still-open', 'Nell');
      store.rejectSelection = false;
      final retry = await Vault.open(profile: profile, savedRestore: true);
      addTearDown(retry.close);
      await retry.activate();
      expect(store.values[Vault.activeProfileKey], profile);
    },
  );

  test('Save As preserves a previous backup across a partial copy', () async {
    final chosen = File('${root.path}/Keep.keepvault');
    await chosen.writeAsString('previous complete backup');
    await expectLater(
      publishWindowsExport(_InterruptedExport(), chosen),
      throwsA(isA<FileSystemException>()),
    );
    expect(await chosen.readAsString(), 'previous complete backup');
    final staged = await File(
      '${root.path}/verified',
    ).writeAsString('replacement');
    await publishWindowsExport(staged, chosen);
    expect(await chosen.readAsString(), 'replacement');
    expect(await staged.readAsString(), 'replacement');
    expect(
      await root.list().where((e) => e.path.contains('.keep-')).isEmpty,
      isTrue,
    );
  });

  test(
    'invalid ancestry returns an error and restore rolls back the snapshot',
    () async {
      final vault = await studio();
      await insertFigure(vault, 'room', 'Nell');
      final first = await vault.append('room', null, null, 'user', 'First');
      final next = await vault.append(
        'room',
        first,
        first,
        'assistant',
        'Second',
      );
      await vault.db.execute('UPDATE messages SET parent=? WHERE id=?', [
        next,
        first,
      ]);
      await expectLater(vault.history('room', next), throwsFormatException);
      // A perfectly readable active branch can hide damage elsewhere in the
      // same archive. The restore check must cover both components.
      final healthy = await vault.append(
        'room',
        null,
        next,
        'user',
        'New branch',
      );
      expect((await vault.history('room', healthy)).single.body, 'New branch');
      const pass = 'Night air across the yard';
      final source = File('${root.path}/bad.keepvault');
      await exportVault(vault, source, pass, pass);
      final target = await Vault.open(profile: 'restore-123456789abc');
      addTearDown(target.close);
      await expectLater(
        importVault(target, source, pass),
        throwsFormatException,
      );
      expect(await target.figures(), isEmpty);
      expect(await source.exists(), isTrue);
    },
  );

  test('restore rejects missing and binary record identities', () async {
    final source = await studio();
    await insertFigure(source, 'room', 'Nell');
    const pass = 'Light through the willow tree';
    final file = File('${root.path}/identity.keepvault');
    await exportVault(source, file, pass, pass);
    final target = await Vault.open(profile: 'restore-123456789abc');
    addTearDown(target.close);
    for (final invalid in [
      null,
      Uint8List.fromList([42]),
    ]) {
      final archive = sqlite.sqlite3.open(file.path);
      try {
        archive.execute("PRAGMA key='$pass'");
        archive.execute('UPDATE figures SET id=?', [invalid]);
      } finally {
        archive.close();
      }
      await expectLater(importVault(target, file, pass), throwsFormatException);
      expect(await target.figures(), isEmpty);
    }
  });

  test(
    'revising or editing an earlier message keeps the turns that followed',
    () async {
      final vault = await studio();
      await insertFigure(vault, 'room', 'Nell');
      Future<List<Map<String, Object?>>> stored() => vault.db.getAll(
        "SELECT id,parent,role,body,created,directed FROM messages WHERE figure='room' ORDER BY id",
      );
      Future<List<Message>> everything() async => [
        for (final r in await vault.db.getAll(
          "SELECT * FROM messages WHERE figure='room'",
        ))
          Message.fromRow(r),
      ];
      Future<String?> head() async =>
          (await vault.db.get(
                "SELECT head FROM figures WHERE id='room'",
              ))['head']
              as String?;

      // Four exchanges on one path.
      final path = <String>[];
      for (final body in ['T1', 'R1', 'T2', 'R2', 'T3', 'R3', 'T4', 'R4']) {
        path.add(
          await vault.append(
            'room',
            path.lastOrNull,
            path.lastOrNull,
            body.startsWith('T') ? 'user' : 'assistant',
            body,
          ),
        );
      }
      final original = [for (final r in await stored()) Map.of(r)];
      expect(otherBranchEnds(await everything(), await head()), isEmpty);

      // Revise the second user turn: the room appends a sibling under the
      // first reply, then the new reply under that.
      final revised = await vault.append(
        'room',
        path[1],
        path.last,
        'user',
        'T2 revised',
      );
      final answer = await vault.append(
        'room',
        revised,
        revised,
        'assistant',
        'R2 again',
      );
      expect((await vault.history('room', answer)).map((m) => m.body), [
        'T1',
        'R1',
        'T2 revised',
        'R2 again',
      ]);
      expect(otherBranchEnds(await everything(), answer), {path.last: 6});

      // Edit the second reply of the original path: a sibling reply under
      // the same user turn.
      final edited = await vault.append(
        'room',
        path[2],
        answer,
        'assistant',
        'R2 edited',
      );
      expect((await vault.history('room', edited)).map((m) => m.body), [
        'T1',
        'R1',
        'T2',
        'R2 edited',
      ]);
      expect(otherBranchEnds(await everything(), edited), {
        path.last: 5,
        answer: 2,
      });

      // Nothing written before the edits changed, and the original path
      // still reads whole from its last reply.
      final now = {for (final r in await stored()) r['id']: Map.of(r)};
      for (final row in original) {
        expect(now[row['id']], row);
      }
      expect((await vault.history('room', path.last)).map((m) => m.id), path);
      // Opened again, the original path is the chat and the two edits are
      // the other branches.
      expect(otherBranchEnds(await everything(), path.last), {
        answer: 2,
        edited: 1,
      });
      // A cursor in the middle of a path leaves that path's later turns as
      // a branch end too.
      expect(otherBranchEnds(await everything(), path[3])[path.last], 4);
    },
  );

  test('an editable Figure carries a transcript only when asked', () async {
    final vault = await studio();
    await insertFigure(vault, 'f1', 'Nell');
    await insertFigure(vault, 'f2', 'Other');
    await vault.append('f2', null, null, 'user', 'OTHERROOM words');
    String? head;
    Future<String> say(
      String role,
      String body, {
      bool directed = false,
    }) async => head = await vault.append(
      'f1',
      head,
      head,
      role,
      body,
      directed: directed,
    );
    final asked = await say('user', 'Where is the brass key?');
    final answered = await say('assistant', 'In the left drawer.');
    // An earlier version of the first reply, on a branch that is not open.
    await vault.append('f1', asked, answered, 'assistant', 'HIDDEN sibling.');
    await vault.db.execute("UPDATE figures SET head=? WHERE id='f1'", [
      answered,
    ]);
    final left = await say('user', 'OMITTED question');
    await say('assistant', 'OMITTED answer');
    await vault.db.execute("INSERT INTO omissions VALUES(?,'f1')", [left]);
    await say('user', 'Open it. ((ASIDE keep it short))');
    await say('assistant', '*She opens it.*\nDone.');
    await say('user', 'The lamp gutters.', directed: true);
    await say('assistant', 'Dark now.');
    await say('user', '((ASIDE only))');
    await say('assistant', 'Fine.');
    await vault.db.execute("INSERT INTO drafts VALUES('f1','DRAFT words')");

    Future<Map<String, String>> export({required bool transcript}) async => {
      for (final f in ZipDecoder().decodeBytes(
        await encodeFigure(
          vault,
          await vault.figure('f1'),
          transcript: transcript,
        ),
      ))
        f.name: utf8.decode(f.content),
    };

    // Unasked, the archive is the card alone and imports as before.
    expect((await export(transcript: false)).keys, ['Keep Figure.yaml']);

    final files = await export(transcript: true);
    expect(files.keys.toSet(), {'Keep Figure.yaml', figureTranscriptName});
    expect(
      files['Keep Figure.yaml'],
      (await export(transcript: false)).values.single,
    );
    final text = files[figureTranscriptName]!;
    expect(
      text.substring(text.indexOf('You:')),
      'You:\nWhere is the brass key?\n\n'
      'Nell:\nIn the left drawer.\n\n'
      '[An exchange left out of future replies is not included.]\n\n'
      'You:\nOpen it.\n\n'
      'Nell:\n*She opens it.*\nDone.\n\n'
      'Director:\nThe lamp gutters.\n\n'
      'Nell:\nDark now.\n\n'
      'Nell:\nFine.\n',
    );
    expect(text, startsWith('Conversation with Nell\nWritten by Keep on '));
    expect(text, contains(': 7 messages. '));
    for (final absent in ['HIDDEN', 'OMITTED', 'ASIDE', 'DRAFT', 'OTHERROOM']) {
      expect(text, isNot(contains(absent)));
    }
    // An attachment is mentioned, not named.
    expect(
      writeTranscript(
        await vault.figure('f1'),
        const [
          Message('m', null, 'user', '', ['SECRETNAME.png']),
        ],
        const {},
        DateTime(2026, 12, 9),
      ),
      allOf(
        contains('Written by Keep on 2026-12-09.'),
        endsWith('You:\n[Attached file not included.]\n'),
        isNot(contains('SECRETNAME')),
      ),
    );

    // Import accepts the file and takes nothing from it.
    final zip = File('${root.path}/nell.zip');
    await zip.writeAsBytes(
      await encodeFigure(vault, await vault.figure('f1'), transcript: true),
    );
    final card = await EditableFigure.read(zip.path);
    expect(card.assets, isEmpty);
    final id = await vault.db.writeTransaction(
      (tx) => card.insert(tx, 'Nell 2'),
    );
    expect((await vault.figure(id)).head, isNull);
    expect(
      await vault.db.getAll('SELECT 1 FROM messages WHERE figure=?', [id]),
      isEmpty,
    );
    expect(
      await vault.db.getAll('SELECT 1 FROM assets WHERE figure=?', [id]),
      isEmpty,
    );

    // A card that lists the transcript as an album file is refused, so the
    // text cannot come in as a source document.
    final listed = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'Keep Figure.yaml',
          utf8.encode(
            writeFigureCard(
              const FigureCard(
                {'name': 'Nell', 'soul': 'You are Nell.'},
                [
                  (
                    file: figureTranscriptName,
                    kind: 'Figure source',
                    name: 'chat',
                    portrait: false,
                  ),
                ],
                {},
              ),
            ),
          ),
        ),
      )
      ..addFile(ArchiveFile.bytes(figureTranscriptName, utf8.encode(text)));
    await zip.writeAsBytes(ZipEncoder().encodeBytes(listed));
    await expectLater(EditableFigure.read(zip.path), throwsFormatException);
    // Any other unlisted file is still refused.
    final stray = ZipDecoder().decodeBytes(
      await encodeFigure(vault, await vault.figure('f1'), transcript: true),
    )..addFile(ArchiveFile.bytes('notes.txt', utf8.encode('x')));
    await zip.writeAsBytes(ZipEncoder().encodeBytes(stray));
    await expectLater(EditableFigure.read(zip.path), throwsFormatException);
  });

  test('history keeps parent order across a long imported branch', () async {
    final vault = await studio();
    await insertFigure(vault, 'room', 'Nell');
    // Archive row order and message timestamps need not reflect ancestry.
    await vault.db.execute('''
      WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<4000)
      INSERT INTO messages(id,figure,parent,role,body,created)
      SELECT cast(i AS TEXT),'room',nullif(i-1,0),'user',printf('%0512d',i),4001-i FROM n ORDER BY i DESC
    ''');
    final samples = <int>[];
    for (var i = 0; i < 6; i++) {
      final timer = Stopwatch()..start();
      final branch = await vault.history('room', '4000');
      samples.add(timer.elapsedMicroseconds);
      expect(branch.map((m) => m.id), [for (var i = 1; i <= 4000; i++) '$i']);
    }
    // ignore: avoid_print
    print('4000-message history (microseconds, first pass cold): $samples');
  });

  test('oversized album is rejected with the source entry name', () async {
    final vault = await studio();
    await insertFigure(vault, 'room', 'Nell');
    await vault.db.execute(
      "INSERT INTO assets VALUES('photo','room','photo','large.png',zeroblob(?))",
      [figureEntryLimit + 1],
    );
    final figure = await vault.figure('room');
    final samples = <int>[];
    for (var i = 0; i < 5; i++) {
      final timer = Stopwatch()..start();
      await expectLater(
        encodeFigure(vault, figure),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'entry',
            contains('large.png'),
          ),
        ),
      );
      samples.add(timer.elapsedMicroseconds);
    }
    // ignore: avoid_print
    print(
      'oversized album rejection (microseconds, first pass cold): $samples',
    );
  });

  test('the last allowed ZIP entry survives an editable round trip', () async {
    final vault = await studio();
    await insertFigure(vault, 'room', 'Nell');
    final figure = await vault.figure('room');
    await vault.db.execute('''
      WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<4095)
      INSERT INTO assets SELECT cast(i AS TEXT),'room','Figure source','note '||i,X'61' FROM n
    ''');
    final zip = File('${root.path}/full.zip');
    await zip.writeAsBytes(await encodeFigure(vault, figure));
    final restored = await EditableFigure.read(zip.path);
    expect(restored.assets, hasLength(4095));
    expect(restored.assets.last.name, 'note 4095');
    await vault.db.execute(
      "INSERT INTO assets VALUES('extra','room','Figure source','extra',X'61')",
    );
    await expectLater(encodeFigure(vault, figure), throwsStateError);
  });

  test(
    'provider throughput counts all elapsed seconds, including a long stall',
    () async {
      final db = (await studio()).db;
      Future<Map<String, dynamic>> snapshot(String provider) async =>
          Map.of(await db.get(requestStatsQuery, [provider]));
      expect((await snapshot('a'))['lifetimeRate'], isNull);
      for (var i = 0; i < 29; i++) {
        await saveRequestStats(db, 'a', 'Completed', 10, 1000000, false, {});
      }
      await saveRequestStats(db, 'a', 'Completed', 10, 31000000, true, {});
      await saveRequestStats(db, 'a', 'Failed', null, 1000000, false, {});
      final full = await snapshot('a');
      expect(full['blockRate'], 300);
      expect(full['elapsed'], 60000000);
      expect(full['blockEstimates'], 1);
      final rates = jsonDecode(full['rates']) as List;
      expect(rates, hasLength(30));
      expect(rates.first, 600);
      expect(rates.last, closeTo(600 / 31, .0001));
      await saveRequestStats(db, 'a', 'Completed', 60, 1000000, false, {
        'n': 31,
      });
      await saveRequestStats(db, 'b', 'Completed', 800, 60000000, false, {});
      await saveRequestStats(db, 'b', 'Cancelled', null, 1000000, false, {
        'n': 2,
      });
      final next = await snapshot('a'), other = await snapshot('b');
      expect(next['blockRate'], 3600);
      expect(next['lifetimeRate'], closeTo(360 * 60 / 61, .0001));
      expect(next['blockEstimates'], 0);
      expect(next['failed'], 1);
      expect(other['lifetimeRate'], 800);
      expect(other['cancelled'], 1);
      expect(jsonDecode(next['detail']), {'n': 31});
      expect(jsonDecode(other['detail']), {'n': 2});
      expect(
        (await db.getAll(requestStatsProviders)).map((r) => r['provider']),
        ['a', 'b'],
      );
    },
  );

  test(
    'rate-only history resets once without changing the Figure or chat',
    () async {
      final vault = await studio();
      await insertFigure(vault, 'f1', 'Nell');
      final head = await vault.append(
        'f1',
        null,
        null,
        'assistant',
        'Still here.',
      );
      final db = vault.db;
      for (final withProvider in [false, true]) {
        await db.execute('DROP TABLE request_stats');
        await db.execute(
          'CREATE TABLE request_stats(id INTEGER PRIMARY KEY,rate REAL${withProvider ? ',provider TEXT' : ''})',
        );
        await db.execute('INSERT INTO request_stats(rate) VALUES(833.4)');
        await openRequestStats(db);
        expect(await db.getAll(requestStatsProviders), isEmpty);
      }
      await saveRequestStats(db, 'a', 'Completed', 6, 3000000, false, {});
      await openRequestStats(db);
      expect((await db.get(requestStatsQuery, ['a']))['lifetimeRate'], 120);
      expect((await vault.figure('f1')).head, head);
      expect((await vault.history('f1', head)).single.body, 'Still here.');
    },
  );

  test(
    'throughput excludes hidden output and labels ambiguous counts',
    () async {
      final vault = await studio();
      final record =
          Inference(
              'Conversation',
              'f',
              'a',
              'https://example.invalid',
              '',
              [],
              null,
            )
            ..turnUs = 60000000
            ..beforeWatchMs = 0;
      record.usage = {
        'completion_tokens': 900,
        'completion_tokens_details': {'reasoning_tokens': 840},
      };
      record.completeContent('The ferry is here.', 1000);
      await record.recordStats(vault, 'Completed');
      expect((await vault.db.get(requestStatsQuery, ['a']))['blockRate'], 60);
      record.completeContent('<think>hidden</think>The ferry is here.', 1000);
      await record.recordStats(vault, 'Completed');
      record.usage = {'output_tokens': 900};
      record.completeContent('The ferry is here.', 1000);
      await record.recordStats(vault, 'Completed');
      final stats = await vault.db.get(requestStatsQuery, ['a']);
      expect(jsonDecode(stats['rates']), [60, 6, 6]);
      expect(stats['blockEstimates'], 2);
    },
  );

  test('schema 20 keeps seen thought slots and saved interpretations', () async {
    final previous = await Vault.open();
    await insertFigure(previous, 'f1', 'Nell');
    final head = await previous.append('f1', null, null, 'assistant', 'Hello.');
    await previous.db.execute(
      "INSERT INTO memories(id,figure,kind,body,pinned,sources) VALUES('saved','f1','Figure interpretation','Remembered.',1,?)",
      [
        jsonEncode([head]),
      ],
    );
    await previous.db.writeTransaction(toSchema23);
    await previous.db.execute('ALTER TABLE wandering DROP COLUMN body');
    await previous.db.execute('ALTER TABLE messages DROP COLUMN directed');
    await previous.db.execute('ALTER TABLE figures DROP COLUMN realTime');
    await previous.db.execute('DROP TABLE room_state');
    await previous.db.execute('INSERT INTO wandering VALUES(?,?,?)', [
      'f1',
      head,
      3,
    ]);
    await previous.db.execute(
      "INSERT INTO preferences VALUES('room.option.wandering','on')",
    );
    await previous.db.execute('PRAGMA user_version=20');
    await previous.close();
    final upgraded = await studio();
    expect(await upgraded.db.get('SELECT head,slot,body FROM wandering'), {
      'head': head,
      'slot': 3,
      'body': null,
    });
    expect((await upgraded.memories('f1')).single.body, 'Remembered.');
    expect((await upgraded.history('f1', head)).single.directed, isFalse);
    expect(
      await upgraded.db.getOptional(
        "SELECT 1 FROM preferences WHERE key='room.option.prepareWandering'",
      ),
      isNull,
    );
  });

  test(
    'schema 22 gains the real time switch and still publishes its edits',
    () async {
      final previous = await Vault.open();
      await insertFigure(previous, 'f1', 'Nell');
      await previous.db.writeTransaction((tx) async {
        await tx.execute(
          'CREATE TABLE sync_rows(kind TEXT,id TEXT,figure TEXT NOT NULL,v INTEGER NOT NULL,writer TEXT NOT NULL,gone INTEGER NOT NULL,dirty INTEGER NOT NULL, PRIMARY KEY(kind,id))',
        );
        await VaultSync.trackContent(tx);
        // Return the paired vault to what schema 22 held.
        await toSchema23(tx);
        final current =
            (await tx.get(
                  "SELECT sql FROM sqlite_master WHERE name='sync_figures_UPDATE'",
                ))['sql']
                as String;
        expect(current, contains('shareBirthday,realTime,'));
        await tx.execute('DROP TRIGGER sync_figures_UPDATE');
        await tx.execute('ALTER TABLE figures DROP COLUMN realTime');
        await tx.execute(
          current.replaceFirst('shareBirthday,realTime,', 'shareBirthday,'),
        );
        await tx.execute('UPDATE sync_rows SET dirty=0');
        await tx.execute('PRAGMA user_version=22');
      });
      await previous.close();
      final upgraded = await studio();
      expect((await upgraded.figure('f1')).realTime, isFalse);
      expect(
        await upgraded.db.get(
          "SELECT v,dirty FROM sync_rows WHERE kind='figures' AND id='f1'",
        ),
        {'v': 1, 'dirty': 0},
      );
      await upgraded.db.execute(
        "UPDATE figures SET realTime='on' WHERE id='f1'",
      );
      expect((await upgraded.figure('f1')).realTime, isTrue);
      expect(
        await upgraded.db.get(
          "SELECT v,dirty FROM sync_rows WHERE kind='figures' AND id='f1'",
        ),
        {'v': 2, 'dirty': 1},
      );
      expect(await upgraded.db.getAll('PRAGMA foreign_key_check'), isEmpty);
      expect(
        (await upgraded.db.get('PRAGMA user_version')).values.first,
        vaultVersion,
      );
    },
  );

  test('schema 23 gains each Figure’s After Dark fields and the Soul model', () async {
    final previous = await Vault.open();
    await insertFigure(previous, 'f1', 'Nell');
    await previous.db.writeTransaction((tx) async {
      await tx.execute(
        'CREATE TABLE sync_rows(kind TEXT,id TEXT,figure TEXT NOT NULL,v INTEGER NOT NULL,writer TEXT NOT NULL,gone INTEGER NOT NULL,dirty INTEGER NOT NULL, PRIMARY KEY(kind,id))',
      );
      await VaultSync.trackContent(tx);
      await tx.execute(
        "INSERT INTO preferences VALUES('room.option.afterDarkPrompt','Earlier vault-wide direction.')",
      );
      await tx.execute("DELETE FROM sync_rows WHERE kind='souls'");
      await tx.execute('UPDATE sync_rows SET dirty=0');
      await toSchema23(tx);
    });
    await previous.close();
    final upgraded = await studio();
    expect((await upgraded.figure('f1')).darkBody, '');
    // An After Dark field publishes its edit from a paired vault.
    await upgraded.db.execute(
      "UPDATE figures SET darkBody='Long legs.' WHERE id='f1'",
    );
    expect(
      await upgraded.db.get(
        "SELECT v,dirty FROM sync_rows WHERE kind='figures' AND id='f1'",
      ),
      {'v': 2, 'dirty': 1},
    );
    // So does a Soul model selection, the same way a Director's does.
    const soul = ModelSettings(endpoint: 'provider:arliai', model: 'Soul');
    await upgraded.saveModel('f1', soul, role: ModelRole.soul);
    expect((await upgraded.modelFor(ModelRole.soul, 'f1')).model, 'Soul');
    expect((await upgraded.modelFor(ModelRole.soul, 'other')).model, '');
    expect(
      await upgraded.db.get(
        "SELECT figure,gone,dirty FROM sync_rows WHERE kind='souls' AND id='f1'",
      ),
      {'figure': 'f1', 'gone': 0, 'dirty': 1},
    );
    // The vault-wide After Dark prompt is gone with its setting.
    expect(
      await upgraded.db.getOptional(
        "SELECT 1 FROM preferences WHERE key='room.option.afterDarkPrompt'",
      ),
      isNull,
    );
    // A compiled Figure is kept per After Dark mode and leaves with the Figure.
    const compile = SoulCompile(
      mode: 'plain',
      text: 'You are Nell.',
      model: 'Soul',
      basis: 'b',
      size: 'standard',
      at: 1,
    );
    await upgraded.saveSoulCompile('f1', compile);
    await upgraded.saveSoulCompile('f1', compile);
    expect((await upgraded.figure('f1')).compiled?.text, 'You are Nell.');
    expect((await upgraded.figure('f1')).compiled?.edited, isNull);
    // The owner's own wording replaces the model's and keeps what it was
    // compiled from.
    await upgraded.saveSoulCompile('f1', compile.rewritten('You are Nell!', 7));
    final rewritten = (await upgraded.figure('f1')).compiled!;
    expect(
      [rewritten.text, rewritten.model, rewritten.basis, rewritten.edited],
      ['You are Nell!', 'Soul', 'b', 7],
    );
    await upgraded.saveSoulCompile('f1', compile);
    await upgraded.db.execute(
      "UPDATE figures SET afterDark='on' WHERE id='f1'",
    );
    expect((await upgraded.figure('f1')).compiled, isNull);
    await upgraded.db.execute("UPDATE figures SET afterDark='' WHERE id='f1'");
    expect(
      (await upgraded.db.get(
        "SELECT count(*) AS n FROM assets WHERE kind='Soul compile'",
      ))['n'],
      1,
    );
    await upgraded.removeSoulCompile('f1', 'plain');
    expect((await upgraded.figure('f1')).compiled, isNull);
    await upgraded.saveSoulCompile('f1', compile);
    await upgraded.db.execute("DELETE FROM figures WHERE id='f1'");
    expect(
      await upgraded.db.getAll(
        "SELECT 1 FROM assets UNION ALL SELECT 1 FROM souls",
      ),
      isEmpty,
    );
    expect(await upgraded.db.getAll('PRAGMA foreign_key_check'), isEmpty);
    expect(
      (await upgraded.db.get('PRAGMA user_version')).values.first,
      vaultVersion,
    );
  });

  test(
    'latest conversation supplies the first room until this device visits a chat',
    () async {
      final vault = await studio();
      await insertFigure(vault, 'ada', 'Ada');
      await insertFigure(vault, 'nell', 'Nell');
      expect(await vault.lastRoom(vault.db), isNull);
      await vault.append('nell', null, null, 'user', 'The lighthouse is lit.');
      expect(await vault.lastRoom(vault.db), 'nell');
      await vault.rememberRoom('ada');
      expect(await vault.lastRoom(vault.db), 'ada');
      await vault.rememberRoom('removed-room');
      expect(await vault.lastRoom(vault.db), 'ada');
    },
  );

  group('What If detachment', () {
    test(
      'last room and directing mode survive reopening and selection changes',
      () async {
        final v = await Vault.open();
        await insertFigure(v, 'first', 'Ada');
        final parent = await v.figure('first');
        final child = await v.createWhatIf(parent, 'Nell is alone.');
        await v.toggleDirecting(parent.id);
        expect((await v.figure(parent.id)).directing, isTrue);
        await v.toggleDirecting(parent.id);
        await v.rememberRoom(child);
        await v.toggleDirecting(child);
        await v.rememberRoom(parent.id);
        await v.rememberRoom(child);
        await v.close();
        final reopened = await studio();
        expect(await reopened.lastRoom(reopened.db), child);
        expect((await reopened.figure(child)).directing, isTrue);
        expect((await reopened.figure(parent.id)).directing, isFalse);
        await reopened.rememberRoom(parent.id);
        await reopened.toggleDirecting(parent.id);
        expect((await reopened.figure(parent.id)).directing, isTrue);
        await reopened.toggleDirecting(parent.id);
        expect((await reopened.figure(parent.id)).directing, isFalse);
        expect((await reopened.figure(child)).directing, isTrue);
        await reopened.db.execute('DELETE FROM figures WHERE id=?', [child]);
        expect(await reopened.lastRoom(reopened.db), parent.id);
      },
    );
    test('a bare parent row delete detaches the child room', () async {
      final vault = await studio();
      await insertFigure(vault, 'parent', 'Iris');
      final parent = await vault.figure('parent');
      final childId = await vault.createWhatIf(parent, 'The pane never broke.');
      // The sync boundary deletes the row without the UI's child sweep.
      await vault.db.execute('DELETE FROM figures WHERE id=?', ['parent']);
      final child = await vault.db.getOptional(
        'SELECT id,parentFigure,scenarioTitle FROM figures WHERE id=?',
        [childId],
      );
      expect(child, isNotNull, reason: 'the What If room must survive');
      expect(child!['parentFigure'], isNull);
      expect(child['scenarioTitle'], 'What if · Iris');
      expect(await vault.db.getAll('PRAGMA foreign_key_check'), isEmpty);
      expect(
        (await vault.db.get('PRAGMA user_version')).values.first,
        vaultVersion,
      );
    });
    test('child content survives the parent deletion', () async {
      final vault = await studio();
      await insertFigure(vault, 'parent', 'Iris');
      final parent = await vault.figure('parent');
      final childId = await vault.createWhatIf(parent, 'A different evening.');
      final head = await vault.append(childId, null, null, 'user', 'Hello?');
      await vault.db.execute('DELETE FROM figures WHERE id=?', ['parent']);
      final message = await vault.db.getOptional(
        'SELECT body FROM messages WHERE id=?',
        [head],
      );
      expect(message?['body'], 'Hello?');
    });
  });

  group('stale editor ownership', () {
    test('a second editor keeps a newer unrelated field', () async {
      final vault = await studio();
      await insertFigure(vault, 'f1', 'Iris');
      final opened = (await vault.figure('f1')).fields;
      // Another surface updates scene after this editor opened.
      await vault.db.execute(
        "UPDATE figures SET scene='A newer scene.' WHERE id='f1'",
      );
      // The stale editor saves its own style edit with the opening snapshot.
      await vault.saveFigure(
        'f1',
        {
          for (final e in opened.entries) e.key: e.value.toString(),
          'style': 'Dry humor.',
        },
        expected: opened['soul'] as String?,
        opened: {for (final e in opened.entries) e.key: e.value.toString()},
      );
      final row = await vault.db.get(
        "SELECT scene,style FROM figures WHERE id='f1'",
      );
      expect(row['scene'], 'A newer scene.');
      expect(row['style'], 'Dry humor.');
    });
    test('a changed soul still blocks the save', () async {
      final vault = await studio();
      await insertFigure(vault, 'f1', 'Iris');
      final opened = (await vault.figure('f1')).fields;
      await vault.db.execute(
        "UPDATE figures SET soul='Changed identity.' WHERE id='f1'",
      );
      final fields = {
        for (final e in opened.entries) e.key: e.value.toString(),
      };
      // A stale editor that rewrites the identity is blocked.
      expect(
        () => vault.saveFigure(
          'f1',
          {...fields, 'soul': 'My edit.'},
          expected: opened['soul'] as String?,
          opened: fields,
        ),
        throwsStateError,
      );
      // One that leaves the identity alone saves and keeps the newer text.
      await vault.saveFigure(
        'f1',
        {...fields, 'style': 'Dry humor.'},
        expected: opened['soul'] as String?,
        opened: fields,
      );
      final row = await vault.db.get('SELECT soul,style FROM figures');
      expect(row['soul'], 'Changed identity.');
      expect(row['style'], 'Dry humor.');
    });
  });

  group('backup round trips', () {
    test('new export enforces the password standard at the boundary', () async {
      final vault = await studio();
      await insertFigure(vault, 'f1', 'Iris');
      final file = File('${root.path}/temp/weak.keepvault');
      expect(
        () => exportVault(vault, file, 'password', 'password'),
        throwsFormatException,
      );
      expect(await file.exists(), isFalse);
    });
    test(
      'editable cards and encrypted backups agree on portable providers',
      () async {
        final source = await studio();
        const portable = ModelSettings(
          endpoint: 'provider:reviewed-3',
          model: 'Public model',
        );
        final restored = await Vault.open(profile: 'restore-123456789abc');
        addTearDown(restored.close);
        for (final entry in [
          ('local', 'https://example.invalid/private'),
          ('prefix', 'provider:reviewed/secret'),
          ('case', 'PROVIDER:reviewed-3'),
          ('empty', ''),
        ]) {
          final (id, endpoint) = entry;
          await insertFigure(source, id, 'Archive $id');
          final custom = ModelSettings(
            endpoint: endpoint,
            pin: 'device-only',
            model: 'Private model',
          );
          await source.saveModel(id, custom);
          await source.saveModel(id, portable);
          await source.saveModel(id, custom);
          await source.saveModel(id, portable, role: ModelRole.director);
          // The real writer produces the bytes the Figure importer will review.
          final cardFile = File('${root.path}/$id.zip');
          await cardFile.writeAsBytes(
            await encodeFigure(source, await source.figure(id)),
          );
          final card = await EditableFigure.read(cardFile.path);
          expect(card.models['director']?.endpoint, portable.endpoint);
          expect(card.models.containsKey('route'), isFalse);
          final selection = card.assets.singleWhere(
            (a) => a.name == 'Imported model selection',
          );
          final model = jsonDecode(utf8.decode(selection.bytes));
          expect(
            [model['model'], model['endpoint'], model['pin']],
            ['Private model', '', ''],
          );
          // Leave one dormant local setting alongside the portable one.
          await source.saveModel(id, portable);
          await source.saveModel(id, custom, role: ModelRole.director);
        }
        final file = File('${root.path}/routes.keepvault');
        const pass = 'silver clocks at noon';
        await exportVault(source, file, pass, pass);
        final archive = sqlite.sqlite3.open(
          file.path,
          mode: sqlite.OpenMode.readOnly,
        );
        try {
          archive.execute("PRAGMA key='$pass'");
          final exported = archive.select(
            'SELECT model,endpoint,pin FROM directors',
          );
          expect(exported, hasLength(4));
          expect(exported, everyElement(privateModel));
          final cached = archive.select(
            "SELECT value FROM preferences WHERE key LIKE 'model.%'",
          );
          expect(cached, hasLength(4));
          expect(
            cached.every(
              (r) => jsonDecode(r['value'])['endpoint'] == portable.endpoint,
            ),
            isTrue,
          );
        } finally {
          archive.close();
        }
        await importVault(restored, file, pass);
        for (final row in await restored.db.getAll(
          'SELECT model,endpoint,pin FROM directors',
        )) {
          expect(row, privateModel);
        }
        final actors = await restored.db.getAll('SELECT endpoint FROM routes');
        expect(actors.map((r) => r['endpoint']), hasLength(4));
        expect(actors.every((r) => r['endpoint'] == portable.endpoint), isTrue);
        final cached = await restored.db.getAll(
          "SELECT key,value FROM preferences WHERE key LIKE 'model.%'",
        );
        expect(cached, hasLength(4));
        expect(
          cached.every(
            (r) => jsonDecode(r['value'])['endpoint'] == portable.endpoint,
          ),
          isTrue,
        );
      },
    );

    test('editable export writes a YAML card and named album files', () async {
      final source = await studio();
      await insertFigure(source, 'f1', 'Iris');
      final columns = Figure(id: '', name: '', soul: '').fields.keys.where(
        (k) => !const {'id', 'name', 'sex', 'replyRules'}.contains(k),
      );
      for (final c in columns) {
        await source.db.execute('UPDATE figures SET $c=? WHERE id=?', [
          '$c first.\n\n  $c "second".\n',
          'f1',
        ]);
      }
      await source.db.execute(
        'UPDATE figures SET replyRules=?, sex=? WHERE id=?',
        ['Breasts\ntits\njugs', 'female', 'f1'],
      );
      final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
      await source.db.execute(
        "INSERT INTO assets VALUES('p1','f1','photo','stek-imagine-1.png',?)",
        [png],
      );
      await source.db.execute(
        "INSERT INTO assets VALUES('s1','f1','Figure source','notes',?)",
        [utf8.encode('A note.')],
      );
      await source.db.execute("UPDATE figures SET portrait='p1' WHERE id='f1'");
      final zip = File('${root.path}/iris.zip');
      await zip.writeAsBytes(
        await encodeFigure(source, await source.figure('f1')),
      );
      final names = ZipDecoder()
          .decodeBytes(await zip.readAsBytes())
          .files
          .map((f) => f.name)
          .toSet();
      expect(names, {'Keep Figure.yaml', 'photos/0.png', 'photos/1.txt'});

      final card = await EditableFigure.read(zip.path);
      final restored = await Vault.open(profile: 'restore-123456789abc');
      addTearDown(restored.close);
      final id = await restored.db.writeTransaction(
        (tx) => card.insert(tx, 'Iris'),
      );
      final before = (await source.figure('f1')).fields..remove('id');
      final after = (await restored.figure(id)).fields..remove('id');
      expect(after, before);
      final assets = await restored.db.getAll(
        'SELECT kind,name,body FROM assets WHERE figure=? ORDER BY name',
        [id],
      );
      expect(assets.map((a) => [a['kind'], a['name'], a['body']]), [
        ['Figure source', 'notes', utf8.encode('A note.')],
        ['photo', 'stek-imagine-1.png', png],
      ]);
      final portrait = await restored.db.get(
        'SELECT a.name FROM figures f JOIN assets a ON a.id=f.portrait WHERE f.id=?',
        [id],
      );
      expect(portrait['name'], 'stek-imagine-1.png');
    });

    test('an export from the JSON card writer still imports', () async {
      // The pre-YAML writer's layout: a Tavern-style card and numbered files.
      final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 9]);
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('photos/0', png))
        ..addFile(
          ArchiveFile.bytes(
            'Keep Figure.json',
            utf8.encode(
              const JsonEncoder.withIndent('  ').convert({
                'spec': 'chara_card_v2',
                'spec_version': '2.0',
                'data': {
                  'name': 'Kasia',
                  'description': 'You are Kasia.\n\nYou paint.',
                  'extensions': {
                    'keep': {
                      'sex': 'female',
                      'knowledge': '- Kasia knows.',
                      'replyRules': 'Seed\nhot load',
                      'partner': 'Sam',
                      'photos': [
                        {
                          'path': 'photos/0',
                          'kind': 'photo',
                          'name': 'kasia.png',
                          'portrait': true,
                        },
                      ],
                      'route': {
                        'model': 'Gemma',
                        'endpoint': 'provider:arliai',
                        'pin': 'vision',
                        'effort': 'default',
                        'budget': 4200,
                        'capacity': 262144,
                        'temperature': 1.1,
                      },
                    },
                  },
                },
              }),
            ),
          ),
        );
      final zip = File('${root.path}/kasia.zip');
      await zip.writeAsBytes(ZipEncoder().encodeBytes(archive));
      final card = await EditableFigure.read(zip.path);
      expect(card.name, 'Kasia');
      expect(card.soul, 'You are Kasia.\n\nYou paint.');
      expect(card.fields['knowledge'], '- Kasia knows.');
      expect(card.fields['replyRules'], 'Seed\nhot load');
      expect(card.fields['partner'], 'Sam');
      expect(card.models['route']?.temperature, 1.1);
      expect(card.assets.single.bytes, png);
      expect(card.assets.single.portrait, isTrue);
    });

    test('export and restore round trip with a strong passphrase', () async {
      final vault = await studio();
      await insertFigure(vault, 'f1', 'Iris');
      final head = await vault.append(
        'f1',
        null,
        null,
        'user',
        'Round trip message.',
        directed: true,
      );
      await vault.db.execute(
        "INSERT INTO drafts VALUES('f1','Unsent wording')",
      );
      await vault.db.execute(
        "INSERT INTO preferences VALUES('room.option.prepareWandering','on')",
      );
      await vault.db.execute(
        "INSERT INTO preferences VALUES('room.option.checkUpdates','on')",
      );
      await vault.db.execute('INSERT INTO wandering VALUES(?,?,?,?)', [
        'f1',
        head,
        1,
        'Only on this device.',
      ]);
      await vault.db.execute("UPDATE figures SET realTime='on' WHERE id='f1'");
      final file = File('${root.path}/temp/strong.keepvault');
      await exportVault(
        vault,
        file,
        'greenhouse glass pane',
        'greenhouse glass pane',
      );
      expect(await file.exists(), isTrue);
      final destination = await Vault.open(profile: 'restore-123456789abc');
      await importVault(destination, file, 'greenhouse glass pane');
      await destination.markRestored();
      await secure.write(
        key: Vault.activeProfileKey,
        value: destination.profile,
      );
      await destination.close();
      final reopened = await Vault.active();
      addTearDown(reopened.close);
      expect((await reopened.figure('f1')).head, head);
      expect((await reopened.figure('f1')).realTime, isTrue);
      expect((await reopened.history('f1', head)).single.directed, isTrue);
      expect((await reopened.db.get('SELECT slot,body FROM wandering')), {
        'slot': 1,
        'body': null,
      });
      expect(
        await reopened.db.getOptional(
          "SELECT 1 FROM preferences WHERE key IN ('room.option.prepareWandering','room.option.checkUpdates')",
        ),
        isNull,
      );
      expect(
        (await reopened.history('f1', head)).single.body,
        'Round trip message.',
      );
      expect(
        (await reopened.db.get('SELECT body FROM drafts'))['body'],
        'Unsent wording',
      );
      expect(
        (await reopened.db.get('PRAGMA user_version')).values.first,
        vaultVersion,
      );
      // An archive 21 has no real time column. Its Figures restore with the
      // switch off.
      final archive = sqlite.sqlite3.open(file.path);
      try {
        archive.execute("PRAGMA key='greenhouse glass pane'");
        archive.execute('ALTER TABLE figures DROP COLUMN realTime');
        archive.execute('PRAGMA user_version=21');
      } finally {
        archive.close();
      }
      final older = await Vault.open(profile: 'restore-223456789abc');
      addTearDown(older.close);
      await importVault(older, file, 'greenhouse glass pane');
      expect((await older.figure('f1')).name, 'Iris');
      expect((await older.figure('f1')).realTime, isFalse);
    });
  });

  group('providers sent from another device', () {
    Map<String, dynamic> row(String id, String key, {Object? endpoint}) => {
      'config': {
        'version': 1,
        'id': id,
        'name': 'Provider $id',
        'endpoint': endpoint ?? 'https://api.example.com/v1/chat/completions',
        'researched': '2026-12-09',
        'sources': ['https://example.com/docs'],
        'protocol': 'chat-completions',
        'auth': 'bearer',
        'stream': 'sse',
        'parameters': ['max_tokens'],
      },
      'key': key,
      'context': 32000,
      'parallel': null,
      'permissive': true,
    };

    test('this device adds the ones it lacks and keeps its own', () async {
      final own = ProviderAccount.sent({'north': row('north', 'own-key')});
      await ProviderAccount.adopt(own);
      // What the sending device seals is exactly what it has saved.
      final carried = await ProviderAccount.transferable();
      expect(carried['north']['key'], 'own-key');
      expect(carried['north']['permissive'], isTrue);

      final result = await ProviderAccount.adopt(
        ProviderAccount.sent(
          jsonDecode(
                jsonEncode({
                  'north': row('north', 'sent-key'),
                  'south': row('south', 'south-key'),
                }),
              )
              as Map<String, dynamic>,
        ),
      );
      expect(result.added, ['Provider south']);
      expect(result.kept, ['Provider north']);
      final saved = {
        for (final a in await ProviderAccount.all()) a.config.id: a,
      };
      expect(saved['north']!.key, 'own-key');
      expect(saved['south']!.key, 'south-key');
      expect(saved['south']!.context, 32000);
      expect(saved['south']!.permissive, isTrue);
    });

    test('a row that is not a provider connection is refused whole', () {
      for (final bad in <Map<String, dynamic>>[
        {'south': row('north', 'k')},
        {'south': row('south', 'k', endpoint: 'http://example.com/v1')},
        {'south': row('south', 'k\nInjected: header')},
        {
          'south': {...row('south', 'k'), 'context': 'many'},
        },
        {
          'south': {...row('south', 'k'), 'key': 7},
        },
        {'south': 'provider'},
        {
          'south': {
            ...row('south', 'k'),
            'config': {...row('south', 'k')['config'] as Map, 'headers': {}},
          },
        },
      ]) {
        expect(
          () => ProviderAccount.sent(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });
  });

  group('voice sample replacement', () {
    test(
      'two saves leave exactly one sample and clear the shadowing pref',
      () async {
        final vault = await studio();
        await insertFigure(vault, 'f1', 'Iris');
        await vault.db.execute(
          "INSERT INTO preferences VALUES('voice.f1','@system')",
        );
        final pcm = VoiceSample(16000, Uint8List(64000));
        await pcm.save(vault, 'f1');
        await VoiceSample(24000, Uint8List(96000)).save(vault, 'f1');
        final rows = await vault.db.getAll(
          "SELECT id,name FROM assets WHERE figure='f1' AND kind='voice sample'",
        );
        expect(rows.length, 1);
        expect(rows.single['id'], 'voice-f1');
        expect(rows.single['name'], '24000 Hz PCM');
        expect(
          await vault.db.getOptional(
            "SELECT value FROM preferences WHERE key='voice.f1'",
          ),
          isNull,
        );
        final saved = await VoiceSample.saved(vault, 'f1');
        expect(saved!.rate, 24000);
        expect(saved.pcm.length, 96000);
      },
    );
  });

  group('unsay', () {
    test('returns text and files and moves the head to the parent', () async {
      final vault = await studio();
      await insertFigure(vault, 'f1', 'Iris');
      final first = await vault.append('f1', null, null, 'user', 'First.');
      final second = await vault.append(
        'f1',
        first,
        first,
        'user',
        'Withdraw me.',
      );
      final withdrawn = await vault.unsay('f1', second);
      expect(withdrawn!.text, 'Withdraw me.');
      expect(
        (await vault.db.get("SELECT head FROM figures WHERE id='f1'"))['head'],
        first,
      );
      expect(
        await vault.db.getOptional('SELECT id FROM messages WHERE id=?', [
          second,
        ]),
        isNull,
      );
    });

    testWidgets('a failed withdrawal preserves a pending draft on reopen', (
      tester,
    ) async {
      // Let SQLite's worker answer and deliver its callbacks to the widget
      // without advancing the fake clock past the composer's draft debounce.
      Future<void> pumpUntil(bool Function() ready, String description) async {
        final elapsed = Stopwatch()..start();
        while (!ready()) {
          if (elapsed.elapsed > const Duration(seconds: 5)) {
            fail('Timed out waiting for $description');
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
      }

      Future<T> drain<T>(Future<T> operation, String description) async {
        var done = false;
        final result = operation.whenComplete(() => done = true);
        await pumpUntil(() => done, description);
        return result;
      }

      final vault = (await tester.runAsync(Vault.open))!;
      const message = 'Withdraw me.';
      const edit = 'Fresh wording for the next turn.';
      const selectDraft = "SELECT body FROM drafts WHERE figure='f1'";
      final unsay = find.byTooltip('Unsay');
      final composer = find.byType(TextField);
      Widget room() => MaterialApp(
        theme: keepTheme(KeepPalette.keep),
        home: KeepStudio(vault, (_, _) async {}, (_) {}),
      );

      try {
        await tester.runAsync(() async {
          await insertFigure(vault, 'f1', 'Nell');
          await vault.append('f1', null, null, 'user', message);
          await vault.db.execute(
            'CREATE TRIGGER refuse_unsay BEFORE DELETE ON messages '
            "BEGIN SELECT RAISE(ABORT, 'injected withdrawal failure'); END",
          );
        });
        await tester.pumpWidget(room());
        await pumpUntil(() => unsay.evaluate().isNotEmpty, 'the initial room');
        await tester.enterText(composer, edit);
        expect(
          await tester.runAsync(() => vault.db.getOptional(selectDraft)),
          isNull,
          reason: 'The draft must still be pending when Unsay is pressed.',
        );
        await tester.tap(unsay);
        await pumpUntil(
          () => find
              .textContaining('injected withdrawal failure')
              .evaluate()
              .isNotEmpty,
          'the withdrawal error',
        );
        expect(tester.widget<TextField>(composer).controller!.text, edit);

        await tester.pumpWidget(const SizedBox());
        // Read through the writer so this check follows the outgoing room's
        // queued save, even when a concurrent reader could still see old data.
        final stored = await drain(
          vault.db.writeTransaction((tx) => tx.getOptional(selectDraft)),
          'the outgoing draft write',
        );
        expect(stored?['body'], edit);
        await tester.pumpWidget(room());
        await pumpUntil(() => unsay.evaluate().isNotEmpty, 'the reopened room');
        expect(find.textContaining(message), findsWidgets);
        expect(tester.widget<TextField>(composer).controller!.text, edit);
      } finally {
        await tester.pumpWidget(const SizedBox());
        // Closing the database drains the room's query subscriptions. Keep
        // pumping until they finish, before the widget test's clock stops.
        await drain(vault.close(), 'the vault to close');
      }
    });
  });
}

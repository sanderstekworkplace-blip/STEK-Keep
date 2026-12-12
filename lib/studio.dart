import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kDebugMode, mapEquals;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'conversation.dart';
import 'editors.dart';
import 'appearance.dart';
import 'room_tools.dart';
import 'composer_menu.dart';
import 'navigation.dart';
import 'lab.dart';
import 'recollection.dart' show savedReplyLanguage;
import 'soul_engine.dart';
import 'preferences.dart';
import 'enthusiast_stats.dart';
import 'wandering.dart';
import 'figure_reply.dart';
import 'vault.dart';
import 'backup.dart';
import 'figure_file.dart';
import 'figure_import.dart';
import 'diary.dart';
import 'help.dart';
import 'keyboard_shortcuts.dart';
import 'media.dart';
import 'dictation.dart';
import 'dart:io';
import 'attachments.dart';
import 'voice.dart';
import 'weather.dart';
import 'voice_page.dart';
import 'dart:async';
import 'sync.dart';
import 'android_sync.dart';
import 'sync_page.dart';
import 'updates.dart';

class KeepStudio extends StatefulWidget {
  final Vault vault;
  final Future<void> Function(Vault, Future<void>) switchVault;
  final ValueChanged<KeepPalette> onPalette;
  const KeepStudio(this.vault, this.switchVault, this.onPalette, {super.key});
  @override
  State<KeepStudio> createState() => _KeepStudioState();
}

// The room is a projection of committed SQLite state plus transient UI state.
// Keep one Conversation, sync coordinator and Voice for this vault's lifetime.
// current/head can change while a request, reader or speech action is in flight;
// they are not a reliable handle to the Figure that originally began that work.
// A vault switch must stop scheduling and drain these owners before closing DB.
class _KeepStudioState extends State<KeepStudio> with WidgetsBindingObserver {
  late final deviceSync = VaultSync(widget.vault);
  Timer? writingTimer;
  bool _departing = false;
  bool get _visible => const {
    AppLifecycleState.resumed,
    AppLifecycleState.inactive,
  }.contains(WidgetsBinding.instance.lifecycleState);
  // Windows reports a minimized window as hidden, and no scheduler reconciles
  // for a desktop process. It exchanges changes for as long as it runs. A
  // hidden Android app leaves that to KeepSyncJob.
  bool get _exchanging => !Platform.isAndroid || _visible;
  // Foreground replication is independent of paid Director work. A long
  // reflection must not delay incoming edits or delay publishing local turns.
  Future<void> awayWriting() async {
    if (_departing || !mounted || !_visible) return;
    try {
      await deviceSync.sync();
      if (!_departing && mounted && _visible) {
        await session.runAwayWriting(deviceSync);
      }
    } on SyncFailure {
      // Device sync owns the status and diagnostic.
    } catch (e) {
      if (mounted && !_departing) setState(() => error = e.toString());
    }
  }

  void _remoteChanged() {
    if (mounted && !_departing) unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_departing) return;
    deviceSync.automatic.foreground(_exchanging);
    if (_visible) {
      writingTimer ??= Timer.periodic(
        const Duration(seconds: 45),
        (_) => awayWriting(),
      );
    } else {
      writingTimer?.cancel();
      writingTimer = null;
      flushDraft();
    }
    if (state == AppLifecycleState.resumed) unawaited(awayWriting());
  }

  late final session = Conversation(widget.vault)
    ..structural.addListener(redraw);
  void redraw() {
    if (mounted) setState(() {});
  }

  late final Future<void> _settled = Future.wait([
    session.finish(),
    voice.dispose(),
    deviceSync.settled,
    ?_transcriptRead,
    ?_writingDraft,
    ?_modeChange,
  ]).whenComplete(deviceSync.close).then((_) {});
  final attached = <String, List<TurnFile>>{};
  Future<void> attach(Figure f, {bool documents = true, bool images = true}) =>
      guarded(() async {
        final picked = await chooseTurnFile(
          documents: documents,
          images: images && f.route.acceptsImages,
        );
        if (picked == null) return;
        final file = await TurnFile.read(picked);
        if (!mounted) return;
        if (file.image ? !images || !f.route.acceptsImages : !documents) {
          throw const FormatException('Choose a file of the offered type.');
        }
        final files = attached[f.id] ??= [];
        checkTurnFiles([...files, file]);
        setState(() => files.add(file));
      });

  // Room actions report a failure on the room's error line.
  Future<void> guarded(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  final draft = TextEditingController();
  final draftFocus = FocusNode(debugLabel: 'Room composer');
  Future<void>? _modeChange;
  final scrollback = _ReplyScrollController();
  String? _openingReply;
  Timer? draftTimer;
  Future<void>? _writingDraft;
  static const _saveDraft =
      'INSERT INTO drafts SELECT id,? FROM figures WHERE id=? ON CONFLICT(figure) DO UPDATE SET body=excluded.body';
  void writeDraft(String id, String text) {
    draftTimer?.cancel();
    _writingDraft = text.isEmpty
        ? widget.vault.db.execute('DELETE FROM drafts WHERE figure=?', [id])
        : widget.vault.db.execute(_saveDraft, [text, id]);
  }

  void addToDraft(String id, String text) {
    draft.text = [draft.text, text].where((s) => s.trim().isNotEmpty).join(' ');
    writeDraft(id, draft.text);
  }

  // Flush under the outgoing Figure ID before switching the composer or
  // disposing the room. A pending debounce would otherwise save the new
  // Figure’s text under the previous owner.
  void flushDraft() {
    final f = current;
    if (f != null && draftTimer?.isActive == true) writeDraft(f.id, draft.text);
  }

  final voice = Voice();
  // The gallery sits on its own route. Share the room's committed snapshot
  // with that route so peer edits appear while the gallery is open.
  final _galleryFigures = ValueNotifier(<Figure>[]);
  List<Figure> get figures => _galleryFigures.value;
  Figure? current;
  List<Message> messages = [];
  String? error;
  bool loaded = false;
  bool _readAgain = false;
  String? _requestedFigure;
  Future<void>? _transcriptRead;
  static const _optionPrefix = 'room.option.';
  static bool _askedForUpdate = false;
  final roomPreferences = ValueNotifier<Map<String, String>>(const {});
  Map<String, String> get roomOptions => roomPreferences.value;
  late final StreamSubscription<List<Map<String, Object?>>> _preferencesWatch;

  @override
  void initState() {
    super.initState();
    keepNavigation.destinations = destinations;
    if (kDebugMode) labRoom = _labState;
    // Route widgets and the room observe the same committed preferences. A
    // pull can update Settings while that route is already on screen.
    _preferencesWatch = widget.vault.db
        .watch(
          "SELECT key,value FROM preferences WHERE key GLOB '$_optionPrefix*' OR key=?",
          parameters: [portraitKey],
        )
        .listen(
          (rows) {
            if (!mounted) return;
            if (!portraitInitialized) {
              final stored = rows
                  .where((r) => r['key'] == portraitKey)
                  .firstOrNull?['value'];
              portraitShare.value =
                  (double.tryParse(stored?.toString() ?? '') ??
                          balancedPortrait)
                      .clamp(0, .55);
              portraitInitialized = true;
            }
            final values = {
              for (final row in rows)
                if (row['key'] != portraitKey)
                  (row['key'] as String).substring(_optionPrefix.length):
                      row['value'] as String,
            };
            if (!mapEquals(roomOptions, values)) {
              setState(() => roomPreferences.value = values);
            }
            applyPalette();
            // Once per run, and only for an owner who turned it on.
            if (!_askedForUpdate && values['checkUpdates'] == 'on') {
              _askedForUpdate = true;
              unawaited(
                newerAtOpening().then((release) {
                  if (release != null && mounted) {
                    notify(
                      context,
                      '${releaseName(release)} is available. Open Settings → Updates.',
                    );
                  }
                }),
              );
            }
          },
          onError: (Object e) {
            if (mounted) setState(() => error = e.toString());
          },
        );
    refresh();
    WidgetsBinding.instance.addObserver(this);
    deviceSync.changes.addListener(_remoteChanged);
    deviceSync.automatic.start((paired) {
      if (Platform.isAndroid) unawaited(scheduleAndroidSync(paired));
    });
    deviceSync.automatic.foreground(_exchanging);
    if (_visible) {
      writingTimer = Timer.periodic(
        const Duration(seconds: 45),
        (_) => awayWriting(),
      );
      unawaited(awayWriting());
    }
    if (Platform.isAndroid) bindAndroidSync(deviceSync);
  }

  @override
  void dispose() {
    if (kDebugMode && labRoom == _labState) labRoom = null;
    if (keepNavigation.destinations == destinations) {
      keepNavigation.destinations = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _departing = true;
    writingTimer?.cancel();
    deviceSync.automatic.close();
    if (Platform.isAndroid) unbindAndroidSync(deviceSync);
    unawaited(_preferencesWatch.cancel());
    session.structural.removeListener(redraw);
    deviceSync.changes.removeListener(_remoteChanged);
    flushDraft();
    unawaited(_settled);
    portraitShare.dispose();
    _galleryFigures.dispose();
    roomPreferences.dispose();
    draft.dispose();
    draftFocus.dispose();
    scrollback.dispose();
    super.dispose();
  }

  // Only opening a chat changes the visit order. Replies, edits and sync can
  // refresh the room while it is switching or after a peer deletes it.
  Future<void> refresh([String? selected]) async {
    if (!mounted || _departing) return;
    if (selected != null) {
      _requestedFigure = selected;
      if (loaded && current?.id != selected) setState(() => loaded = false);
    }
    _readAgain = true;
    return _transcriptRead ??= _loadRoom();
  }

  Future<void> _loadRoom() async {
    final vault = widget.vault;
    while (mounted && _readAgain) {
      _readAgain = false;
      try {
        final target = _requestedFigure;
        _requestedFigure = null;
        if (target != null) await vault.rememberRoom(target);
        if (!mounted || _readAgain) continue;
        final (
          list,
          next,
          history,
          draftText,
        ) = await vault.db.readTransaction((tx) async {
          final list = await vault.figures(snapshot: tx);
          final wanted = await vault.lastRoom(tx);
          final next =
              list.where((f) => f.id == wanted).firstOrNull ?? list.firstOrNull;
          final history = next == null
              ? <Message>[]
              : await vault.history(next.id, next.head, snapshot: tx);
          final saved = next != null && next.id != current?.id
              ? await tx.getOptional('SELECT body FROM drafts WHERE figure=?', [
                  next.id,
                ])
              : null;
          return (list, next, history, saved?['body'] as String?);
        });
        if (!mounted || _readAgain) continue;
        if (next != null && next.id != target && next.id != current?.id) {
          await vault.rememberRoom(next.id);
          // Remembering the room yields to other selections. Publish this
          // snapshot only if it still wins after the preference write, or a late
          // refresh can briefly put the owner back in the room they just left.
          if (!mounted || _readAgain) continue;
        }
        final removed = figures.map((f) => f.id).toSet()
          ..removeAll(list.map((f) => f.id));
        if (removed.isNotEmpty) {
          session.evidence.removeWhere((e) => removed.contains(e.figure));
          attached.removeWhere((id, _) => removed.contains(id));
        }
        if (next?.id != current?.id) {
          if (current != null) unawaited(voice.stop());
          flushDraft();
          draft.text = draftText ?? '';
          _openingReply = null;
          scrollback.following = false;
        }
        if (Platform.isWindows && (!loaded || current?.label != next?.label)) {
          final room = next?.label.replaceFirstMapped(
            RegExp(r'^What if · (.+)$'),
            (m) => '${m[1]} (What If)',
          );
          const BasicMessageChannel<String>(
            'keep/window-title',
            StringCodec(),
          ).send(room == null ? 'Keep' : 'Keep · $room');
        }
        setState(() {
          _galleryFigures.value = list;
          current = next;
          messages = history;
          loaded = true;
        });
      } catch (e) {
        if (mounted && !_readAgain) {
          _requestedFigure = null;
          setState(() {
            error = e.toString();
            loaded = true;
          });
        }
      }
    }
    _transcriptRead = null;
  }

  Future<T?> open<T>(Widget page, String name) =>
      openPage<T>(context, page, name: name);

  Future<String> _labState(String operation) async {
    if (operation == 'profile') return widget.vault.profile;
    if (operation == 'settle') {
      await _transcriptRead;
      flushDraft();
      await _writingDraft;
      return 'OK settled';
    }
    final sync = deviceSync.status.value;
    final syncState =
        sync?.state.name ??
        (await deviceSync.pairingCode() == null
            ? 'unpaired'
            : 'awaiting-status');
    final last = session.evidence.lastOrNull;
    return [
      'profile=${widget.vault.profile}',
      'roomError=${labLine(error ?? 'none')}',
      'sync=$syncState',
      if (sync?.lastFailure case final failure?)
        'syncError=${labLine(failure.detail)}',
      'pendingReplies=${session.pendingReplies.length}',
      'lastRequest=${last?.operation ?? 'none'}',
      if (last != null) ...[
        'started=${last.started.toUtc().toIso8601String()}',
        'status=${last.status ?? 'no-http-status'}',
        'elapsedMs=${last.elapsed ?? 'pending'}',
        if (last.visible != null)
          'visibleReply=${last.visible!.isEmpty ? 'empty' : 'present'}',
        if (last.saved != null) 'saveNote=${labLine(last.saved)}',
        if (last.model != null) 'model=${labLine(last.model)}',
        if (last.finish != null) 'finish=${labLine(last.finish)}',
        if (last.error != null) 'requestError=${labLine(last.error)}',
      ],
    ].join('\n');
  }

  KeepDestinations? destinations() => loaded ? screenActions(current) : null;

  // One dispatch map for room tools, Settings, navigation and the lab. Labels
  // are presentation; stable IDs distinguish actions with identical captions
  // (models.actor vs figure.actor). Add a destination here rather than creating
  // an agent-only path: all callers must exercise the same permission, loading,
  // editor and save behavior. Keep the IDs scoped to the current selection.
  KeepDestinations screenActions(Figure? f) {
    final v = widget.vault;
    final screens = <String, Future<void> Function()>{
      'tools': tools,
      'figures': gallery,
      'settings': preferences,
      'enthusiast-stats': () => open(EnthusiastStats(v), 'enthusiast-stats'),
      'figure.create': () => edit(null),
      'figure.import': importFigure,
      'providers': () => openProviders(context, v),
      'models.actor': () => editModel(),
      'models.director': () => editModel(null, ModelRole.director),
      'models.soul': () => editModel(null, ModelRole.soul),
      'profile': () async {
        if (await editUserProfile(context, v)) await refresh();
      },
      'vault': openVault,
      'sync': () => open(SyncPage(deviceSync, refresh), 'sync'),
      'help': () => open(const HelpPage(), 'help'),
      'keyboard-shortcuts': () =>
          open(const KeyboardShortcutsPage(), 'keyboard-shortcuts'),
      'portrait.size': portraitSize,
      'last-request': inspect,
      if (session.evidence.isNotEmpty)
        for (final tab in ['reply', 'trace'])
          'last-request.$tab': () =>
              open<void>(Inspector(session, initialTab: tab), 'last-request'),
      if (f != null) ...{
        for (final id in figureSections.keys)
          'figure.$id': () => edit(f, section: id),
        'figure.actor': () => editModel(f),
        'figure.director': () => editModel(f, ModelRole.director),
        'figure.soul': () => editModel(f, ModelRole.soul),
        if (f.roomLabel == null)
          'soul-engine': () async {
            await open(SoulEnginePage(session, f), 'soul-engine');
            await refresh();
          },
        'what-if.create': () async {
          final premise = await editText(
            'What If · scene premise',
            '',
            action: 'Create',
            nonEmpty: true,
          );
          if (premise != null) await refresh(await v.createWhatIf(f, premise));
        },
        'history': historical,
        'memory': () => open(MemoriesPage(v, f, session, deviceSync), 'memory'),
        'diary': () => open(DiaryPage(session, f, deviceSync), 'diary'),
        'album': () async {
          await open(AlbumPage(v, f), 'album');
          await refresh();
        },
        'voice': () => open(FigureVoicePage(v, f, voice), 'voice'),
        'weather': () => open(WeatherPage(v, f), 'weather'),
      },
    };
    return screens.map((id, open) => MapEntry(id, () => guarded(open)));
  }

  Widget button(IconData icon, String tooltip, VoidCallback? onPressed) =>
      actionIcon(tooltip, icon, onPressed);

  // A wide Windows rail expands in place. Other layouts open the drawer.
  Widget menu([VoidCallback? toggle]) => Builder(
    builder: (c) =>
        button(Icons.menu, 'Navigation', toggle ?? Scaffold.of(c).openDrawer),
  );

  Future<void> edit(Figure? existing, {String section = 'identity'}) async {
    final profile = existing == null
        ? await widget.vault.sharedProfile()
        : null;
    final figure =
        existing ??
        Figure(
          id: randomId(),
          name: '',
          soul: '',
          userName: profile?['name'] ?? '',
          pronouns: profile?['pronouns'] ?? '',
          about: profile?['about'] ?? '',
          route: await widget.vault.everyFigure(),
        );
    final birthday = await widget.vault.declaredBirthday();
    final replyLanguage = await savedReplyLanguage(widget.vault);
    if (!mounted) return;
    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      routeSettings: RouteSettings(
        name: existing == null ? 'figure.create' : 'figure.$section',
      ),
      builder: (_) => FigureEditor(
        widget.vault,
        figure,
        creating: existing == null,
        section: section,
        replyLanguage: replyLanguage,
        birthday: birthday,
      ),
    );
    if (id != null) await refresh(existing == null ? id : null);
  }

  Future<void> editModel([
    Figure? figure,
    ModelRole role = ModelRole.actor,
  ]) async {
    final id = figure?.id ?? everyFigureId;
    final choice = role == ModelRole.actor
        ? figure?.route ?? await widget.vault.everyFigure()
        : await widget.vault.modelFor(role, id);
    final follows = role == ModelRole.actor
        ? figure?.followsDefault ?? false
        : await widget.vault.followsDefault(role, id);
    if (!mounted) return;
    final saved = await dialog<bool>(
      context,
      (_) => ModelEditor(
        widget.vault,
        id,
        '${figure?.name ?? 'Every Figure'} · ${role.label} model',
        choice,
        following: follows,
        role: role,
      ),
      name: "${figure == null ? 'models' : 'figure'}.${role.name}",
    );
    if (saved == true) await refresh();
  }

  Future<void> send({
    String? text,
    Message? revise,
    Message? regenerate,
    String? direction,
  }) async {
    final f = current;
    if (f == null) return;
    try {
      await _modeChange;
      if (!mounted || _departing || current?.id != f.id) return;
      if (!await declareBirthday(context, widget.vault) ||
          !mounted ||
          current?.id != f.id ||
          session.pendingReplies.containsKey(f.id)) {
        return;
      }
      if (error != null) setState(() => error = null);
      if (regenerate != null && !messages.any((m) => m.id == regenerate.id)) {
        throw StateError('This reply is no longer on the selected branch.');
      }
      final files = revise == null && text != null
          ? List.of(attached[f.id] ?? <TurnFile>[])
          : <TurnFile>[];
      await session.send(
        current!,
        text: text,
        revise: revise,
        regenerate: regenerate,
        direction: direction,
        files: files,
        // An accepted user turn is durable even if inference fails. Release
        // only the attachments this send consumed; a revision or retake
        // replays its parent's committed files, and a file attached during
        // the save stays for the next turn. Preserve anything typed too.
        onUserSaved: () {
          attached[f.id]?.removeWhere(files.contains);
          if (!mounted || current?.id != f.id) return;
          clearSent(f.id, text);
          refresh();
        },
        onSettled: () async {
          if (mounted && current?.id == f.id) await refresh();
        },
      );
      if (regenerate == null) clearSent(f.id, direction);
    } catch (e) {
      if (mounted && current?.id == f.id) setState(() => error = e.toString());
    }
  }

  // A successful outbound save only consumes the text actually submitted.
  // A long request can overlap a Figure switch or more typing. Clearing the
  // controller unconditionally in finally would erase the next draft even
  // though the request being settled belongs to the previous message.
  void clearSent(String id, String? sent) {
    if (sent == null || !mounted || current?.id != id) return;
    if (draft.text.trim() != sent.trim()) return;
    draft.clear();
    writeDraft(id, '');
  }

  // A pull can delete the room and select another while History is open.
  // Move only the cursor of the Figure that owns the chosen message.
  Future<void> branch(Figure f, Message m) async {
    await widget.vault.db.execute(
      'UPDATE figures SET head=? WHERE id=? AND EXISTS(SELECT 1 FROM messages WHERE id=? AND figure=?)',
      [m.id, f.id, m.id, f.id],
    );
    await refresh();
  }

  Future<void> historical() async {
    final f = current!;
    final rows = await widget.vault.db.getAll(
      '''SELECT m.*, (SELECT json_group_array(name) FROM attachments WHERE message=m.id) AS filenames
         FROM messages m WHERE figure=? ORDER BY created DESC''',
      [f.id],
    );
    if (!mounted) return;
    final all = [for (final r in rows) Message.fromRow(r)];
    // The list holds every branch in time order. Mark where each other
    // branch ends: that row is the one that brings its whole chat back.
    final ends = otherBranchEnds(all, f.head);
    final picked = await dialog<Message>(
      context,
      (c) => AlertDialog(
        title: const Text('Conversation history'),
        content: SizedBox(
          width: 540,
          height: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ends.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    '${ends.length == 1 ? 'This conversation has another branch' : 'This conversation has ${ends.length} other branches'}. '
                    'A row marked “Another branch ends here” opens that branch with every message on it.',
                    style: Theme.of(c).textTheme.bodySmall,
                  ),
                ),
              Expanded(
                // A tile paints its selected colour on the nearest Material.
                // Without one here that is the dialog, and a half-scrolled
                // selected row shows through below the list.
                child: Material(
                  type: MaterialType.transparency,
                  clipBehavior: Clip.hardEdge,
                  child: ListView.builder(
                    itemCount: all.length,
                    itemBuilder: (_, i) {
                      final m = all[i];
                      final hidden = ends[m.id];
                      return ListTile(
                        title: Text(
                          m.body.isEmpty ? m.files.join(' · ') : m.body,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          hidden == null
                              ? m.speaker(f)
                              : '${m.speaker(f)}\nAnother branch ends here · '
                                    '${hidden == 1 ? '1 message' : '$hidden messages'} not in this chat',
                        ),
                        trailing: hidden == null
                            ? null
                            : const Icon(Icons.call_split, size: 18),
                        selected: m.id == f.head,
                        onTap: () => Navigator.pop(c, m),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [dialogButton(c, 'Close')],
      ),
      name: 'history',
    );
    if (picked == null) return;
    final reply = picked.role == 'user'
        ? await widget.vault.db.getOptional(
            "SELECT * FROM messages WHERE parent=? AND role='assistant' ORDER BY created DESC LIMIT 1",
            [picked.id],
          )
        : null;
    await branch(f, reply == null ? picked : Message.fromRow(reply));
  }

  Future<String?> editText(
    String title,
    String original, {
    String? label,
    String action = 'Save',
    int minLines = 3,
    bool nonEmpty = false,
    String? note,
  }) async {
    if (!mounted) return null;
    return editPrompt(
      context,
      title,
      original,
      label: label,
      action: action,
      minLines: minLines,
      nonEmpty: nonEmpty,
      note: note,
    );
  }

  // Revise, Regenerate and Edit reply add a sibling of [m] and move the chat
  // to it. Anything that followed [m] stays on the branch it was written on.
  // Say so before the save when that is more than the reply being replaced.
  String? branchNote(Message m) {
    final at = messages.indexWhere((x) => x.id == m.id);
    final after = at < 0 ? 0 : messages.length - at - 1;
    if (after < (m.role == 'user' ? 2 : 1)) return null;
    return 'This starts a new branch here. '
        '${after == 1 ? 'The message after it leaves this chat and stays' : 'The $after messages after it leave this chat and stay'} '
        'in Conversation history.';
  }

  Future<void> inspect() => open(Inspector(session), 'last-request');
  // Cancel the in-flight turn before deleting its sources, then clear only
  // this Figure's transient receipt/attachment state. Vault.eraseHistory owns
  // durable data removal; this layer owns what the room still has in memory.
  // A cursor-only refresh would leave private erased material in Last Request
  // and could allow the flight to try saving a reply to deleted history.
  // The transcript is chosen for one export and never remembered: the switch
  // is off every time this opens.
  Future<void> exportFigure(Figure f) async {
    var transcript = false;
    final go = await dialog<bool>(
      context,
      (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: const Text('Export editable Figure'),
          scrollable: true,
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Saves a ZIP with ${f.name}’s card and album files.'),
                switchRow(
                  'Include current conversation as a readable transcript',
                  transcript,
                  (v) => update(() => transcript = v),
                  detail: 'Adds private chat text to the ZIP.',
                  padding: EdgeInsets.zero,
                ),
                if (transcript)
                  Text(
                    'The ZIP will contain private chat text: what you and '
                    '${f.name} wrote in the conversation that is open now, as '
                    'a text file anyone who has the ZIP can read. The '
                    'transcript does not restore the conversation. Leave '
                    'the option off to share with RC 1.0.13: that version '
                    'and earlier ones will not import a ZIP that holds a '
                    'transcript.',
                    style: TextStyle(color: Theme.of(c).colorScheme.error),
                  ),
              ],
            ),
          ),
          actions: [
            dialogButton(c, 'Cancel'),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Export'),
            ),
          ],
        ),
      ),
      name: 'figure-export',
    );
    if (go != true || !mounted) return;
    await shareFigure(widget.vault, f, transcript: transcript);
  }

  Future<void> eraseHistory(Figure f) async {
    if (!await confirm(
      context,
      'Erase this history, diary and unpinned memories? Pinned memories stay.',
    )) {
      return;
    }
    session.cancelTurn(f.id);
    await widget.vault.eraseHistory(f.id);
    session.evidence.removeWhere((e) => e.figure == f.id);
    attached.remove(f.id);
    if (current?.id == f.id) {
      draftTimer?.cancel();
      draft.clear();
    }
    await refresh();
  }

  Future<void> deleteFigure(Figure f) async {
    if (!await confirm(
      context,
      'Delete “${f.label}” and its ${f.parentFigure == null ? 'What If rooms, conversations' : 'conversation'}, memories, diary and media?',
    )) {
      return;
    }
    for (final room in figures.where(
      (r) => r.id == f.id || r.parentFigure == f.id,
    )) {
      session.cancelTurn(room.id);
    }
    // Only an explicit owner deletion also deletes the What If rooms.
    await widget.vault.db.writeTransaction((tx) async {
      await tx.execute('DELETE FROM figures WHERE parentFigure=?', [f.id]);
      await tx.execute('DELETE FROM figures WHERE id=?', [f.id]);
    });
    await refresh();
  }

  Future<void> openVault() => open(
    VaultPage(widget.vault, (next) async {
      // Keep the vault picker and all current-room services available if
      // persisting the selection fails. Only a committed profile can depart.
      await next.activate();
      if (!mounted) {
        await next.close();
        return;
      }
      flushDraft();
      _departing = true;
      writingTimer?.cancel();
      deviceSync.automatic.close();
      if (Platform.isAndroid) unbindAndroidSync(deviceSync);
      // All routes above the room belong to the departing vault.
      Navigator.of(context).popUntil((route) => route.isFirst);
      return widget.switchVault(next, _settled);
    }),
    'vault',
  );

  Future<void> replyAction(
    String action,
    Figure f,
    Message m,
  ) => guarded(() async {
    switch (action) {
      case 'Revise' || 'Regenerate':
        final user = m.role == 'user';
        final hasPicture =
            user &&
            m.files.isNotEmpty &&
            await widget.vault.db.getOptional(
                  "SELECT 1 FROM attachments WHERE message=? AND mime LIKE 'image/%' LIMIT 1",
                  [m.id],
                ) !=
                null;
        final edited = await editText(
          user
              ? (m.directed ? 'Revise scene direction' : 'Revise message')
              : 'Regenerate reply',
          user ? m.body : '',
          label: user ? null : 'Optional direction for this reply',
          action: user ? 'Send revision' : 'Regenerate',
          minLines: 2,
          nonEmpty: user && !hasPicture,
          note: branchNote(m),
        );
        if (edited == null || !mounted || current?.id != f.id) return;
        await (user
            ? send(text: edited, revise: m)
            : send(regenerate: m, direction: edited));
      case 'Stop playback':
        await voice.stop();
      case 'Read aloud':
        await voice.readAloud(widget.vault, f.id, m.body);
      case 'Leave out of future replies'
          when await confirm(
            context,
            'Leave this exchange out of future replies?',
          ):
        await widget.vault.db.execute(
          'INSERT OR IGNORE INTO omissions VALUES(?,?)',
          [m.role == 'user' ? m.id : m.parent, f.id],
        );
      case 'Edit reply':
        final text = await editText('Edit reply', m.body, note: branchNote(m));
        if (text == null || text.isEmpty || text == m.body) return;
        await widget.vault.append(f.id, m.parent, f.head, 'assistant', text);
        await refresh();
    }
  });

  void applyPalette() => widget.onPalette(
    KeepPalette.values.asNameMap()[roomOptions['palette']] ?? KeepPalette.keep,
  );
  Future<void> preferences() => open(
    ValueListenableBuilder(
      valueListenable: roomPreferences,
      builder: (_, values, _) => PreferencesPage(
        values,
        // Restoring a default is an explicit value, an ordinary edit. A
        // deletion would outrank a choice made on another device before the
        // two had synced.
        (key, value) => widget.vault.db.execute(
          'INSERT INTO preferences VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value WHERE value!=excluded.value',
          ['$_optionPrefix$key', value],
        ),
        portraitShare,
        screenActions(current),
      ),
    ),
    'settings',
  );

  bool portraitInitialized = false;
  final portraitShare = ValueNotifier(balancedPortrait);
  String get portraitKey => 'room.portrait.${Platform.operatingSystem}';
  Future<void> savePortrait() => guarded(
    () => widget.vault.db.execute(
      'INSERT OR REPLACE INTO preferences VALUES(?,?)',
      [portraitKey, portraitShare.value.toString()],
    ),
  );

  Future<void> portraitSize() async {
    final value = await dialog<double>(
      context,
      (c) => SimpleDialog(
        title: const Text('Portrait size'),
        children: [
          for (final MapEntry(key: label, value: fraction)
              in portraitSizes.entries)
            actionRow(
              label,
              () => Navigator.pop(c, fraction),
              trailing: portraitHandset(c)
                  ? null
                  : Text('${(fraction * 100).round()}%', style: technical),
              selected: (portraitShare.value - fraction).abs() < .001,
            ),
        ],
      ),
      name: 'portrait.size',
    );
    if (value != null && mounted) {
      portraitShare.value = value;
      await savePortrait();
    }
  }

  Future<void> narratorAside(Figure f) async {
    final cue = await editText('Direct the scene', '');
    if (cue != null && cue.isNotEmpty && mounted && current?.id == f.id) {
      addToDraft(f.id, '(($cue))');
    }
  }

  List<ToolGroup> commands(Figure? f, KeepDestinations screens) {
    RoomAction item(
      String label,
      FutureOr<void> Function() operation, [
      String detail = '',
    ]) => (
      controlId: null,
      label: label,
      detail: detail,
      run: () => guarded(() async => operation()),
    );
    RoomAction screen(
      String id,
      String label, [
      String detail = '',
      String? alias,
    ]) => (
      controlId: 'keep.tools.${alias ?? id}',
      label: label,
      detail: detail,
      run: screens[id]!,
    );
    return [
      if (f != null) ...[
        ToolGroup('conversation', 'Conversation', Icons.edit_note, [
          if (!session.pendingReplies.containsKey(f.id) &&
              messages.lastOrNull?.role != 'user') ...[
            item(
              f.route.acceptsImages
                  ? 'Attach a document or image'
                  : 'Attach a document',
              () => attach(f),
            ),
            if (!f.directing)
              item(
                'Direct the scene',
                () => narratorAside(f),
                'Add a narrator aside to your draft',
              ),
          ],
          screen(
            'figure.scene',
            'Scene & narration',
            'Ongoing direction for ${f.name}',
          ),
          screen('figure.actor', 'Actor model', f.route.model),
          screen('figure.director', 'Director model'),
          screen('figure.soul', 'Soul model'),
          screen('history', 'Conversation history'),
          screen('last-request', 'Last Request'),
        ]),
        ToolGroup('editor', 'Figure editor', Icons.person_outline, [
          screen('figure.identity', 'Figure editor', f.name),
          if (f.roomLabel == null)
            screen(
              'soul-engine',
              'Soul Engine',
              'Compile ${f.name} for the Actor',
            ),
          screen('album', 'Album', 'Portrait and artwork'),
          screen('voice', 'Voice', 'Speech and voice cloning'),
          screen(
            'what-if.create',
            'Create What If',
            'Branch into a separate scenario',
          ),
        ]),
        ToolGroup('memory', 'Memory & diary', Icons.bookmarks_outlined, [
          screen('memory', 'Memory'),
          screen('diary', 'Diary'),
        ]),
      ],
      ToolGroup('figures', 'Figures', Icons.people_outline, [
        for (final entry in figures)
          item(
            entry.label,
            () => selectFigure(entry),
            entry.id == f?.id ? 'Current conversation' : '',
          ),
        screen('figure.create', 'Create Figure'),
        screen('figure.import', 'Import Figure'),
      ]),
      ToolGroup('profile', 'Your profile', Icons.badge_outlined, [
        screen(
          'profile',
          'Your profile',
          'Your name, pronouns and shared facts',
        ),
      ], open: screens['profile']),
      ToolGroup('settings', 'Settings', Icons.tune, [
        screen(
          'portrait.size',
          'Portrait size',
          portraitHandset(context)
              ? portraitSizeLabel(portraitShare.value)
              : '${(portraitShare.value * 100).round()}% of the room',
        ),
        screen('settings', 'Wandering Thoughts'),
        screen('enthusiast-stats', 'Enthusiast stats'),
        if (f != null)
          screen('figure.after-dark', 'After Dark', '', 'after-dark'),
        screen('models.actor', 'Actor model'),
        screen('models.director', 'Director model'),
        screen('models.soul', 'Soul model'),
        screen('providers', 'Providers'),
        screen('help', 'Help'),
      ], open: screens['settings']),
      ToolGroup('vault', 'Vault & sync', Icons.storage_outlined, [
        screen('sync', 'Sync'),
        screen('vault', 'Vault', 'Back up and restore'),
        if (f != null) ...[
          item('Export editable Figure', () => exportFigure(f)),
          item('Erase history', () => eraseHistory(f)),
          item('Delete Figure', () => deleteFigure(f)),
        ],
      ]),
    ];
  }

  Future<void> tools([String? section, bool focusSearch = false]) async {
    await _transcriptRead;
    if (!mounted || _departing) return;
    if (portraitHandset(context)) FocusScope.of(context).unfocus();
    final chosen = await showRoomTools(
      context,
      commands(current, screenActions(current)),
      section: section,
      focusSearch: focusSearch,
    );
    if (mounted) chosen?.call();
  }

  bool railOpen = false;

  void selectFigure(Figure f) {
    flushDraft();
    setState(() => error = null);
    refresh(f.id);
  }

  Future<void> importFigure() async {
    final id = await open<String>(
      ImportFigurePage(widget.vault),
      'figure.import',
    );
    if (id != null && mounted) await refresh(id);
  }

  // Close the gallery before the chosen action opens its own surface.
  Future<void> gallery() async {
    void leave(VoidCallback then) {
      Navigator.pop(context);
      then();
    }

    final screens = screenActions(current);
    final selected = await open<Figure>(
      ReadingPage(
        maxWidth: 1080,
        appBar: PageBar(
          title: const Text('Figures'),
          actions: [
            actionButton(
              'Create',
              () => leave(screens['figure.create']!),
              icon: Icons.person_add_alt,
            ),
            actionButton(
              'Import Figure',
              () => leave(screens['figure.import']!),
              icon: Icons.file_open_outlined,
            ),
          ],
        ),
        body: ValueListenableBuilder(
          valueListenable: _galleryFigures,
          builder: (_, visible, _) => FigureGallery(
            vault: widget.vault,
            figures: visible,
            onOpen: (f) => Navigator.pop(context, f),
            onEdit: (f) => leave(() => edit(f)),
          ),
        ),
      ),
      'figures',
    );
    if (selected != null && mounted) selectFigure(selected);
  }

  Widget navigation(bool drawer, KeepDestinations screens) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final expanded = drawer || (wide && railOpen);
    final f = current;
    Widget link(
      IconData icon,
      String title,
      VoidCallback action, [
      bool selected = false,
      String? detail,
    ]) {
      void open() {
        if (drawer) Navigator.pop(context);
        action();
      }

      return expanded
          ? ListTile(
              leading: Icon(icon),
              title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: detail == null
                  ? null
                  : Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: technical,
                    ),
              selected: selected,
              onTap: open,
            )
          : IconButton(
              tooltip: detail == null ? title : '$title\n$detail',
              onPressed: open,
              icon: Icon(
                icon,
                color: selected ? Theme.of(context).colorScheme.primary : muted,
              ),
            );
    }

    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
      children: [
        if (!drawer)
          menu(wide ? () => setState(() => railOpen = !railOpen) : null),
        if (drawer) const ListTile(title: Text('Keep', style: heading)),
        if (!drawer || f != null) ...[
          link(Icons.more_horiz, 'Room tools', screens['tools']!),
          if (f != null)
            link(
              Icons.tune,
              'Actor model',
              screens['figure.actor']!,
              false,
              f.route.model,
            ),
          link(
            Icons.receipt_long_outlined,
            'Last Request',
            screens['last-request']!,
          ),
        ],
        if (drawer) link(Icons.forum_outlined, 'Conversation', () {}, true),
        link(Icons.people_outline, 'Figures', screens['figures']!),
        if (f != null) ...[
          link(
            Icons.edit_outlined,
            'Figure editor',
            screens['figure.identity']!,
          ),
          link(
            Icons.bookmarks_outlined,
            'Memory & diary',
            () => tools('memory'),
          ),
          link(Icons.history, 'Conversation history', screens['history']!),
        ],
        link(Icons.settings_outlined, 'Settings', screens['settings']!),
        if (expanded) ...[
          const Divider(height: 16),
          for (final figure in figures)
            link(
              Icons.person_outline,
              figure.label,
              () => selectFigure(figure),
              f?.id == figure.id,
            ),
          link(Icons.badge_outlined, 'Your profile', screens['profile']!),
          link(
            Icons.file_open_outlined,
            'Import Figure',
            screens['figure.import']!,
          ),
          link(
            Icons.person_add_alt,
            'Create Figure',
            screens['figure.create']!,
          ),
          link(Icons.sync_outlined, 'Sync', screens['sync']!),
          link(Icons.lock_outline, 'Vault', screens['vault']!),
          link(Icons.help_outline, 'Help', screens['help']!),
        ],
      ],
    );
  }

  Widget message(Figure f, Message m, bool busy) {
    final user = m.role == 'user';
    final onBubble = Theme.of(context).colorScheme.onPrimaryContainer;
    return _TurnCard(
      key: ValueKey(m.id),
      name: m.speaker(f),
      user: user,
      menu: (label) => PopupMenuButton<String>(
        tooltip: user ? 'Message actions' : 'Reply actions',
        padding: EdgeInsets.zero,
        onSelected: (s) => replyAction(s, f, m),
        itemBuilder: (_) => [
          for (final s
              in user
                  ? ['Revise']
                  : [
                      'Regenerate',
                      'Edit reply',
                      'Read aloud',
                      'Stop playback',
                      'Leave out of future replies',
                    ])
            PopupMenuItem(
              value: s,
              enabled: !(busy && (s == 'Revise' || s == 'Regenerate')),
              child: Text(s),
            ),
        ],
        child: label,
      ),
      child: !user
          ? FigureReply(saved: m.body)
          // Selectable like a reply, and for the same reason not a
          // SelectableText: that widget carries its own scroller, which read
          // the transcript's saved offset when it was built, started away
          // from zero and from then on took every drag that began on the
          // message. On a phone the transcript would not move until a
          // rotation laid the room out again.
          : SelectionArea(
              child: formSection([
                if (m.files.isNotEmpty)
                  Text(
                    m.files.join(' · '),
                    style: technical.copyWith(color: onBubble),
                  ),
                if (m.publicText.isNotEmpty)
                  Text(
                    m.publicText,
                    style: userWriting.copyWith(color: onBubble),
                    textWidthBasis: TextWidthBasis.longestLine,
                  ),
                if (!m.directed)
                  for (final cue in narratorAsides.allMatches(m.body))
                    Text(
                      'Reply direction · ${cue[1]!.trim()}',
                      style: technical.copyWith(color: onBubble),
                    ),
              ]),
            ),
    );
  }

  Future<void> unsay(Figure f) async {
    final typed = draft.text;
    try {
      final withdrawn = await widget.vault.unsay(f.id, messages.last.id);
      if (withdrawn != null) {
        session.cancelTurn(f.id);
        // The message is already deleted. Return its content to the owning
        // Figure's draft and attachments even if the owner switched rooms
        // while the transaction ran.
        attached[f.id] = [...withdrawn.files, ...?attached[f.id]];
      }
      final here = mounted && current?.id == f.id;
      final text = [
        ?withdrawn?.text,
        here ? draft.text : typed,
      ].where((s) => s.isNotEmpty).join(' ');
      if (!here) {
        await widget.vault.db.execute(_saveDraft, [text, f.id]);
        return;
      }
      if (withdrawn != null) draft.text = text;
      writeDraft(f.id, text);
      if (withdrawn != null) await refresh();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  // The draft controller outlives layout changes. Keep the composer identity
  // stable when the keyboard changes viewport height or the portrait moves;
  // the focus-loss regression was fixed in cb91533. Enter and the Send button
  // converge on submit; the composing range lets the IME finish input without
  // accidentally submitting a turn.
  Widget composer(Figure f, PendingReply? pending, KeepDestinations screens) {
    final busy = pending != null;
    final pixel = 1 / MediaQuery.devicePixelRatioOf(context);
    final unanswered = !busy && messages.lastOrNull?.role == 'user';
    final VoidCallback? toggleMode = busy || unanswered
        ? null
        : () {
            draftFocus.requestFocus();
            _modeChange = guarded(() async {
              await widget.vault.toggleDirecting(f.id);
              await refresh();
            });
          };
    void submit() {
      if (busy) return;
      final text = draft.text.trim();
      // The pending user message already owns its attachments and place in
      // history. Retry attaches direction to that reply without adding a turn.
      if (unanswered) {
        send(direction: text);
      } else if (text.isNotEmpty ||
          attached[f.id]?.any((file) => file.image) == true) {
        send(text: text);
      }
    }

    final input = identifiedControl(
      'keep.room.composer',
      TextField(
        controller: draft,
        focusNode: draftFocus,
        style: userWriting,
        onChanged: (value) {
          draftTimer?.cancel();
          draftTimer = Timer(
            const Duration(milliseconds: 250),
            () => writeDraft(f.id, value),
          );
        },
        minLines: 1,
        maxLines: 5,
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.all(12),
          hintText: unanswered
              ? 'Optional direction for this reply'
              : f.directing
              ? 'Direct the scene'
              : 'Message ${f.name}',
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
        ),
      ),
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xff242426),
            borderRadius: BorderRadius.circular(22),
            // A translucent rim under the curve softens its outermost pixel.
            boxShadow: Platform.isWindows
                ? [
                    BoxShadow(
                      color: f.directing
                          ? const Color(0x38d7bd68)
                          : const Color(0x66242426),
                      spreadRadius: .6 * pixel,
                    ),
                  ]
                : null,
            border: f.directing
                ? Border.all(color: const Color(0xffd7bd68), width: 1.5)
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                ComposerMenu(
                  key: ValueKey(f.id),
                  draft: draft,
                  directing: f.directing,
                  toggleMode: toggleMode,
                  acceptsImages: f.route.acceptsImages,
                  attachDocument: busy || unanswered
                      ? null
                      : () => attach(f, images: false),
                  attachPicture:
                      busy ||
                          unanswered ||
                          attached[f.id]?.any((file) => file.image) == true
                      ? null
                      : () => attach(f, documents: false),
                  addAside: busy || unanswered
                      ? null
                      : () => guarded(() => narratorAside(f)),
                  screens: screens,
                ),
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    onKeyEvent: (_, event) {
                      final value = draft.value;
                      if (!value.composing.isCollapsed) {
                        return KeyEventResult.ignored;
                      }
                      final keyboard = HardwareKeyboard.instance;
                      if (KeepShortcut.asterisk.binding.accepts(
                            event,
                            keyboard,
                          ) &&
                          value.selection.isValid) {
                        final range = value.selection;
                        draft.value = TextEditingValue(
                          text: value.text.replaceRange(
                            range.start,
                            range.end,
                            '*',
                          ),
                          selection: TextSelection.collapsed(
                            offset: range.start + 1,
                          ),
                        );
                        writeDraft(f.id, draft.text);
                        return KeyEventResult.handled;
                      }
                      if (toggleMode != null &&
                          KeepShortcut.director.binding.accepts(
                            event,
                            keyboard,
                          )) {
                        if (event is KeyDownEvent) toggleMode();
                        return KeyEventResult.handled;
                      }
                      if (!sendsDraft(event)) return KeyEventResult.ignored;
                      if (event is KeyDownEvent) submit();
                      return KeyEventResult.handled;
                    },
                    child: input,
                  ),
                ),
                if (Platform.isWindows)
                  DictationButton(f.id, (id, words) async {
                    if (current?.id == id) {
                      addToDraft(id, words);
                    } else {
                      await widget.vault.db.execute(
                        "INSERT INTO drafts(figure,body) SELECT id,? FROM figures WHERE id=? ON CONFLICT(figure) DO UPDATE SET body=trim(drafts.body||' '||excluded.body)",
                        [words, id],
                      );
                    }
                  }),
                if (messages.lastOrNull?.role == 'user' &&
                    pending?.replacedId == null)
                  button(Icons.undo, 'Unsay', () => unsay(f)),
                // A running turn owns this button as Stop. The user message
                // stays, so Retry and Unsay follow as for any unanswered
                // turn, and a stopped regeneration leaves the saved reply.
                identifiedControl(
                  busy ? 'keep.room.stop' : 'keep.room.send',
                  IconButton.filled(
                    style: Platform.isWindows && pending?.cancelled != true
                        ? IconButton.styleFrom(
                            side: BorderSide(
                              color: Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: .27),
                              width: .75 * pixel,
                              strokeAlign: BorderSide.strokeAlignOutside,
                            ),
                          )
                        : null,
                    tooltip: busy
                        ? 'Stop reply'
                        : unanswered
                        ? 'Retry reply'
                        : 'Send',
                    onPressed: pending == null
                        ? submit
                        : pending.cancelled
                        ? null
                        : () => session.cancelTurn(f.id),
                    icon: Icon(
                      busy
                          ? Icons.stop
                          : unanswered
                          ? Icons.refresh
                          : Icons.arrow_upward,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget chat(Figure? f, KeepDestinations screens) {
    if (f == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 16,
            children: [
              Image.asset(
                'assets/keep-mark.png',
                width: (MediaQuery.sizeOf(context).shortestSide * .34).clamp(
                  96.0,
                  256.0,
                ),
                excludeFromSemantics: true,
              ),
              Text('Figures', style: heading.copyWith(fontSize: 28)),
              if (error != null) SelectableText(error!),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  actionButton(
                    'Create a Figure',
                    screens['figure.create']!,
                    button: FilledButton.icon,
                    icon: Icons.add,
                  ),
                  actionButton(
                    'Import Figure',
                    screens['figure.import']!,
                    button: OutlinedButton.icon,
                    icon: Icons.file_open_outlined,
                  ),
                ],
              ),
              actionButton('Your profile', screens['profile']!),
            ],
          ),
        ),
      );
    }
    final pending = session.pendingReplies[f.id];
    final busy = pending != null;
    final retake = pending?.replacedId;
    // The retake is a preview of a fork off this head. If History or sync
    // moves the head, the preview must stop masking the selected branch.
    final cut = retake != null && pending!.expectedHead == f.head
        ? messages.indexWhere((message) => message.id == retake)
        : -1;
    final count = cut >= 0 ? cut : messages.length;
    final showPending =
        pending != null &&
        (cut >= 0 ||
            (retake == null &&
                messages.lastOrNull?.role == 'user' &&
                messages.last.id == pending.parent));
    if (showPending && _openingReply != pending.id) {
      _openingReply = pending.id;
      scrollback.following = true;
    } else if (!showPending && _openingReply != messages.lastOrNull?.id) {
      _openingReply = null;
      scrollback.following = false;
    }
    final opening = showPending
        ? _TurnCard(
            // Keep the reveal mounted when its message is committed.
            key: ValueKey(pending.id),
            name: f.name,
            user: false,
            child: FigureReply(stream: pending.inference),
          )
        : _openingReply == null
        ? null
        : message(f, messages.last, busy);
    final historyCount = count - (!showPending && opening != null ? 1 : 0);
    final transcript = count == 0 && !showPending
        ? Center(
            child: Text('Start a conversation with ${f.name}.', style: reading),
          )
        : NotificationListener<UserScrollNotification>(
            onNotification: (event) {
              if (event.depth == 0 && event.direction != ScrollDirection.idle) {
                scrollback.following = false;
              }
              return false;
            },
            child: CustomScrollView(
              key: PageStorageKey(f.id),
              controller: scrollback,
              reverse: true,
              center: const ValueKey('conversation history'),
              slivers: [
                // Keep the reply anchored at its opening so new lines grow
                // below the reader's position. Anchoring it at the bottom
                // would move earlier lines with every wrap and cause jumps
                // if the viewport tried to restore the opening after paint.
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  sliver: SliverToBoxAdapter(child: opening),
                ),
                SliverPadding(
                  key: const ValueKey('conversation history'),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  sliver: SliverList.builder(
                    itemCount: historyCount,
                    itemBuilder: (_, i) =>
                        message(f, messages[historyCount - 1 - i], busy),
                  ),
                ),
              ],
            ),
          );
    final lane = Column(
      children: [
        Expanded(child: transcript),
        if (error != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 90),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: SelectableText(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ),
        if (attached[f.id] case final files? when files.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final file in files)
                  InputChip(
                    label: Text(file.name),
                    onDeleted: () => setState(() => files.remove(file)),
                  ),
              ],
            ),
          ),

        composer(f, pending, screens),
      ],
    );
    return RoomPortrait(
      widget.vault,
      f,
      portraitShare,
      portraitSize,
      savePortrait,
      lane,
      phoneBar: portraitHandset(context)
          ? Row(
              children: [
                menu(),
                Expanded(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: paper,
                    ),
                    onPressed: screens['figure.identity']!,
                    child: Text(
                      f.label,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: heading.copyWith(fontSize: 18),
                    ),
                  ),
                ),
                button(Icons.more_horiz, 'Room tools', screens['tools']!),
              ],
            )
          : null,
      placement: roomOptions['portraitPlacement'] ?? 'Auto',
      fitEntire: roomOptions['fitPortrait'] == 'on',
      thought:
          roomOptions['prepareWandering'] == 'on' &&
              !busy &&
              messages.lastOrNull?.role == 'assistant'
          ? WanderingBubble(
              session,
              f,
              messages.last,
              int.tryParse(roomOptions['quietStart'] ?? '') ?? 1320,
              int.tryParse(roomOptions['quietEnd'] ?? '') ?? 480,
              key: ValueKey(messages.last.id),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final narrow = MediaQuery.sizeOf(context).width < 760;
    final f = current;
    final screens = screenActions(f);
    final phoneRoom = f != null && portraitHandset(context);
    return CallbackShortcuts(
      bindings: {
        KeepShortcut.tools.binding: () => guarded(() => tools(null, true)),
        KeepShortcut.figures.binding: screens['figures']!,
        KeepShortcut.create.binding: screens['figure.create']!,
        if (f != null) KeepShortcut.compose.binding: draftFocus.requestFocus,
        if (f != null && session.pendingReplies.containsKey(f.id))
          KeepShortcut.stop.binding: () => session.cancelTurn(f.id),
        KeepShortcut.settings.binding: screens['settings']!,
        KeepShortcut.guide.binding: screens['keyboard-shortcuts']!,
        KeepShortcut.help.binding: screens['help']!,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          drawer: !Platform.isWindows || narrow
              ? Drawer(child: SafeArea(child: navigation(true, screens)))
              : null,
          appBar: Platform.isWindows || phoneRoom
              ? null
              : AppBar(
                  titleSpacing: 0,
                  title: Text(
                    f?.label ?? 'Keep',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    if (f != null)
                      button(
                        Icons.tune,
                        'Actor model',
                        screens['figure.actor']!,
                      ),
                    button(
                      Icons.receipt_long_outlined,
                      'Last Request',
                      screens['last-request']!,
                    ),
                    button(Icons.more_horiz, 'Room tools', screens['tools']!),
                  ],
                ),
          body: SafeArea(
            top: phoneRoom,
            bottom: false,
            child: Row(
              children: [
                if (Platform.isWindows) ...[
                  SizedBox(
                    width: railOpen && !narrow ? 248 : 48,
                    child: navigation(false, screens),
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(child: KeepBackdrop(child: chat(f, screens))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReplyScrollController extends ScrollController {
  bool following = false;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ReplyScrollPosition(
    this,
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

// Scroll position belongs to the transcript interaction, not the stream.
// A growing reply can change layout extents without an explicit new message.
// Preserve the reader's chosen position when they stop following; forcing
// scroll-to-bottom on every token steals the view while inspecting older prose.
// See the 3.0.18 visual/scroll evidence and later room refinements in VERIFICATION.md.
class _ReplyScrollPosition extends ScrollPositionWithSingleContext {
  final _ReplyScrollController controller;

  _ReplyScrollPosition(
    this.controller, {
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (controller.following) {
      // Stop with the opening and a little preceding context in view. From
      // here the reader owns the scroll position until the next reply starts.
      final margin = (viewportDimension * .15).clamp(0.0, 48.0);
      final cutoff = margin - viewportDimension;
      final target = minScrollExtent.clamp(cutoff, 0.0);
      if (minScrollExtent <= cutoff) controller.following = false;
      if ((target - pixels).abs() > .01) {
        // Let the viewport redo this layout before painting it.
        correctBy(target - pixels);
        return false;
      }
    } else if (!hasContentDimensions && pixels < minScrollExtent) {
      // A room can be revisited without the live reply it last scrolled past.
      correctBy(minScrollExtent - pixels);
      return false;
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

class _TurnCard extends StatelessWidget {
  final String name;
  final bool user;
  final Widget child;
  final Widget Function(Widget label)? menu;
  const _TurnCard({
    super.key,
    required this.name,
    required this.user,
    required this.child,
    this.menu,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const smallCorner = Radius.circular(5);
    final alignment = user ? Alignment.centerRight : Alignment.centerLeft;
    final label = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: Platform.isWindows ? 28 : 48,
        minWidth: 48,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Flexible(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: user ? colors.primary : muted,
              ),
            ),
          ),
          if (menu != null)
            const Icon(Icons.more_horiz, size: 15, color: muted),
        ],
      ),
    );
    return Container(
      alignment: alignment,
      padding: EdgeInsets.only(left: user ? 16 : 0, right: user ? 0 : 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: user ? 760 : 1040),
        child: formSection([
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16).copyWith(
                bottomRight: user ? smallCorner : null,
                bottomLeft: user ? null : smallCorner,
              ),
              color: user ? colors.primaryContainer : const Color(0xff252526),
            ),
            child: child,
          ),
          Semantics(container: true, child: menu?.call(label) ?? label),
        ], align: user ? CrossAxisAlignment.end : CrossAxisAlignment.start),
      ),
    );
  }
}

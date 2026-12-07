import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'appearance.dart' as ui show confirm;
import 'pairing_qr.dart';
import 'sync.dart';
import 'ledger_crypto.dart' show admissionFingerprint;

// UI for the existing coordinator, not the owner of any persisted sync state.
// Project configuration, invitation, admission, approval and merging are
// distinct actions. A displayed invitation or successful QR decode is only
// input to the workflow, not confirmation that another device may receive data.
// Reopening the page reads the saved state instead of reviving an old UI draft.
class SyncPage extends StatefulWidget {
  final VaultSync sync;
  final VoidCallback changed;
  const SyncPage(this.sync, this.changed, {super.key});
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> with PageOperation<SyncPage> {
  final input = TextEditingController(),
      project = TextEditingController(),
      webKey = TextEditingController();
  String? code, invite, pending, fingerprint, recovery;
  VaultSync get sync => widget.sync;

  @override
  void initState() {
    super.initState();
    act(() async {
      project.text = await sync.project();
      code = await sync.pairingCode();
      if (code != null) {
        recovery = await sync.recoveryToShow();
        await sync.sync();
      }
    });
  }

  @override
  void dispose() {
    input.dispose();
    project.dispose();
    webKey.dispose();
    super.dispose();
  }

  Future<void> act(Future<void> Function() action) => run('Syncing', () async {
    final previous = sync.remoteChanges, changed = widget.changed;
    try {
      await action();
    } on SyncFailure {
      // The status notifier retains the diagnostic when the page closes.
    } finally {
      if (sync.remoteChanges != previous) changed();
    }
  });

  Future<bool> confirm(
    String title,
    String detail,
    String button, {
    bool destructive = true,
  }) async =>
      mounted &&
      await ui.confirm(
        context,
        title,
        detail: detail,
        action: button,
        destructive: destructive,
      );

  // A camera or image supplies text only. Project selection and membership
  // are separate owner decisions, including when an installed account already
  // has a grant. Scanning never merges contents on its own.
  Future<void> scan(bool camera) async {
    final text = await scanPairingQr(camera: camera);
    if (text == null) return;
    final target = sync.invitationProject(text);
    input.text = text;
    fingerprint = null;
    problem = 'Invitation for $target. Choose Request access to continue.';
  }

  Future<void> join() async {
    final text = input.text.trim(), target = sync.invitationProject(text);
    if (project.text != target) {
      if (!await confirm(
        'Use this sync project?',
        target,
        'Use project',
        destructive: false,
      )) {
        return;
      }
      await sync.useInvitationProject(text);
      project.text = target;
    }
    final status = await sync.requestAdmission(text);
    if (!status.approved) {
      fingerprint = status.fingerprint;
      problem =
          'Compare the device fingerprint with the owner. After approval, check again.';
      return;
    }
    if (!await confirm(
      'Join this vault?',
      'This merges this profile’s contents with the approved vault on $target.',
      'Join and sync',
      destructive: false,
    )) {
      return;
    }
    code = await sync.pair(text);
    input.clear();
    fingerprint = null;
    problem = 'Joined the protected vault.';
  }

  VoidCallback? submit(Future<void> Function() action) =>
      busy ? null : () => act(action);
  Widget button(
    String label,
    Future<void> Function() action, {
    IconData? icon,
  }) => actionButton(
    label,
    submit(action),
    button: OutlinedButton.icon,
    icon: icon,
  );
  Widget tile(String title, Widget? subtitle, [Widget? trailing]) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: subtitle,
    trailing: trailing,
  );
  Widget copyValue(String title, String value) => tile(
    title,
    SelectableText(
      value,
      maxLines: title == 'Recovery code' ? null : 3,
      style: technical,
    ),
    actionIcon(
      'Copy $title',
      Icons.copy,
      () => Clipboard.setData(ClipboardData(text: value)),
    ),
  );
  Future<void> showInvite() async {
    invite = await sync.inviteForDisplay();
    pending = null;
    if (mounted) {
      await showPairingQr(context, 'Scan on the new device', invite!);
    }
  }

  // Keep the private recovery record out of the invitation widget and QR.
  // Acknowledgment deletes its local display copy only after the owner saves it.
  Future<void> showRecovery() async {
    final value = recovery = await sync.recoveryToShow();
    if (value == null || !mounted) return;
    final saved = await dialog<bool>(
      context,
      (c) => AlertDialog(
        title: const Text('Save your offline recovery code'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'With this code and the sync project, someone can recover the vault and remove its devices. Store it privately.',
              ),
              copyValue('Recovery code', value),
            ],
          ),
        ),
        actions: [
          dialogButton(c, 'Later', false),
          actionButton(
            'I saved it',
            () => Navigator.pop(c, true),
            button: FilledButton.icon,
          ),
        ],
      ),
    );
    if (saved == true) {
      await sync.acknowledgeRecovery();
      recovery = null;
    }
  }

  Future<void> recover() async {
    final value = await editText<String>(
      context,
      'Recover a protected vault',
      '',
      (v) => v.trim(),
      label: 'Offline recovery code',
      action: 'Continue',
      minLines: 1,
      maxLines: 1,
      secret: true,
    );
    if (value == null ||
        !await confirm(
          'Replace access to the vault?',
          'This device becomes the only member. All previous devices and the old recovery code lose future access.',
          'Recover vault',
        )) {
      return;
    }
    code = await sync.recoverProtected(value);
    await showRecovery();
  }

  Future<void> disconnect({required bool retire}) async {
    if (!await confirm(
      retire ? 'Retire this vault?' : 'Disconnect this device?',
      retire
          ? 'This removes the hosted vault for every device. Each device keeps its local contents.'
          : 'This profile keeps its local contents. Another member can revoke its hosted grant. ',
      retire ? 'Retire vault' : 'Disconnect',
    )) {
      return;
    }
    await (retire ? sync.retire() : sync.leave());
    code = pending = recovery = invite = null;
    input.clear();
  }

  // Group the controls that complete one task. Keeping the gaps on the group
  // also keeps them correct as a fingerprint, recovery code or device appears.
  Widget group(List<Widget> children) =>
      formSection(children, shrink: true, spacing: controlGap);

  Widget inputField(
    String label,
    TextEditingController controller, {
    ValueChanged<String>? changed,
  }) => TextField(
    controller: controller,
    autocorrect: false,
    enableSuggestions: false,
    onChanged: changed,
    decoration: InputDecoration(labelText: label),
  );

  List<Widget> unpairedControls() => [
    group([
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 4, bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: Text(
          project.text.isEmpty ? 'Use your Firebase project' : project.text,
        ),
        children: [
          group([
            inputField('Realtime Database URL', project),
            inputField('Web API key', webKey),
            button('Save project', () async {
              await sync.configure(project.text, webKey.text);
              problem = 'Project saved.';
            }),
          ]),
        ],
      ),
      actionButton(
        'Create synced vault',
        submit(() async {
          code = await sync.pair();
          await showRecovery();
        }),
        button: FilledButton.icon,
      ),
    ]),
    group([
      tile(
        'Join another device’s vault',
        const Text(
          'On the paired device, open Device sync and choose Show pairing QR.',
        ),
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (Platform.isAndroid)
            button(
              'Scan pairing QR',
              () => scan(true),
              icon: Icons.qr_code_scanner,
            ),
          button(
            'Open QR image',
            () => scan(false),
            icon: Icons.image_outlined,
          ),
        ],
      ),
      inputField(
        'Pairing invitation',
        input,
        changed: (_) {
          if (fingerprint != null) setState(() => fingerprint = null);
        },
      ),
      if (fingerprint != null)
        tile(
          'Your device fingerprint',
          SelectableText(fingerprint!, style: technical),
        ),
      button(fingerprint == null ? 'Request access' : 'Check approval', join),
    ]),
    actionButton('Recover with offline code', submit(recover)),
  ];

  List<Widget> protectedControls() => [
    group([
      tile('Barghest protected vault', Text(project.text)),
      button('Show pairing QR', showInvite, icon: Icons.qr_code),
      if (invite != null) copyValue('Pairing invitation', invite!),
      button('Check for pairing request', () async {
        pending = await sync.pendingAdmission();
        if (pending == null) {
          problem = 'No device has requested access.';
        }
      }),
      if (pending != null) ...[
        tile(
          'Compare with the new device',
          SelectableText(admissionFingerprint(pending!), style: technical),
        ),
        button('Approve matching device', () async {
          await sync.approvePending(pending!);
          pending = null;
          invite = null;
          problem = 'Approved. The new device can now join.';
        }),
      ],
    ]),
    group([
      for (final uid in sync.otherMembers)
        tile(
          'Paired device · ${uid.substring(uid.length - 6)}',
          null,
          actionButton(
            'Remove',
            submit(() async {
              if (await confirm(
                'Remove this device?',
                'It keeps downloaded data. Future changes use a fresh key for the remaining devices.',
                'Remove device',
              )) {
                await sync.changeMember(remove: uid);
              }
            }),
          ),
        ),
      button('Sync now', () async {
        await sync.sync();
        problem = 'Vault is up to date.';
      }),
      if (recovery != null)
        button('Save recovery code', showRecovery)
      else
        button('Replace recovery code', () async {
          if (await confirm(
            'Replace recovery code?',
            'The previous recovery code loses access. Store the replacement offline.',
            'Replace',
          )) {
            await sync.replaceRecovery();
            await showRecovery();
          }
        }),
      button('Clean up synced history', () async {
        if (await confirm(
          'Replace synced history?',
          'Other devices adopt this vault, including its deletions, when they reconnect. Edits they have not synced yet are replaced too.',
          'Replace synced history',
        )) {
          await sync.cleanup();
        }
      }),
    ]),
    group([
      button('Disconnect this device', () => disconnect(retire: false)),
      button('Retire hosted vault', () => disconnect(retire: true)),
    ]),
  ];

  Widget syncStatus() => ValueListenableBuilder(
    valueListenable: sync.status,
    builder: (context, status, _) {
      if (status == null) return const SizedBox.shrink();
      final (title, detail) = switch (status.state) {
        SyncState.synced => (
          'Synced',
          'Local and hosted changes converged at the last sync.',
        ),
        SyncState.pending => (
          'Sync pending',
          'Connectivity is temporarily unavailable. Local changes remain saved. Keep will retry on its usual schedule.',
        ),
        SyncState.requiresAttention => (
          'Sync requires attention',
          'Synchronization stopped. Local changes remain saved.',
        ),
      };
      final failure = status.lastFailure;
      return group([
        tile(title, Text(detail)),
        if (failure != null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Last sync diagnostic'),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                '${failure.observedAt.toLocal()}\n${failure.detail}',
                style: technical,
              ),
            ],
          ),
      ]);
    },
  );

  @override
  Widget build(BuildContext context) => ReadingPage(
    appBar: PageBar(title: const Text('Device sync')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: formSection([
            if (code == null)
              ...unpairedControls()
            else ...[
              syncStatus(),
              ...protectedControls(),
            ],
            if (busy) const LinearProgressIndicator(),
            if (problem != null) SelectableText(problem!),
          ], spacing: 20),
        ),
      ),
    ),
  );
}

import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'appearance.dart';
import 'blackflag.dart';

/// This build. `test/updates_test.dart` holds these to `pubspec.yaml`, so a
/// release that bumps one and not the other fails its tests.
const keepStage = 'RC', keepVersion = '1.0.18', keepBuild = 2080;

const _repository = 'https://github.com/sanderstekworkplace-blip/STEK-Keep';

typedef KeepRelease = ({String stage, String version, int build});

String releaseName(KeepRelease r) => 'Keep ${r.stage} ${r.version}';

/// Reads the release record the installers also read. Anything else that
/// arrives from that address is refused.
KeepRelease parseRelease(Object? receipt) => switch (receipt) {
  {'stage': String stage, 'version': String version, 'build': int build}
      when RegExp(r'^[A-Za-z]{1,16}$').hasMatch(stage) &&
          RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$').hasMatch(version) &&
          build > 0 =>
    (stage: stage, version: version, build: build),
  _ => throw const FormatException(
    'GitHub returned something other than Keep’s release record.',
  ),
};

/// Asks GitHub which Keep release is current. Keep makes this request only
/// when the owner presses Check, or at opening when the owner has turned that
/// on. It is one download with no credential, and it says nothing about this
/// installation or its vault beyond what any download shows GitHub: an
/// address and a time.
Future<KeepRelease> latestRelease() async {
  final client = privateClient()
    ..connectionTimeout = const Duration(seconds: 15);
  try {
    final response = await publicDownload(
      client,
      Uri.parse('$_repository/releases/latest/download/release-receipt.json'),
    );
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw StateError(
        'GitHub answered HTTP ${response.statusCode} for Keep’s release record.',
      );
    }
    return parseRelease(await boundedJson(response, 64 * 1024));
  } on SocketException {
    throw StateError('Could not reach GitHub. Check this device’s connection.');
  } finally {
    client.close(force: true);
  }
}

bool newer(KeepRelease r) => r.build > keepBuild;

/// The line that installs the current release on a desktop, the same one the
/// download page gives. Android installs from a file, so it has a link.
String? get updateCommand => Platform.isWindows
    ? 'irm $_repository/raw/main/Install-Windows.ps1 | iex'
    : Platform.isLinux
    ? 'wget -qO- $_repository/raw/main/Install-Ubuntu.sh | sh'
    : null;

String apkLink(KeepRelease r) =>
    '$_repository/releases/download/v${r.version}/Keep-${r.stage}-${r.version}-Android-arm64.apk';

/// Checks once at opening for an owner who asked for it. A failed check is
/// silent: Keep was not asked just now, and the next opening asks again.
Future<KeepRelease?> newerAtOpening() async {
  try {
    final release = await latestRelease();
    return newer(release) ? release : null;
  } catch (_) {
    return null;
  }
}

/// Settings rows: this version, and a check the owner starts.
class UpdateCheck extends StatefulWidget {
  const UpdateCheck({super.key});
  @override
  State<UpdateCheck> createState() => _UpdateCheckState();
}

class _UpdateCheckState extends State<UpdateCheck>
    with PageOperation<UpdateCheck> {
  static const _browser = MethodChannel('keep/updates');
  KeepRelease? found;

  Future<void> check() => run('Checking', () async {
    found = null;
    try {
      found = await latestRelease();
    } on StateError catch (e) {
      problem = e.message;
      return;
    } on FormatException catch (e) {
      problem = e.message;
      return;
    }
    if (!newer(found!)) {
      problem = 'This is the current version.';
      found = null;
    }
  });

  void copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    notify(context, 'Copied the install line.');
  }

  @override
  Widget build(BuildContext context) {
    final release = found, command = updateCommand;
    return Column(
      children: [
        identifiedControl(
          'keep.settings.updates.check',
          actionRow(
            'Check for a new version',
            busy ? null : check,
            detail: busy
                ? 'Asking GitHub…'
                : problem ??
                      'This is Keep $keepStage $keepVersion, build $keepBuild.',
            trailing: const Icon(Icons.refresh),
          ),
        ),
        if (release != null && command != null)
          identifiedControl(
            'keep.settings.updates.command',
            actionRow(
              '${releaseName(release)} is available',
              () => copy(command),
              detail: Platform.isWindows
                  ? 'Copy this line. Right-click Start, choose Terminal, paste it and press Enter. Then close Keep and open it again.\n$command'
                  : 'Ubuntu installs it with your other updates when Keep’s software source is set up. To update now, or to set that up, copy this line, paste it into a terminal and press Enter. Then close Keep and open it again.\n$command',
              trailing: const Icon(Icons.copy),
            ),
          ),
        if (release != null && command == null)
          identifiedControl(
            'keep.settings.updates.download',
            actionRow(
              '${releaseName(release)} is available',
              () async {
                try {
                  await _browser.invokeMethod<void>('open', apkLink(release));
                } on PlatformException catch (e) {
                  if (context.mounted) {
                    notify(
                      context,
                      e.message ?? 'Android could not open the download.',
                    );
                  }
                }
              },
              detail:
                  'Opens the download in your browser. Open the downloaded file and choose Update. Your vault stays as it is.',
              trailing: const Icon(Icons.download),
            ),
          ),
      ],
    );
  }
}

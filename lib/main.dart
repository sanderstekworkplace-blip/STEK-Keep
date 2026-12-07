import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'studio.dart';
import 'android_sync.dart' as background;
import 'appearance.dart';
import 'vault.dart';
import 'navigation.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'lab.dart';
import 'keyboard_shortcuts.dart';

@pragma('vm:entry-point')
Future<void> keepBackgroundSync() => background.keepBackgroundSync();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kDebugMode) {
    final present = FlutterError.onError;
    FlutterError.onError = (details) {
      recordLabError(details.exception);
      present?.call(details);
    };
  }
  if (Platform.isWindows) {
    // On 3.0.6 the first HTTPS turn stalled a frame while Dart enumerated the
    // Windows root stores. Warm the same context before the first room frame.
    SecurityContext.defaultContext;
  }
  await background.waitForAndroidSync();
  keepNavigation.start();
  runApp(const KeepApp());
}

class KeepApp extends StatefulWidget {
  const KeepApp({super.key});
  @override
  State<KeepApp> createState() => _KeepAppState();
}

class _KeepAppState extends State<KeepApp> {
  // First-frame default must agree with the room's inherited palette. An
  // intermediate legacy theme followed by an animated preference update caused
  // the startup flash fixed in 04964a0. A saved explicit choice still wins once
  // read; don't persist this fallback as if the owner had picked it.
  KeepPalette palette = KeepPalette.keep;
  void changePalette(KeepPalette next) {
    if (next != palette) setState(() => palette = next);
  }

  static Future<Vault> openVault() async {
    try {
      return await Vault.active();
    } catch (error) {
      if (kDebugMode) recordLabError(error);
      rethrow;
    }
  }

  Future<Vault> opened = openVault();
  // Changing the active profile recreates the room. Its departing session still
  // owns its database handle until drafts, sync and in-flight requests settle.
  // Closing it during the widget swap races those writers.
  Future<void> switchVault(Vault next, Future<void> settled) async {
    final previous = await opened;
    if (mounted) {
      setState(() {
        opened = Future.value(next);
      });
    }
    try {
      await settled;
    } finally {
      await previous.close();
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Keep',
    navigatorObservers: [keepNavigation],
    builder: (_, child) => CallbackShortcuts(
      bindings: {
        KeepShortcut.back.binding: () {
          keepNavigation.navigator?.maybePop();
        },
      },
      child: child!,
    ),
    debugShowCheckedModeBanner: false,
    theme: keepTheme(palette),
    themeAnimationStyle: AnimationStyle.noAnimation,
    home: FutureBuilder(
      future: opened,
      builder: (context, s) => switch (s) {
        AsyncSnapshot(:final error?) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SelectableText('Could not open this vault. $error'),
                actionButton(
                  'Try again',
                  () => setState(() {
                    opened = openVault();
                  }),
                ),
              ],
            ),
          ),
        ),
        AsyncSnapshot(:final data?) => KeepStudio(
          data,
          switchVault,
          changePalette,
          key: ValueKey(data.profile),
        ),
        _ => const Scaffold(body: Center(child: CircularProgressIndicator())),
      },
    ),
  );
}

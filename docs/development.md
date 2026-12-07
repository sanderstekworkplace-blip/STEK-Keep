# Development and builds

Keep uses Flutter and Dart for the shared Windows x64 and Android ARM64 application. The checked-in [manifest](../pubspec.yaml), [lockfile](../pubspec.lock) and target build files specify the dependencies.

## Prerequisites

For an independent Ubuntu build, use the [Ubuntu 24.04 Wayland instructions](ubuntu-wayland.md). The PowerShell and signing steps below cover the Windows and Android release targets.

- Windows with PowerShell 7, Git, CMake and Ninja.
- Flutter stable with a Dart SDK compatible with pubspec.yaml. The current development baseline uses Flutter 3.50.1 and Dart 3.14.0.
- Windows target: Visual Studio with Desktop development with C++, Windows SDK and MinGW-w64 x64 GCC for the libsodium native library.
- Android target: Java 17 or a compatible SDK, Android SDK, platform tools and NDK 28.2.13676358. Set ANDROID_HOME to your SDK directory.
- Put flutter, dart and the relevant build tools on PATH. Set KEEP_MINGW_GCC to the desired cross-compiler executable if the default x86_64-w64-mingw32-gcc is unavailable.

## Build and run

From the repository root:

```powershell
flutter doctor
flutter pub get --enforce-lockfile
./migration/Build-Native.ps1 -Platform Windows
flutter build windows --debug --no-pub
```

For Android, use the following commands with a USB-connected device and USB debugging enabled:

```powershell
./migration/Build-Native.ps1 -Platform Android
flutter build apk --debug --split-per-abi --target-platform android-arm64 --no-pub
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk
```

CMake fetches libsodium 1.0.22 from its pinned upstream archive and checks the digest. The debug apps use separate local data and credential namespaces. Keep the debug installation distinct from your personal vault.

Run static analysis and tests:

```powershell
flutter analyze --no-pub
flutter test --no-pub
```

To check Unsay after a composer or vault change, run `flutter test --no-pub test/vault_test.dart --plain-name unsay`. This exercises a successful withdrawal and a rejected one. In the latter case, closing and reopening the Figure must preserve both the original message and the edit that was waiting to be saved.

The [CodeQL workflow](../.github/workflows/codeql.yml) traces the Windows x64 debug build for C/C++ and the Android ARM64 debug build for Java/Kotlin. It runs on pull requests to main, pushes to main and a weekly schedule. Use Flutter analysis and tests for the shared Dart application.

## Development kit

Use the running debug app to verify actual behavior. From the repository root:

```powershell
./Keep-Dev.ps1 help
./Keep-Dev.ps1 Windows launch
./Keep-Dev.ps1 Windows inspect
```

Choose Android to operate an attached Android debug installation. Inspect again after changing screens or opening dialogs. The inspection returns live controls, allowed actions and a view token for -At. The kit uses normal UI operations.

## Release packaging

The [official release script](../Release.ps1) builds both targets and produces a signed Windows ZIP, detached CMS signature, public certificate, signed APK and hash receipt. It requires SandersTek's publisher credentials. The corresponding [Windows installer](../Install-Windows.ps1) verifies the official publisher signature. The README’s one-line install runs that file from `main`, and it fetches the ZIP, signature and receipt from the release. Attach a copy to each release for people who install from downloaded files. The [Ubuntu installer](../Install-Ubuntu.sh) works the same way and expects `Keep-<stage>-<version>-Ubuntu-amd64.deb` with its `.sha256` on the release.

Independent builders can use flutter build windows --release and build the Android application with their own signing credentials. KEEP_UNSIGNED_RELEASE=1 permits an unsigned Android release build for independent testing/signing. Independently signing an Android APK will not upgrade a package signed by SandersTek. Do not replace an existing installation unless you have a verified portable backup and compatible signing identity.

The official version and build counter are declared in [PRODUCT-VERSION.md](../PRODUCT-VERSION.md) and [pubspec.yaml](../pubspec.yaml). SDKs and dependencies may evolve; qualify changes with actual target builds.

GitHub is Keep’s only official channel. The README says [why Keep is in no app store](../README.md#why-keep-isnt-in-an-app-store). Each installer names this repository in one line, `$releases` in Install-Windows.ps1 and `releases` in Install-Ubuntu.sh, and fetches from `<releases>/latest/download/<file>` and `<releases>/download/v<version>/<file>`. To publish from another host, serve the release files at those two paths, change that line, and update the pasted commands in the README, the [Ubuntu guide](ubuntu-wayland.md) and the release notes. How far trust travels with the files differs by platform.

| Platform | What the install trusts | Depends on the host |
| --- | --- | --- |
| Windows | The ZIP’s detached signature, checked against the publisher certificate pinned in the installer | Only for the installer script, which the pasted line fetches from the host |
| Android | The APK’s own signature | No |
| Ubuntu | A checksum fetched from the same place as the unsigned package | Yes |

RC is the released stage. Each RC goes on GitHub as a full release, and the newest is marked Latest. That puts it in the repository sidebar and keeps the README’s **Download** link, which points to `/releases/latest`, on the current build. A release flagged Pre-release gets neither.

## Agent navigation

Keep exposes named destinations in both release and debug; only debug exposes live control inspection and field input. Run ./Keep-UI.ps1 -Lab list to discover destinations on Windows, or add -Platform Android for the phone. See [navigation](../lib/navigation.dart).

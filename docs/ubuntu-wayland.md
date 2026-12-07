# Build Keep RC 1.0.4 on Ubuntu Wayland

SandersTek will help you get from this checkout to a running Keep bundle. You handle installation, updates and any package you distribute. Official signed downloads cover Windows and Android.

## Install the toolchain

Use Ubuntu 24.04 LTS on x86-64. Build as your regular user. These commands need network access to Ubuntu, Flutter, pub.dev and the pinned native dependencies.

```sh
sudo apt update
sudo apt install build-essential clang cmake ninja-build pkg-config git curl \
  ca-certificates unzip xz-utils zip libgtk-3-dev liblzma-dev libssl-dev \
  libsecret-1-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev \
  gnome-keyring gstreamer1.0-plugins-good
```

Use the Linux SDK for Flutter **3.50.1**, which includes Dart **3.14.0**. If you already have it, put its `bin` on your path and skip the download. Otherwise, from an empty directory you own:

```sh
curl -fLO https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.50.1-stable.tar.xz
echo '4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678  flutter_linux_3.50.1-stable.tar.xz' | sha256sum --check
tar -xf flutter_linux_3.50.1-stable.tar.xz
export PATH="$PWD/flutter/bin:$PATH"
flutter --version
```

## Build and launch

The Ubuntu source tag adds a GTK runner to RC 1.0.4, build 2066. The original `v1.0.4` tag identifies the signed Windows and Android downloads.

```sh
git clone --depth 1 --branch v1.0.4-ubuntu https://github.com/sanderstekworkplace-blip/STEK-Keep.git
cd STEK-Keep
flutter pub get --enforce-lockfile
flutter build linux --release --no-pub
GDK_BACKEND=wayland ./build/linux/x64/release/bundle/keep
```

Launch from a terminal inside your logged-in Wayland desktop. Keep uses your session's Secret Service keyring to reopen the encrypted vault. On Ubuntu GNOME, unlock your login keyring if prompted. If GTK says it cannot open a display, check `echo "$WAYLAND_DISPLAY"` in that terminal.

To move your build, copy the entire `build/linux/x64/release/bundle/` directory. The executable needs its sibling `lib/` and `data/` directories. The build fetches the pinned libsodium source and bundles Keep's device-key library there.

## What we checked

On Ubuntu 24.04 x86-64 under WSL2, we built the release bundle and launched it on a headless Weston 13 Wayland compositor with X11 disabled. We created and saved a fictional Figure through the UI, restarted Keep and the keyring in a fresh desktop session, and reopened the same Figure from the encrypted vault. A separate check used the bundled device-key library to wrap and recover a shared secret.

This covers building, starting Keep and reopening local data. The stock Ubuntu GNOME desktop, live providers, audio and device sync were outside this check. The system text-to-speech plugin has no Linux backend.

## Build help

Post the source tag, your Ubuntu version from `/etc/os-release`, `uname -m`, `flutter --version`, the command that failed and its first useful error in [Discussions](https://github.com/sanderstekworkplace-blip/STEK-Keep/discussions). Leave out credentials, prompts and vault contents. Requests for a .deb, Snap, AppImage or support for another distro go to whoever wants to maintain one.

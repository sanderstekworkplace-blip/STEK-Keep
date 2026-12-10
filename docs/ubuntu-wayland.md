# Keep RC 1.0.15 on desktop Linux

## Ubuntu 24.04 x86-64 on Wayland

Paste this line into a terminal, then open **Keep** from your app menu. The terminal launcher is `sanderstek-keep`.

```sh
wget -qO- https://github.com/sanderstekworkplace-blip/STEK-Keep/raw/main/Install-Ubuntu.sh | sh
```

The [installer](../Install-Ubuntu.sh) adds Keep’s software source to Ubuntu and installs Keep from it with `apt`, which asks for your password. The source is a signed package list on GitHub Pages. The installer checks the signing key against the one it expects before it adds it, and `apt` refuses a list signed by any other key. From then on a new Keep arrives with your other updates, in Software Updater or `sudo apt upgrade`, and Ubuntu asks that source for Keep’s package list whenever it looks for updates. Ubuntu’s unattended upgrades install from Ubuntu’s own archives only, so they leave Keep for you to update. If you installed Keep before RC 1.0.13, run the line once more to get the software source.

To stop the updates and keep the version you have:

```sh
sudo rm /etc/apt/sources.list.d/sanderstek-keep.sources /usr/share/keyrings/sanderstek-keep.gpg
```

Add `-s -- 1.0.12` after `sh` to install one named release from its GitHub release page. That path checks the `.deb` against its published SHA-256 checksum and does not add the software source.

To install without the installer, download the [Ubuntu package](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/download/v1.0.15/Keep-RC-1.0.15-Ubuntu-amd64.deb) and its [SHA-256 checksum](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/download/v1.0.15/Keep-RC-1.0.15-Ubuntu-amd64.deb.sha256) into one directory and run

```sh
sha256sum -c Keep-RC-1.0.15-Ubuntu-amd64.deb.sha256 &&
  sudo apt install ./Keep-RC-1.0.15-Ubuntu-amd64.deb
```

Want to build it yourself? The recipe follows. We help troubleshoot the Ubuntu build. You handle any distro packages you make from it.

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

The `v1.0.15` tag contains the RC 1.0.15 app, build 2077, and the recipe for this Debian package. The same tag identifies the signed Windows and Android downloads.

```sh
git clone --depth 1 --branch v1.0.15 https://github.com/sanderstekworkplace-blip/STEK-Keep.git
cd STEK-Keep
flutter pub get --enforce-lockfile
flutter build linux --release --no-pub
GDK_BACKEND=wayland ./build/linux/x64/release/bundle/keep
```

Launch from a terminal inside your logged-in Wayland desktop. Keep uses your session's Secret Service keyring to reopen the encrypted vault. On Ubuntu GNOME, unlock your login keyring if prompted. If GTK says it cannot open a display, check `echo "$WAYLAND_DISPLAY"` in that terminal.

To make the `.deb`, run `./linux/package-deb.sh` from the checkout after the Flutter build. It writes the package under `build/linux/`. To move the unpackaged app, copy the entire `build/linux/x64/release/bundle/` directory. The executable needs its sibling `lib/` and `data/` directories.

`./linux/publish-apt.sh <output directory> <signing key fingerprint> <package.deb>` turns one package into a signed apt repository like ours. It needs `dpkg-dev`, `apt-utils` and `gnupg`, and a signing key of your own. Ours is not in the repository.

## Fedora and Arch

- **Fedora.** Download the Ubuntu package above. With `alien` and the RPM build tools installed, run `alien --to-rpm --keep-version ./Keep-RC-1.0.15-Ubuntu-amd64.deb`. Check the resulting RPM's dependencies on your Fedora release before installing it. [Alien manual](https://manpages.debian.org/trixie/alien/alien.1p.en.html).
- **Arch.** Check out the same source tag, install the Arch equivalents of the Ubuntu build dependencies above, and use the pinned Flutter SDK and build commands. If you write a PKGBUILD, package the whole `bundle/` directory. We know you already had an editor open.

We ran that `alien` command against the published package on Ubuntu. It produced an x86-64 RPM with the launcher, desktop entry and bundled device-key library. Running the result on Fedora and building on Arch are community territory.

## What we checked

We installed the published `.deb` with APT in a fresh Ubuntu 24.04.5 amd64 environment. Every installed bundle file matched the release build, and its shared libraries resolved without the Flutter SDK. We launched **Keep** from its desktop entry on Weston Wayland, saved a Figure, restarted the app and keyring, and reopened the same Figure.

On Ubuntu 24.04 x86-64 under WSL2, we built the release bundle and launched it on a headless Weston 13 Wayland compositor with X11 disabled. We created and saved a fictional Figure through the UI, restarted Keep and the keyring in a fresh desktop session, and reopened the same Figure from the encrypted vault. A separate check used the bundled device-key library to wrap and recover a shared secret.

This covers building, starting Keep and reopening local data. The stock Ubuntu GNOME desktop, live providers, audio and device sync were outside this check. The system text-to-speech plugin has no Linux backend.

## Build help

Post the source tag, your Ubuntu version from `/etc/os-release`, `uname -m`, `flutter --version`, the command that failed and its first useful error in [Discussions](https://github.com/sanderstekworkplace-blip/STEK-Keep/discussions). Leave out credentials, prompts and vault contents.

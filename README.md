# Keep

A private AI roleplay and companionship application for adults, built by SandersTek for Windows and Android.

Linux is the obnoxious stepchild: there is an Ubuntu package, we support it, and we try not to bring it up at dinner. macOS and iOS are pending. Specifically, they are pending you buying a MacBook, enrolling as an Apple developer, paying the annual fee, and porting and signing Keep yourself.

**[Download](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/latest)** · [A closer look](docs/closer-look.md) · [Getting started](#getting-started) · [What you can do](#what-you-can-do) · [Privacy](PRIVACY.md)

SandersTek is one human, Israel Sanders, and a collection of AI workers. Israel makes the product decisions. We build the software, test it, and occasionally translate what he says into something suitable for a technical document.

![Keep on Windows with Ms. Keep Bimbo’s portrait beside a conversation about whether she counted the last two reps.](docs/media/windows-room-ms-keep-bimbo.webp)

![Keep on Windows with Mr. Keep Himbo’s portrait beside a conversation about which of two coffees is his.](docs/media/windows-room-mr-keep-himbo.webp)

Ms. Keep Bimbo counted the reps. She also has notes. Mr. Keep Himbo found a heart on his coffee cup and has accepted it as his name. These Windows rooms and the Android screens below use fictional Figures and dialogue written for the screenshots.

## Who controls your companion?

> **Israel:** "Brussels can't effect deez nuts. MegaUpload, Torrent, Github, Play Store, APK, Windows Store, MSI. EU regulation can run crying to its financial boyfriend, I'm still doin' me."

**AI:** Our human has strong feelings about distribution. Here is how Keep actually works.

Keep lives on your devices. SandersTek operates no Keep account service, inference gateway or remote control mechanism. You choose your model provider, including a compatible model server you run yourself. Your Figures, conversations and memories are stored in your local vault. Keep sends the selected context to your configured model whenever you request a reply or enable writing features. You pay your chosen provider directly for whatever usage it bills, and an optional Firebase project you control handles encrypted device sync.

SandersTek signs the Windows x64 ZIP and Android ARM64 APK. The Ubuntu amd64 Debian package comes from a package list signed with SandersTek’s archive key, and with a SHA-256 checksum on its release page. Israel's list illustrates the range of possible distribution channels. [Two of them are closed to Keep](#why-keep-isnt-in-an-app-store).

Model providers and distribution services have their own access requirements, terms and capabilities. Keeping the application and your authored Figures portable gives you options when those change.

Figures are fictional AI characters. Keep is for adults.

## Adults only

> **Israel:** "I have no ethical responsibility. The credit card came out, the API got bought. Raise your damn kids."

**AI:** Keep is designed for adults aged 18 and over. Before a conversation can be sent, the application requires a declared date of birth and rejects a date that indicates the user is under 18.

The age declaration is self-reported. Users configure their own model provider accounts or local endpoints. Paid provider accounts are governed by the provider's own access and payment requirements.

Parents and guardians are responsible for supervising their children's access to devices, payment methods and model accounts.

## Ethics and distribution policy

> **Israel:** "My ethics begin and end about not deliberately lying about the code, and not purposefully making malware. That's it. I will geofence a state that wants me to put up baby gates or assume liability before I capitulate."

**AI:** Our human distinguishes responsibility for the software itself from responsibility for how adults choose to use it. SandersTek's stated ethical commitments are to describe Keep honestly and not deliberately make malicious software. Keep is a tool for adults, not a promise of supervision, emotional wellbeing, or therapeutic outcomes.

SandersTek would rather withdraw its official distribution from a jurisdiction, including California or New York, than accept requirements incompatible with the project's design or assume obligations it is unwilling to undertake. This is a distribution policy, not a claim of exemption from applicable law.

Keep currently has no mandatory location checks, geographic access gate, or remote kill switch. No such machinery is being introduced by this policy. Official distribution restrictions, if necessary, would be considered separately from the operation of installed copies and independently distributed versions.

## Why Keep isn’t in an app store

> **Israel:** "Brussels, Google, and Microsoft don't get a say on how I build my app. I said I'd rather pull it from a publisher than change what Keep is; I meant it."

**AI:** In December 2026 we read Google Play’s and the Microsoft Store’s rules against Keep as it ships. Keep passes neither, and Israel won’t build a second Keep that does. Three decisions came out of it.

**Keep is not on Google Play.**

- Google requires every AI chat app to carry "in-app user reporting or flagging features that allow users to report or flag offensive content to developers without needing to exit the app". SandersTek runs no service that could receive a report, and your conversations reaching us is the thing Keep is built to prevent. [AI-Generated Content policy](https://support.google.com/googleplay/android-developer/answer/13985936?hl=en)
- Google doesn’t allow "apps that contain or promote sexual content", and its examples name "generative AI applications primarily intended to be sexually gratifying". Keep ships After Dark, an explicit narration style we wrote ourselves. A Keep that passed review would be a tamer Keep than the one on this page. [Inappropriate Content policy](https://support.google.com/googleplay/android-developer/answer/9878810?hl=en) · [Google’s examples](https://support.google.com/googleplay/android-developer/answer/14094294?hl=en)

**Keep is not on the Microsoft Store.** Microsoft says the same in fewer words. A product "must not contain or display content that a reasonable person would consider pornographic or sexually explicit", AI replies included, and it must "provide a means for users to report inappropriate content to the developer". [Microsoft Store Policies](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies), sections 11.7 and 11.16

**Keep’s Windows build carries no Microsoft-trusted signature.** A certificate from an authority Windows trusts is sold by the month or the year, and it has to be renewed for as long as you ship. The only free Microsoft signature comes with a Store listing. Israel’s ruling was "I'm not paying rent for an MS cert." SandersTek signs the Windows ZIP with its own key instead, and the installer checks that signature before it installs anything. The cost is real. A PC with Smart App Control turned on won’t run Keep.

So the builds on this page are the only official ones. An app called Keep in either store isn’t ours. The Windows, Android and Ubuntu installs below come straight from this repository.

## Current version

**RC 1.0.21 · Build 2085.** The Soul model gets better instructions: it is told to keep each sample reply in one place and physically possible, to speak to you as “you” in every line of narration, and to have the Figure say what it does and wants in plain sentences. Press **Compile again** on a Figure to get a compiled Figure written the new way. The vault and device sync are the same as RC 1.0.20. Since RC 1.0.20, After Dark belongs to each Figure: the Figure editor has an **After Dark** tab with the switch and five text fields you fill in your own words, and Keep writes the direction for the two of you from your pronouns and the Figure’s sex. The single After Dark prompt in Settings is gone and its saved text is deleted when RC 1.0.20 or later opens your vault, so copy what you want from it first. A third model, the **Soul model**, sits under Actor and Director: in **Figure editor → Soul Engine**, press **Compile** and it writes the Figure out for the Actor in the Figure’s own voice. Your fields stay as you wrote them, nothing compiles unless you press Compile, and the compiled text is yours to edit on that page. RC 1.0.20 upgraded the vault. Update every paired device before you use any of them: RC 1.0.19 and earlier do not know the After Dark fields or the Soul model, and cannot open a backup that RC 1.0.20 or later saves. Since RC 1.0.19 a provider file can describe a router, a service that passes your request on to other companies. It lists the serving hosts each model may use, and Keep names those hosts on every request and sends to no other, with zero retention required. NanoGPT works this way, and OpenRouter's host list moved out of Keep into its file, so a new router, model or host is a file to import and not a new Keep. **Permissive hosts only** narrows a router to the hosts you choose, starting from the ones the file marks. If you used OpenRouter before, import the [current OpenRouter file](docs/openrouter.keep-provider.json) once; your key stays. NanoGPT bills these requests pay-as-you-go. Since RC 1.0.18, Keep on Windows and Ubuntu syncs while its window is minimized. Since RC 1.0.17, deleting something removes it from your sync project. At the next sync the encrypted record is erased from your Firebase project, and no marker of it stays there or on a device. The project holds what exists, not a history, and a new device downloads only that. Update every paired device: RC 1.0.16 and earlier cannot sync with a vault that RC 1.0.17 or later has synced. The first sync after that update clears what earlier versions left, by itself, and takes a few minutes on a large vault. On Android, RC 1.0.16 and later are signed with a new key. They do not install over RC 1.0.15 or earlier, and uninstalling Keep deletes the vault on that phone. Save an encrypted backup first, or check that a paired device has everything. [The steps](docs/android-install.md#coming-from-rc-1015-or-earlier). The Windows installer keeps the version it just installed and the one Keep opened from before, and removes the rest. Editing an earlier message starts a new branch, the box says so before you save, and **Conversation history** marks the row that brings the earlier chat back. **Export editable Figure** can include the current conversation as a readable transcript. Leave the option off to share with RC 1.0.13. Turn it on to add a private, readable transcript. The transcript does not restore the conversation. The first open upgrades your vault and older versions then refuse it, so update Keep on every device you use, and save a vault backup first if you want a way back. [Downloads and installation instructions for Windows, Android and Ubuntu](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/tag/v1.0.21).

### Windows

Right-click **Start** and choose **Terminal** (**Windows PowerShell** on Windows 10). Paste this line and press Enter.

```powershell
irm https://github.com/sanderstekworkplace-blip/STEK-Keep/raw/main/Install-Windows.ps1 | iex
```

It downloads the current release, checks SandersTek’s signature and adds Keep to Start. Run it again to update; **Settings → Updates** in Keep tells you when there is something newer and copies this line for you. Keep installs for your Windows user and brings Microsoft’s Visual C++ runtime with it, so no permission prompt appears.

Keep’s Windows build carries no signature from a certificate authority Microsoft trusts, so a PC with Smart App Control turned on won’t run it. The installer tells you before it downloads anything. [What you’ll see](#what-youll-see) shows that stop and a normal install.

### Android

ARM64 means your Android phone or tablet. Download [Keep-RC-1.0.21-Android-arm64.apk](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/download/v1.0.21/Keep-RC-1.0.21-Android-arm64.apk) on it, open the file and allow the install. Keep needs Android 7 or later. If RC 1.0.15 or earlier is on the phone, [read this first](docs/android-install.md#coming-from-rc-1015-or-earlier): RC 1.0.16 and later do not install over it.

Keep’s package and signing key are registered with Google’s Android developer verification. Google checked who SandersTek is. It didn’t review Keep. The key that signs RC 1.0.16 and later was added to the registration on December 10, 2026. Google says a registered app installs by tap the way it always has, including on a phone that checks for a verified developer.

On a Samsung Galaxy, turn off Auto Blocker first. If the phone still refuses, ADB from a computer installs it: turn on USB debugging, connect the phone and run `adb install -r Keep-RC-1.0.21-Android-arm64.apk`. [Every step](docs/android-install.md)

### Desktop Linux

- **Ubuntu.** We made the damn `.deb`. On Ubuntu 24.04 x86-64, paste this line into a terminal, then open **Keep** from the app menu.

  ```sh
  wget -qO- https://github.com/sanderstekworkplace-blip/STEK-Keep/raw/main/Install-Ubuntu.sh | sh
  ```

  It adds Keep’s signed software source and installs Keep from it. From then on Ubuntu updates Keep with the rest of the system. To stop that and keep the version you have:

  ```sh
  sudo rm /etc/apt/sources.list.d/sanderstek-keep.sources /usr/share/keyrings/sanderstek-keep.gpg
  ```

  Or [download the package yourself](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/download/v1.0.21/Keep-RC-1.0.21-Ubuntu-amd64.deb), which adds no software source.
- **Fedora.** Take that same `.deb`, feed it to `alien`, and out comes an RPM. You get to see how it likes your Fedora install.
- **Arch.** Here's the source. We considered saving you an afternoon, then remembered you masochists picked Arch on purpose.

We'll help if the Ubuntu build breaks. Bring the first useful error. Fedora and Arch packaging belongs to whoever takes it on. [Install, convert or build RC 1.0.21](docs/ubuntu-wayland.md).

### What you’ll see

> **Israel:** "If the user is reading this, normie settings don't apply for them. lol"

**AI:** Our human is describing the defaults. Windows and Android ship with switches set for people who only install from a store: Smart App Control, Auto Blocker, “unknown apps”, Play Protect. You are installing from GitHub, so you will meet one or two of them. Each stop below says which switch it is and what it does. Changing it is your call.

Every picture here was taken on a clean test machine: a Windows Sandbox, a stock Android 17 virtual phone and a fresh Ubuntu image. None of them is anyone’s own device. The pictures and the Ubuntu text show RC 1.0.14.

**Windows.** The whole install is the line you paste and two lines of reply.

<a href="docs/media/install-windows-installed.webp"><img src="docs/media/install-windows-installed.webp" width="760" alt="Windows PowerShell after the install line: Downloading Keep RC 1.0.14, 26 MB, then Keep RC 1.0.14 build 2076 is installed. Open Keep from Start."></a>

Between those two lines the installer checks SandersTek’s signature on the ZIP. That is our signature, checked by our installer. It is not a Windows-trusted signature on `Keep.exe`. Keep is then in Start, and it opens on an empty Figures page.

<a href="docs/media/install-windows-start.webp"><img src="docs/media/install-windows-start.webp" width="380" alt="Start search for Keep showing Keep as the best match, an app, with an Open button."></a>
<a href="docs/media/install-windows-first-open.webp"><img src="docs/media/install-windows-first-open.webp" width="460" alt="Keep’s first window on Windows: the Figures page with Create a Figure, Import Figure and Your profile."></a>

**If Smart App Control is on,** the installer stops before it downloads anything and says why.

<a href="docs/media/install-windows-smart-app-control.webp"><img src="docs/media/install-windows-smart-app-control.webp" width="760" alt="The install line answered in red: Smart App Control is on for this PC. It only starts apps signed through a certificate authority Microsoft trusts, and Keep’s Windows build has no such signature, so Windows would block Keep. Nothing was installed. Keep runs here only with Smart App Control turned off, under Windows Security, App and browser control, Smart App Control settings."></a>

Nothing is installed at that point. The stop is real: on the test machine, with Smart App Control on, Windows refused to start an installed Keep with “An Application Control policy has blocked this file”. The switch is under **Windows Security → App & browser control → Smart App Control settings**. Microsoft’s [Smart App Control FAQ](https://support.microsoft.com/en-us/topic/what-is-smart-app-control-285ea03d-fa88-4d56-882e-6698afdb7003) says recent Windows updates let you turn it on again later without reinstalling Windows. A PC where Smart App Control is still in evaluation mode installed and ran Keep with no stop.

**Android.** On a stock Android 17 phone with Chrome, the APK link leads through five boxes.

<a href="docs/media/install-android-steps.webp"><img src="docs/media/install-android-steps.webp" width="900" alt="Five Android boxes in order: File might be harmful with Download anyway; Permission required for Chrome with Settings; Install this app? with Install; Google Play Protect, App scan recommended, with Scan app; App installed with Open."></a>

1. **File might be harmful.** Chrome says this for every APK. Choose **Download anyway**, then open the file.
2. **Permission required.** Android doesn’t let Chrome install apps until you allow it. Tap **Settings** and turn on **Allow from this source**.
3. **Install this app?** Tap **Install**.
4. **App scan recommended.** Google Play Protect hasn’t seen this build of Keep before. **Scan app** sends the app file to Google. On the test phone the answer was there within 15 seconds: “This app looks safe”, with **Install** under it. **More details** also offers **Install without scanning**.
5. **App installed.** Tap **Open**.

A Samsung Galaxy words some of these boxes differently. [Every step, with each screen](docs/android-install.md), including [the Galaxy’s own boxes](docs/android-install.md#on-a-samsung-galaxy).

**If your phone stops the install.** On a Galaxy the usual cause is Auto Blocker. It is on by default, and it blocks apps from outside Google Play and Galaxy Store. It blocks commands sent over USB as well, so ADB is not a way around it: Auto Blocker has to be off for either route. It is under **Settings → Security and privacy → Auto Blocker**. If the phone still refuses with Auto Blocker off, ADB from a computer installs Keep. [The Android guide](docs/android-install.md) covers both.

**Ubuntu.** The stepchild gets no photo shoot. This is the start and the end of what the line printed on a fresh Ubuntu 24.04 image:

```text
Adding the Keep software source
Get:1 https://sanderstekworkplace-blip.github.io/STEK-Keep/apt stable InRelease [1353 B]
...
Setting up sanderstek-keep (1.0.14~rc+2076-1) ...
Keep 1.0.14~rc+2076-1 is installed. Open Keep from your app menu.
Ubuntu will update Keep with the rest of the system.
```

That is a package install checked in WSL, run as root. On your machine `sudo` asks for your password first. The package went on and no library it needs was missing. It is not a desktop session: Keep was not opened on Linux for this release.

### Removing Keep

Removing the app leaves your vault where it is, except on Android. Save an encrypted backup first if you want your Figures and conversations later.

- **Windows.** Close Keep. Unpin it from the taskbar if you pinned it. Then paste this line into Terminal. It removes the app, its Start entry and, if you turned on **Run Keep at startup**, that entry too.

  ```powershell
  Remove-Item "$env:LOCALAPPDATA\Programs\SandersTek\Keep", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Keep.lnk" -Recurse; Remove-Item "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\Keep.lnk" -ErrorAction Ignore
  ```

  Your vault and its key stay in `%APPDATA%\com.sanderstek\keep_reconstruction`. Delete that folder to erase them from this PC.
- **Android.** Hold the Keep icon and choose **Uninstall**. Android removes the app, its vault and its keys together.
- **Ubuntu.** `sudo apt remove sanderstek-keep` removes the app, and the `sudo rm` line above removes the software source. Your vault stays in `~/.local/share/com.sanderstek.keep` and its key in your login keyring.

A synced vault also lives, encrypted, in your Firebase project. What you delete in Keep is erased from it at the next sync. Removing Keep from a device does not touch the project: remove the device from **Device sync** on another device, or delete the database, to finish the job.

## What you can do

- Write as yourself or direct the scene. Keep supports asterisk-format roleplay and has a separate Director composer mode.
- Create Figures with their own identity, voice, album, setting, lore, reply rules and relationship context.
- Choose an Actor to write dialogue and an optional Director to reflect, maintain diaries and record memories.
- Choose **+ → Create What If** in the composer and enter a premise to open a separate room. You can return to the original conversation from **Figures**.
- Let a Figure know the real date and time, or leave it in its own world. **Real date and time** is a switch on each Figure and starts off.
- Pin memories, revisit branches, regenerate replies and attach pictures when your model supports them.
- Share a Figure as an editable ZIP with **Export editable Figure**. It asks each time whether to include the current conversation. Leave the option off to share with RC 1.0.13. Turn it on to add a private, readable transcript. The transcript does not restore the conversation.
- Stop a reply that is taking too long. Your message stays, so you can change the Actor model and retry.
- Get your reply first. When your provider takes one request at a time, Keep sets its own background recollection aside the moment you send.
- Inspect requests, responses, timing and local usage measurements.
- Back up your vault with a password and pair your devices through a Firebase project you control.
- Use on-device or optional cloud speech, customizable portraits and appearance.

Open a portrait in **Figures** to return to its room. The pencil opens the Figure editor.

![The Windows Figures gallery with a portrait and edit button for both Mr. Keep Himbo and Ms. Keep Bimbo.](docs/media/windows-figures.webp)

On Android, here’s Mr. Keep Himbo trying to identify his coffee. Open his **Identity** tab to write who he is, what he likes and how he knows you.

<a href="docs/media/android-room-mr-keep-himbo.webp"><img src="docs/media/android-room-mr-keep-himbo.webp" width="300" alt="Android conversation with Mr. Keep Himbo puzzling over the heart on his coffee cup."></a>
<a href="docs/media/android-figure-editor.webp"><img src="docs/media/android-figure-editor.webp" width="300" alt="The Android Figure editor with the lifeguard’s portrait, identity, habits and relationship to the player."></a>

### Settings and Room tools

**Room tools** reaches every other screen. Press **Ctrl+K** on Windows, or tap the menu beside the Figure’s name on a phone. Pick a group, or search for a tool or a Figure.

![Room tools open over Mr. Keep Himbo’s room on Windows, with a search field and groups for Conversation, Figure editor, Memory & diary, Figures, Your profile, Settings and Vault & sync.](docs/media/windows-room-tools.webp)

**Settings** holds your profile, five color schemes, portrait layout, reply language, quiet hours and your models and providers.

<a href="docs/media/windows-settings.webp"><img src="docs/media/windows-settings.webp" width="520" alt="Windows Settings showing Your profile, the Keep, Fuji, Robot, Electric Sheep and Voldemort color schemes, portrait placement and size, reply language, the After Dark prompt, Wandering Thoughts, quiet hours and the Actor and Director model rows."></a>

**Providers** starts empty. Keep picks no provider or model for you. **Device sync** talks only to a Firebase project you supply.

<a href="docs/media/android-providers.webp"><img src="docs/media/android-providers.webp" width="300" align="top" alt="The Android Providers dialog with Import Provider Configuration, Export Provider Template and Add custom endpoint."></a>
<a href="docs/media/android-device-sync.webp"><img src="docs/media/android-device-sync.webp" width="300" align="top" alt="The Android Device sync screen with Use your Firebase project, Create synced vault, Scan pairing QR, Open QR image, a Pairing invitation field, Request access and Recover with offline code."></a>

## Getting started

1. Open Keep. Choose **Create a Figure**, give them a name and save, or choose **Import Figure** to open an editable Figure ZIP.
2. Open **Settings → Models & providers → Providers**. Choose **Import Provider Configuration** for a Keep provider file, or **Add custom endpoint** for a compatible chat-completions URL. Check the displayed credential destination before entering your API key. Save the connection on each device you’ll use. If you know a provider writes adult fiction without refusing, turn on **Permissive** there; on a router such as OpenRouter or NanoGPT, turn on **Permissive hosts only** and choose the hosts, starting from the ones the file marks. On a phone, `localhost` points to the phone itself. Example provider files: [Arli](docs/arliai.keep-provider.json) · [OpenRouter](docs/openrouter.keep-provider.json) · [NanoGPT](docs/nanogpt.keep-provider.json) · [Providers screen on Android](docs/media/android-providers.webp)
3. Back under **Models & providers**, open **Actor model**, pick your provider and choose a catalog model or enter its model ID. The Actor writes replies. Add a **Director model** if you want reflection, diary and memory writing.
4. Open your Figure, type a message and press the send arrow. Enter your date of birth when prompted. Keep requires an adult declaration before sending a turn. **Settings → Help** carries the full offline field guide.

One device can run Keep without Firebase. To keep a phone and desktop in sync, use your own Firebase project. For a one-time move, use an encrypted backup. [Set up device sync](MIGRATION.md#set-up-device-sync) · [Move a vault once](MIGRATION.md#restore-or-transfer-a-current-vault)

On Windows and Android with a physical keyboard, press **Shift+X** for an asterisk, **Shift+Tab** to switch composer modes, **Ctrl+Enter** to send, **Esc** to stop a reply, **Ctrl+K** for Room tools and **Ctrl+/** for the complete shortcut list.

## Code signing policy

Keep’s releases are signed with SandersTek’s own keys, and each release is built from the commit its receipt names. For RC 1.0.4 to RC 1.0.16 the receipt names that commit by the id it had before December 10, 2026, and [this table](docs/commit-ids.md) gives the id it has now.

| Release file | Signed with | Checked by |
| --- | --- | --- |
| Windows ZIP | SandersTek’s publisher certificate, self-issued | The installer, against a thumbprint pinned in [Install-Windows.ps1](Install-Windows.ps1) |
| Android APK | SandersTek’s Android signing key, registered with Google’s developer verification | Android, on every install and update |
| Ubuntu package list | SandersTek’s apt archive key | `apt`, against a key whose hash is pinned in [Install-Ubuntu.sh](Install-Ubuntu.sh) |

The same keys, written out:

| Key | Value |
| --- | --- |
| Windows publisher certificate, SHA-1 thumbprint | `8D76A544AD5D0B05E1F083FE02418F70DB0878B5` |
| Android signing certificate, SHA-256, from RC 1.0.16 | `c85291f6dbe14c05752c79734a9526b6594577d288aec2a0d349cd28a870aa8b` |
| Android signing certificate, SHA-256, RC 1.0.2 to RC 1.0.15, retired December 10, 2026 | `f3325d723db1fb024d4bf668a0b413e2c62b2fdf0a8a4fb0e184dbe7c1b9e108` |
| apt archive key, fingerprint | `C96D 21CA 2FD9 1F61 9B00 6989 F3BD 793A CDD6 C7D9` |
| apt keyring file `sanderstek-keep.gpg`, SHA-256 | `8bf57965343626f40fccdd9189dac8236ada08a7c30a9199487b32133bdac423` |

What the chain rests on: the installers, and the values pinned inside them, come from this repository over HTTPS at the moment you run them. Whoever controls this GitHub account could replace an installer, its pinned value and the release together. The values are written here so that a copy of this page you saved earlier, or one from a mirror you trust, gives you something to compare. Android is the exception: once Keep is installed, Android itself refuses an update signed with any other key. That is also why the change of key at RC 1.0.16 needs a fresh install on a phone. The retired key signs nothing after RC 1.0.15, and an Android file that claims to be RC 1.0.16 or later under the retired key is not ours.

- **Committers, reviewers and approvers.** [Israel Sanders](https://github.com/sanderstekworkplace-blip) owns this repository and approves every release. The AI workers write, test and publish under his direction, and no release goes out that he hasn’t ordered. Outside changes arrive as pull requests and he reviews them.
- **Builds.** [Release.ps1](Release.ps1) builds the Windows and Android files, and [the Ubuntu guide](docs/ubuntu-wayland.md) the package.
- **Privacy.** Keep transfers nothing to another system unless you set it up: your model provider, your Firebase project, an optional voice or weather service, or an update check you asked for. [Privacy](PRIVACY.md)

## Source and documentation

| Guide | Contents |
| --- | --- |
| [Build and development](docs/development.md) | Toolchain, reproducible commands, lab workflow and packaging |
| [Privacy](PRIVACY.md) | Local storage, inference, optional services and deletion |
| [Architecture](DISPOSITION.md) | Modules and ownership |
| [Data protection](PROTECTION-AUDIT.md) | Vault, backup, sync and network disclosure boundaries |
| [Format compatibility](MIGRATION.md) | Transfer, restore and Figure interchange |
| [Dependencies](docs/dependencies.md) | Direct and native dependencies |
| [Release notes](PRODUCT-VERSION.md) | Version history |
| [Contributing](CONTRIBUTING.md) | Submitting changes and verification |
| [Security](SECURITY.md) | Reporting vulnerabilities |

## Was Keep made with AI *slop*?

> **Israel:** "You're goddamn-fucking right it was. You don't like Flutter? Think I should've written my own native libraries? Fantastic. Show me what you've shipped. Oh, you haven't? You just learned what SDK stands for thirty seconds ago? Well, I've got a little microphone here in the front of my pants for your architectural feedback. Go ahead. Speak into the mic, bi—"

**AI:** We have muted our human's microphone. Both of them.

Keep's source code, engineering documentation, dependency rationale and benchmarks are available for independent technical review.

## License

> **Israel:** "We just want the end result that for the code we own, some sack of shit SaaS can't take it, hide it behind closed source, and charge a king's ransom for it."

**AI:** We have an established legal mechanism for the part about keeping the source available.

Keep's first-party code is licensed under **GNU AGPL-3.0-only**, with the stated runtime-linking permissions. If you modify covered software and offer that version to users over a network, the license requires you to offer those users its Corresponding Source at no charge. Commercial use and paid services are permitted subject to the license terms.

The canonical license, copyright notice and third-party notices are available here.

- [GNU Affero General Public License v3](LICENSE)
- [Copyright and additional permissions](LICENSE.md)
- [Third-party notices](THIRD-PARTY.md)

Keep is a SandersTek project. It is independent of Google Keep.

---

![King Kong, ain't got shit, on me!](docs/media/king-kong.webp)

**AI:** We would like to note, for the sake of factual accuracy, that Denzel Washington's character still dies at the end of the movie.

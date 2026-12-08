# Install Keep on Android

Keep’s Android build is the file ending in `-Android-arm64.apk` on the [latest release](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/latest). ARM64 is the processor in Android phones and tablets, so that file is the one for your phone. Keep needs Android 7 or later.

Keep comes from this repository, not from an app store, and its APK is not registered with Google’s Android developer verification program. A phone can refuse the install for either reason. There are three ways in. Each one also updates an installed Keep in place and leaves its vault alone.

| Route | You need | Wait |
| --- | --- | --- |
| [On the phone](#on-the-phone) | The phone | None |
| [ADB](#with-adb-from-a-computer) | A computer and a USB cable | None |
| [Google’s advanced flow](#with-googles-advanced-flow) | The phone, set up once | 24 hours, once |

## Samsung Galaxy: turn off Auto Blocker first

Galaxy phones released with One UI 6.1.1 or later have Auto Blocker on by default. It blocks apps from outside Google Play and Galaxy Store, and it blocks commands sent over USB, so it stops both the tap install and ADB. Turn it off under **Settings → Security and privacy → Auto Blocker**. Updates to Keep need it off as well. [Samsung’s description of Auto Blocker](https://www.samsung.com/us/support/answer/ANS10003636/)

## On the phone

1. Open the [latest release](https://github.com/sanderstekworkplace-blip/STEK-Keep/releases/latest) in the phone’s browser and tap the file ending in `-Android-arm64.apk`.
2. Open the downloaded file. Android asks whether that browser may install unknown apps. Allow it and go back.
3. Tap **Install**, or **Update** if Keep is already there.

If the phone refuses because the developer is unverified, use one of the next two routes.

## With ADB from a computer

Google’s developer verification does not apply to ADB, and there is no waiting period.

1. Install Android’s platform-tools on the computer. On Windows, run `winget install Google.PlatformTools`. On macOS, run `brew install android-platform-tools`. On Ubuntu or Debian, run `sudo apt install adb`. Google also offers a [direct download](https://developer.android.com/tools/releases/platform-tools).
2. On the phone, open **Settings → About phone** and tap **Build number** seven times. On a Galaxy it is under **Software information**. That turns on **Developer options**.
3. Open **Settings → System → Developer options** (on a Galaxy, **Settings → Developer options**) and turn on **USB debugging**.
4. Connect the phone by USB and accept the debugging prompt that appears on the phone.
5. Download the APK to the computer, open a terminal in that folder and run the command below with the file name you downloaded.

```sh
adb install -r Keep-RC-1.0.10-Android-arm64.apk
```

`Success` means Keep is installed. You can turn **USB debugging** off again afterward.

## With Google’s advanced flow

This is Google’s one-time setup for installing apps from unverified developers by tap. It takes a day because Google makes you wait.

1. Turn on **Developer options** as in step 2 above.
2. Open **Settings → System → Developer options** and turn on **Allow apps from unverified developers**.
3. Confirm that nobody is coaching you through it, then restart the phone and unlock it when asked.
4. Come back after 24 hours and confirm with your fingerprint, face or PIN.
5. Choose **indefinitely** if you want later Keep updates to install by tap. Seven days is the other choice, and updates fail once it lapses.
6. Install the APK as described under [On the phone](#on-the-phone). Android still shows a warning. Tap **Install anyway**.

You can turn **Developer options** off again once the setting is on. If the setting is missing, Google has not delivered it to your phone yet, and ADB is the route that works. [Google’s instructions](https://support.google.com/android/answer/17588095) · [Google’s developer verification FAQ](https://developer.android.com/developer-verification/guides/faq)

## What Google is changing

As of December 2026, Google’s FAQ says the checks apply to certified Android devices on Android 8 or later, that they began on September 30, 2026 for named app stores in a few countries, and that APKs downloaded directly are not checked until a worldwide rollout in 2027. Until your phone starts enforcing them, the tap install works as it always has.

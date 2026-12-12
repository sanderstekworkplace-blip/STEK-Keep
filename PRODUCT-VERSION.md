# Keep — RC 1.0.21

## Changes

- **The Soul model gets better instructions.** What Keep tells the Soul model changed after reading compiled Figures. It is now told to keep each sample reply in one place and to follow what the two bodies can do from where the last sentence left them: two hands, clothes as they were left, a sentence to get anywhere else. It is told to speak to you as “you” in every line of narration, and to have the Figure say what it does and wants in plain sentences, without “I do this, not that” and without orders that carry a threat. The opening sentence keeps who is who the way you wrote it. A compiled Figure you already have stays as it is: press **Compile again** in **Figure editor → Soul Engine** to get one written the new way.

The vault and device sync are the same as RC 1.0.20.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.20

- **After Dark belongs to each Figure.** The Figure editor has an **After Dark** tab with the switch and five text fields: what you love about this Figure’s body, what you want the two of you to do, who runs it, kinks and dynamic, looks and dirty talk. Write them in your own words. Each Figure keeps its own answers and any field can stay empty. The single After Dark prompt in Settings is gone, and this version deletes its saved text when it opens your vault. Copy anything you want from it into a Figure’s fields before you update.

- **After Dark is written for the two of you.** Keep reads your pronouns from your profile and the Figure’s sex from its editor and writes the direction for a man with a woman, a man with a man, a woman with a woman or a woman with a man. With either one missing it names no bodies. The Figure starts it whatever you were talking about, and takes a hint when you want something else.

- **The Soul model and the Soul Engine.** A third model sits under Actor and Director in **Models & providers**, shared or per Figure. In **Figure editor → Soul Engine**, press **Compile** and the Soul model reads the Figure as you wrote it and writes it out for the Actor in the Figure’s own voice, with sample replies. The Actor then reads that text in place of your identity and voice fields. Your fields stay as you wrote them. The compiled text is yours to change: edit it on that page and press **Save edits**, and the Actor reads your version. Nothing compiles unless you press Compile; after you edit the Figure the page says the compiled text is older than your edit, and it stays in use until you compile again or remove it. **Compile again** asks first when you have edited the text. Choose **Light** when the Actor is a small local model. A compile is one request of several thousand words, so give the Soul model a large output allowance (a new selection starts at 16,000 tokens). What If rooms do not use the compiled Figure, and it is not in an exported Figure card.

- **A short list ends every Actor prompt.** How long to write, plain prose, the Figure’s own tone, and what belongs between asterisks. The Prose section remains only in What If rooms.

**The vault changes.** This version upgrades the vault when it first opens it, and a backup it saves cannot be opened by RC 1.0.19 or earlier. Update every paired device before you use any of them: RC 1.0.19 and earlier do not know the After Dark fields or the Soul model.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.19

- **A provider file can describe a router.** A router is a service that passes your request on to other companies' servers. A version 3 provider file can list, for each model, the serving hosts a request may name. Keep then names those hosts on every request and sends to no other, with no move to another host and zero retention required. A new router, a new model or a new host is a file to import, not a new Keep. **Settings → Models & providers → Providers → Export Provider Template** gives the version 3 template.

- **NanoGPT works this way.** Before this version Keep sent NanoGPT one model through one host and refused the rest. The [NanoGPT provider file](docs/nanogpt.keep-provider.json) lists 253 models, each on the hosts NanoGPT lists as zero retention for it. Import it and enter your key. A NanoGPT connection saved from an older file is refused when you send and tells you to import this one. Importing it over the old connection keeps your key.

- **OpenRouter works this way too.** Its host list was built into Keep. It is now in the [OpenRouter provider file](docs/openrouter.keep-provider.json): the same 95 models on the same hosts. An OpenRouter connection saved before this version is refused when you send and tells you to import this file. Importing it over the old connection keeps your key.

- **Permissive hosts only works on every router.** It is the switch OpenRouter already had: choose the serving hosts you trust, and Keep sends only to those hosts and lists only the models they serve. A company's regional and fast tiers come with the company.

- **A file can mark the permissive hosts.** Whoever fills in a router's file can mark the hosts they found to write adult fiction without refusing, and says on what evidence in the notes. Keep lists those hosts first and selects them when you first turn the switch on. They are a starting point. Try them and keep the ones that write for you.

- **NanoGPT bills these requests pay-as-you-go.** A request that names its hosts bypasses a NanoGPT subscription and costs that host's price plus NanoGPT's markup. If your NanoGPT account has **Enable paid models on API** off, NanoGPT refuses the request and charges nothing. NanoGPT does not say which of the named hosts answered.

- **GLM 5.3 on NanoGPT no longer goes to DeepInfra.** NanoGPT does not list that DeepInfra endpoint as zero retention. The model is sent to its other listed hosts.

- **A router lists only the models Keep can send.** Before, OpenRouter listed a model with no reviewed host and refused it when you sent.

- **What a file cannot do.** Keep refuses a router file that does not turn fallback off and require zero retention, and one that lists CoreWeave, Featherless, Parasail, AionLabs, Z.ai or a flex tier. A model the file does not list is refused before anything is sent. Keep holds no host list of its own. The file's list is the whole of where that connection can send, so import a router file only from a source you trust with where your text goes.

- **Provider files.** Version 1 and 2 files import as before. From version 2 the model list address may end with one switch such as `?detailed=true`, for a service that publishes context and image input only that way. A file may be up to 256 KiB. `routerHosts` in an older file no longer does anything.

Nothing in the vault or in sync changes. RC 1.0.17, RC 1.0.18 and RC 1.0.19 sync with each other.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.18

- **Windows and Ubuntu: Keep syncs while its window is minimized.** Before this version, a minimized Keep stopped exchanging changes with your other devices. What you wrote on the phone reached the desktop only when you brought its window back. A reply that finished after you minimized Keep stayed on the desktop until then. Now a paired desktop exchanges changes for as long as Keep is running. A change made on a phone reached a minimized Windows window in about six seconds in our test.

Keep syncs only while it is running. To have the desktop current whenever you sit down, turn on **Settings → Windows → Run Keep at startup**.

Android is unchanged. It syncs while Keep is open and now and then in the background. Nothing in the vault changes. RC 1.0.17 and RC 1.0.18 sync with each other. RC 1.0.16 and earlier cannot sync with a vault that RC 1.0.17 or later has synced.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.17

- **Deleting something removes it from your sync project.** Before this version, a synced vault kept an encrypted marker in your Firebase project for every record you had deleted, and every list of changes any device had ever published. Firebase could not read them, but they stayed and they grew. Now, when you delete or erase, Keep publishes one signed list of the records that exist, then erases the deleted record’s encrypted content, the lists that named it and everything older than the new list. No marker of the record is kept in the project or on a device. Each paired device drops the record at its next sync.

- **Your project holds what exists, not a history.** It holds one encrypted object for each record, one list of them and at most 32 later changes. A new device downloads the records that exist, eight at a time. Before, it read every change ever published, one request each, which took many minutes on a vault in long use.

- **The first sync after the update clears what earlier versions left.** It happens by itself. Keep uploads each record once more, then erases the old markers and history from your project. On a large vault this takes a few minutes. Your other devices then download the vault again at their next sync.

- **Update every paired device.** RC 1.0.16 and earlier cannot read the new list. Once one device has synced with RC 1.0.17, a device on an earlier version shows **Sync requires attention**, with “Invalid signed vault changes.” under **Last sync diagnostic**, and keeps everything it has. Update it and it syncs. A vault that is not synced is not affected.

- **Clean up synced history is now Replace synced vault with this device.** It does what it did: your project then holds this device’s vault and nothing else, and other devices adopt it. There is no longer a history for it to clean.

- **A pairing QR shown before a deletion is refused.** The new device says “The vault changed after this invitation was shown. Show a fresh pairing QR.”

A record deleted on one device and edited on another before the two had synced stays deleted, as before. A record one device made and has not sent yet stays and is sent.

Nothing in the local vault changes for Windows, Android or Ubuntu. RC 1.0.12 to RC 1.0.16 open the same vault file, but cannot sync with a vault that RC 1.0.17 has synced.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.16

- **Android: a new signing key. Keep on a phone has to be installed fresh, once.** The key that signed every earlier Android release is retired. Its certificate carried more personal detail than a signing certificate needs. The new one says SandersTek and nothing else. Android refuses an update signed with a different key, so RC 1.0.16 does not install over RC 1.0.15 or earlier. Uninstalling Keep deletes the vault on that phone, so first save an encrypted backup, or make sure another paired device has everything. Then uninstall Keep, install RC 1.0.16, and open the backup or pair the phone again. [The steps](docs/android-install.md#coming-from-rc-1015-or-earlier). Later updates install over this one as before. The new key was added to Keep’s registration with Google’s developer verification on December 10, 2026.

Windows and Ubuntu are RC 1.0.15 with a new version number and update the usual way. Nothing in the vault changes. RC 1.0.12 to RC 1.0.15 open the same vault.

## RC 1.0.15

- **The Windows installer keeps two versions, not every one.** Each run of the install line used to leave the version before it in the install folder, about 60 MB a time, and nothing ever removed one. It now keeps the version it installed and the one Keep opened from before it, and removes the rest. A version that is still open is left alone and goes at the next install. Your vault is not in that folder and is not touched.

The app is RC 1.0.14 with a new version number. Nothing in the vault changes. RC 1.0.12, RC 1.0.13 and RC 1.0.14 open the same vault.

## RC 1.0.14

- **Editing an earlier message says what happens to the rest.** Revise, Regenerate and Edit reply on a message that is not the latest start a new branch from that message, and the messages after it leave the chat. They were never deleted, but nothing said so. The box now says before you save how many later messages will leave the chat and that they stay in Conversation history. On the latest message the box is as before.

- **Conversation history shows the way back.** The row where each other branch ends is marked “Another branch ends here” with the number of messages that are not in the open chat. Choosing that row brings that whole chat back. Before, History listed every message of every branch with no mark. On a phone, the highlighted row of the open chat no longer shows through below the list.

- **Export editable Figure can include the conversation as a readable transcript.** Each export now asks. Leave the option off to share with RC 1.0.13. Turn it on to add a private, readable transcript. The transcript does not restore the conversation. It is the text file `Conversation transcript.txt` in the ZIP, with what you and the Figure wrote in the chat that is open, and anyone who has the ZIP can read it. Other branches, attachments, reply directions, exchanges left out of future replies, memories and the diary are not in it. Import Figure never reads it. RC 1.0.13 and earlier will not import a ZIP that holds it until the file is deleted from the ZIP. The option is off every time the box opens.

Nothing in the vault changes. RC 1.0.13 opens the same vault.

## RC 1.0.13

- **Save project tests your Firebase project.** In Device sync, **Save project** now signs in to the project and reads its database the way pairing will, and says which console step is missing: Authentication not set up, Email/Password sign-in turned off, a web API key Firebase does not recognize, no database at the URL, a key from a different project than the database, or database rules that are not Keep’s. Before, a missed step only showed when you chose **Create synced vault**, as “Sync POST failed (HTTP 400)”. Sync errors everywhere now carry the reason Firebase gave. **Test saved project** runs the same check again after you fix the console.

- **Send your providers to a paired device.** Device sync has **Send providers** beside each paired device. It seals this device’s providers and their API keys so that only that device can open them and leaves them in your sync project. On the receiving device, Device sync offers **Add to this device** or **Discard**. A provider that device already has keeps its own settings and key. Either choice removes the sealed copy. Before, every provider and key had to be entered again on each device. Sync still does not carry providers by itself. Device sync now shows this device’s ID so you can tell the devices apart.

- **Keep can tell you about a new version.** Settings → Updates shows the version you are running. **Check for a new version** asks GitHub which release is current and shows the install line for Windows or Ubuntu, or opens the download on Android. **Check when Keep opens** does that at every start and is off until you turn it on. Before this version Keep never contacted GitHub, and it still does not unless you press Check or turn the switch on.

- **Ubuntu updates Keep with the rest of the system.** The one-line installer now adds Keep’s signed software source and installs Keep from it. A new version then arrives with your other updates, in Software Updater or `sudo apt upgrade`. Ubuntu’s unattended security updates do not install it. If you already have Keep on Ubuntu, run the line once more. Ubuntu then asks that source, on GitHub Pages, for Keep’s package list whenever it looks for updates; the [Linux guide](docs/ubuntu-wayland.md) has the one line that turns this off. Before, you had to run the installer again for every release.

- Messages on the Device sync page are brought into view. On a phone they used to appear below the last button, off the screen.

Nothing in the vault changes. RC 1.0.12 opens the same vault.

## RC 1.0.12

- **Real date and time, per Figure.** A Figure can now know the real date and time. It is off for every Figure until you turn on **Real date and time** in Figure editor → Scene & world. With it on, Keep marks your messages with the date and time you sent them, the way a chat log does: the oldest message the Actor still reads, then one message each time half an hour has passed. The Figure is not told to mention it. On the two models we tried, a Figure gave the right date and time when asked and otherwise left the subject alone, except that the reply to a freshly marked message sometimes remarks on the hour. The marks go to your Actor’s provider with the conversation, and Last Request shows them. What If rooms never get the real date or time. A Figure without the switch is told nothing about the present, as before.

- **This version upgrades your vault.** The first time RC 1.0.12 opens a vault it adds the new switch to every Figure, turned off. Nothing else in the vault changes. From then on RC 1.0.11 and earlier refuse to open that vault, so update Keep on every device you use. Backups written by this version cannot be opened by an older one. Backups from older versions still restore, with the switch off. If you want a way back, save a vault backup before you update.

## RC 1.0.11

- On a phone or a touch screen, the conversation scrolls from wherever the finger lands. Before, once the conversation had been scrolled, a swipe that began on one of your own messages could do nothing at all. Swipes that began on a reply still worked, so the chat seemed to stick after scrolling up, and it stayed that way until the phone was rotated. Your messages are selectable as before.

## RC 1.0.10

- A box that asks for one thing opens with the cursor in its field: **Regenerate**, **Revise**, **Edit reply**, a What If premise, a scene direction and the other single-field editors. Before, the field had to be clicked or tapped first. On a phone the keyboard opens with the box.
- In the boxes that send a turn, the draft's keys now send: **Enter** on Windows, **Ctrl+Enter** with any keyboard, and **Shift+Enter** for a new line. Before, Enter only added a line. Editors that hold longer text, such as the After Dark prompt, keep Enter for a new line.
- A reply with a dropped or misplaced asterisk reads the way it was meant. Narration with no closing asterisk runs to the end of its line, and narration with no opening one starts at the beginning of its line. A stray space inside the asterisks, a missing space after them and emphasis inside narration are read as well. Before, each of these showed the asterisks as typed and lost the narration. An asterisk between spaces or inside a word stays as written.
- When a model puts a whole paragraph inside narration asterisks, speech and all, the words in quotation marks read as speech. Before, the whole reply showed as narration.

## RC 1.0.9

- The Desktop portrait crop has a shape: **Original**, **Tall** (2:3), **Medium** (4:5) or **Square**. Before, a crop always had the photo's own shape, so a wide photo beside the conversation stayed short and left the column under it empty unless the portrait was dragged wider, which took the room from the chat. A Tall crop fills that column from top to bottom at the Balanced size in a 16:9 window. Saved crops are unchanged and open as Original.

## RC 1.0.8

- Keep reads image support from more model lists. A provider file, now version 2, can point at a setting nested inside a model's entry, or at a list the provider publishes that holds an exact word such as `image`. Before, only a plain yes or no on the entry could be read, so on OpenRouter **Model accepts images** always started off. Version 1 files work as before.
- Keep turns image input on by itself only when the provider's own list says the model takes images. It does not read a model's name or description, and a model the list says nothing about stays off until you turn it on.
- The repository includes an [OpenRouter provider file](docs/openrouter.keep-provider.json) with the image mapping. Import it over an existing OpenRouter connection to keep the credential, limits and permissive hosts. A model you already saved keeps its saved image setting.
- The provider template exported from Providers is version 2 and tells the researcher how to map image input.

## RC 1.0.7

- A provider connection has a **Permissive** switch. Keep cannot tell which service writes adult fiction without refusing, so the owner says. Keep shows the note beside the provider's name where a model is chosen. The request does not change.
- On OpenRouter the switch is **Permissive hosts only**, with the serving hosts to choose from. Keep then sends requests only to the chosen hosts and lists only the models they serve. A model none of them serves is refused before anything is sent. The hosts offered are the ones in Keep's reviewed offers, so the choice narrows where a turn can go and never widens it. With the switch off, requests are the same as in RC 1.0.6.
- The Ubuntu installer refreshes the package lists before it installs, so a machine with stale lists no longer fails on a missing dependency.

## RC 1.0.6

- A Figure's Actor prompt now shows the reply form with one example instead of a list of formatting rules. With the rules, a reasoning model often wrote its whole reply inside its reasoning and ended the turn with nothing to show. What If rooms keep their rules.
- When a model reasons and then ends without writing a reply, the room error says that.

## RC 1.0.5

- While a reply is on its way, the send button becomes Stop and Esc does the same. Your message stays in the chat, so you can change the Actor model and retry. Stopping a regeneration leaves the saved reply in place.
- A reply you are waiting for goes ahead of work Keep starts by itself. When your account has no free request, a background recollection gives up its place and runs after a later reply.
- A recollection that fails waits 1, 3, 7 and then 15 replies before each new attempt. Last Request says when Keep tries again.
- A reply starts typing as soon as its first text arrives and keeps to the pace the provider sends it. The fixed wait of about a second is gone.
- When a model spends its whole output budget on reasoning, the room error says so and names the two settings that fix it.
- The Windows package carries the Visual C++ runtime beside Keep.exe.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.4

- Open the + menu in the composer and choose Create What If to start a separate room from a scene premise.
- On upright phones, both original and cropped room portraits stay below the status bar and camera cutout.

**Ubuntu Wayland.** The release includes an amd64 Debian package for Ubuntu 24.04. Its app and packaging recipe are tagged `v1.0.4-ubuntu-deb1`. The signed Windows and Android packages correspond to `v1.0.4`. [Linux install and build guide](docs/ubuntu-wayland.md).

## RC 1.0.3

- Unsay preserves your latest draft edits if withdrawing a message fails.

## RC 1.0.2

- Composer and provider actions now share the same anchored menu component.
- Distribution includes the canonical AGPL license, first-party copyright and permissions, and third-party notices.

## RC 1.0.1

- The + at the start of the draft opens Director mode, attachments and conversation tools. Submenus open beside the menu on wide screens and use the same panel on phones. Shift+Tab still switches modes in the draft.

## RC 1.0.0

- Keep returns to the most recently visited surviving chat after a Figure is deleted. Editing another Figure from the gallery keeps the current chat selected.
- The Figures gallery lists one Figure per row on phones. Wide windows show two large portrait cards per row, with the edit button above the name.
- In a Figure or What If draft, Shift+X types an asterisk and Shift+Tab switches between writing as your character and directing the scene. Ctrl+Enter sends on Windows and Android with a keyboard attached.
- Press Ctrl+/ from chat or open Keyboard shortcuts in offline Help for the full list.

## Alpha 3.4.1

- Windows verifies a replacement export before overwriting the selected backup. Figure album exports check file sizes before loading their contents.
- Restore rejects damaged chat branches and missing record identities. Switching vaults saves the departing room's draft and keeps the current vault usable if the switch fails.
- The open Figures gallery reflects synced edits. Local speech model downloads time out when the server stalls while sending headers or handling a redirect.

## Alpha 3.4.0

- Enthusiast stats has a tab for each provider you use. The speed meter divides readable reply tokens by total elapsed time across completed replies. Queueing and streaming pauses count. The first launch of each vault clears the previous speed measurements.
- Keep reopens the last Figure or What If chat. Each What If remembers its Director toggle, with a muted gold composer outline while directing.
- Windows composer and button outlines have softer edges.

## Alpha 3.3.0

- The Actor gets clearer guidance on speaker perspective, uncertainty and the point of the current exchange. Unpinned recall follows a concrete change of subject.
- Reply actions no longer offer a private thought. Editing a Figure reply saves the edit directly.
- Wandering Thoughts can be prepared automatically on this device when enabled. The portrait pip opens the ready text immediately. Close with × or a tap outside, reopen, or save the thought to Memory.

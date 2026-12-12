# Vault migration and format compatibility

Application release, live database schema, portable backup, editable card and hosted wire protocol have separate versions. See [product version](PRODUCT-VERSION.md) and [protection boundaries](PROTECTION-AUDIT.md).

## What the current app reads and writes

| Format | Write / read support | Purpose |
| --- | --- | --- |
| Live encrypted SQLite vault | Schema 24. Opening schema 20 to 23 adds each Figure’s five After Dark fields, empty, and the Soul model’s selection table, empty, and removes the vault-wide After Dark prompt those fields replace. On a paired vault the same step recreates the trigger that publishes Figure edits so it covers the fields, and adds the triggers that publish a Soul model selection. Opening schema 20, 21 or 22 adds each Figure’s Real date and time switch, off, and covers it in that trigger. Opening schema 20 or 21 also preserves existing turns as originally authored and adds a Director flag for new turns. Schema 20 also gains the prepared Wandering Thought text column. An app older than this schema refuses the upgraded vault. | The per-device room selection and composer modes stay in this vault. |
| Password-protected Keep vault backup | Writes archive 23, which adds each Figure’s After Dark fields and the Soul model’s selections. Reads archives 19 to 23. Figures from an older archive restore with the Real date and time switch off and the After Dark fields empty, with no Soul model chosen, and without the vault-wide After Dark prompt an older archive holds. An app that writes archive 22 cannot read archive 23. | Restore into a fresh encrypted profile. Update both paired apps to display directed turns with their attribution. |
| Editable Keep Figure ZIP | Writes `Keep Figure.yaml` format 1; also reads older Keep-generated `Keep Figure.json` cards. | Authored identity and album, compatible model selection; not a transcript or account backup. |
| Hosted sync | KV3 signed ledger, KI3 invitation, KR3 recovery. | Explicitly approved membership and ongoing convergence between devices running a compatible build. |
| Kotlin Keep / Keep-Mobile 2.8 and early Flutter archives | Historical readers are retired in current production. | Recover with the appropriate historical reader/build against a **copy**, then export a compatible portable backup. Current Keep does not directly parse KEEPDEV2 or arbitrary Tavern cards. |

The current owning readers are [vault.dart](lib/vault.dart), [backup.dart](lib/backup.dart), [figure_file.dart](lib/figure_file.dart), [figure_card.dart](lib/figure_card.dart) and [ledger_sync.dart](lib/ledger_sync.dart). Never substitute a live database for a portable backup.

## Restore or transfer a current vault

The Windows Save As picker can replace an existing export. Keep verifies a sibling copy in the selected directory before renaming it into place. An interrupted copy leaves the previously saved file usable. If the process terminates before cleanup, the directory can also contain an unpublished `.keep-*.tmp` file. Android hands the staged export to the selected document provider, which owns its final write.

Restore checks every message branch, including branches outside the current room cursor. A branch must reach a root message by following its parent IDs. A circular branch rejects the restore and rolls back the fresh destination. A missing or binary record identity also rejects the restore with the affected table name. The owner can select a healthy archive from the same picker. Local Enthusiast stats have a separate migration. The first opening of each vault with rate-only history resets those measurements. Portable backup and sync exclude those rows.

1. In **Vault**, use **Save encrypted backup**. Enter the password twice; new exports reject trivial or short choices. Keep the original file and password privately.
2. On the destination use **Open backup in a separate vault** with that file's original password. The import authenticates the archive, compares copied contents and validates references before activating the fresh profile. Older passwords remain accepted for existing supported backups.
3. Check the restored Figures, branches, assets, memories and choices. Switch between local profiles in Vault. Delete only an inactive restored profile after reviewing the listed contents.
4. Configure providers and credentials on the destination, or pair it and choose **Send providers** beside it on a device that has them. For ongoing sync, [pair the destination as a new device](#set-up-device-sync). A local restore does not recreate a device's pairing, recovery identity, account credentials or stats.

The backup stores portable records as defined in source; it deliberately retains additional local content such as drafts and preferences. The [protection matrix](PROTECTION-AUDIT.md#data-projections) distinguishes it from sync and Figure export.

### Android installation identity

The release APK uses `com.sanderstek.keep.flutter`. An APK with a different application ID installs alongside it, even with the same signing certificate. It gets separate private storage and Android Keystore access. Keep excludes its private data from Android cloud backup and device transfer. If you ever move between those installations, export inside the old Keep and verify the restored room and media in the new one before uninstalling the original. An APK with the same application ID and a different signing certificate is the other case: Android refuses to install it over the first, so the first has to be uninstalled, and its vault goes with it. RC 1.0.16 changed Keep’s signing certificate, and [the Android guide](docs/android-install.md#coming-from-rc-1015-or-earlier) has the steps for that one move. [Android application IDs](https://developer.android.com/build/configure-app-module#set-application-id) · [Android Keystore](https://developer.android.com/privacy-and-security/keystore)

## Set up device sync

Use this when you want ongoing sync between installations. The first device creates the synced vault. Each additional device joins it.

1. In your own Firebase project, enable **Authentication → Sign-in method → Email/Password**. Keep creates a login for each device. You don’t need to create users by hand. [Firebase password authentication](https://firebase.google.com/docs/auth/web/password-auth)
2. Create a **Realtime Database** for Keep. In that database’s **Rules** tab, replace the rules with the complete contents of Keep’s rules file and choose **Publish**. Use a dedicated database so you don’t replace rules another app needs. Copy its HTTPS database URL and the same project’s Web API key. [Keep database rules](sync/database.rules.json) · [Find your Firebase API key](https://firebase.google.com/docs/projects/api-keys#find-api-keys)
3. On the first device, open **Room tools → Vault & sync → Sync**. Expand **Use your Firebase project**, enter the **Realtime Database URL** and **Web API key**, then choose **Save project**. Keep signs in to the project and reads the database before it saves anything else, and tells you which of steps 1 and 2 was missed if the project refuses. **Test saved project** repeats the test later. Then choose **Create synced vault**. Store the offline recovery code privately with your project details.
4. On the paired device, choose **Show pairing QR**. In **Device sync** on the new device, scan it on Android, open a QR image on either platform, or paste the invitation. Review the project and choose **Request access**. On the paired device, choose **Check for pairing request**, compare the fingerprints on both screens, then choose **Approve matching device** if they match.
5. On the new device, choose **Check approval → Join and sync**. This merges the local profile with the synced vault. Model providers and API keys do not sync. To copy them, choose **Send providers** beside the new device on a device that has them, then **Add to this device** on the new one; the copy is sealed for that device and deleted from your project once it is added or discarded. Or enter them by hand.

## Editable Figure interchange

Open **Figures → Import Figure**, choose the ZIP, review its name, identity and contents, and save as a separate copy if the name collides. Save adds the Figure, assets and valid role overrides in one transaction with new IDs. The current writer uses a readable YAML card with typed album filenames under photos/. Keep-generated earlier JSON exports remain readable, not generic third-party cards. Conversion to other character-card formats belongs to separate tools.

The archive and expansion are bounded to 512 MiB, an individual album item to 32 MiB and the card to 8 MiB. Import checks the complete manifest and reports invalid card fields by line. Preserve original album bytes; editable exports do not carry transcript history, conversation-derived records, profile preferences, portrait crop records or credentials. See the [card implementation](lib/figure_card.dart).

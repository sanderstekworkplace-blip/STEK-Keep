# Privacy

Keep is built around a device-local vault. SandersTek operates no Keep account or model-inference service. You choose which providers and optional services receive data.

## Stored on your devices

Figures, conversations, diaries, memories, attachments and profile information live in the local vault. The database and its write-ahead log use SQLCipher with a key held by the platform credential store. Keep also stores provider credentials in device-local protected storage. Anyone with access to your unlocked app or exported unencrypted files may be able to read the content.

## External services

| Feature | Disclosure |
| --- | --- |
| Actor and Director | The configured model provider receives readable instructions, selected conversation context, profile and Figure material, relevant memories and any supported attachments included in the request. |
| Cloud speech | The selected cloud synthesis service receives text to synthesize and its authentication information. Local voice options are available. |
| Weather | The optional weather service receives the chosen place or approximate location for forecasts. |
| Model downloads | Download hosts receive the normal metadata of an HTTPS download. |
| Device sync | Your own Firebase project receives encrypted records and protocol metadata, including account/device identifiers, activity, encrypted object sizes and timing. |
| Update check | Off unless you ask. **Check for a new version**, or **Check when Keep opens** once you turn it on, downloads Keep’s public release record from GitHub. GitHub sees your device’s address and the time. Keep sends no account, installation or vault detail. |
| Ubuntu software source | Installed by the one-line Ubuntu installer. Ubuntu’s updater asks GitHub Pages for Keep’s package list whenever it looks for updates, and GitHub sees your device’s address and the time. Removing the source file stops it. |

Model and cloud-service retention depends on the provider and route you choose. Keep's Last Request inspector shows the assembled request and response, and can contain sensitive content. Review it before sharing screenshots or receipts.

## Backup, export and sharing

Portable vault backups are password-encrypted. Editable Figure ZIPs contain ordinary readable character material and album files. Provider credentials are excluded from both backup and sync. **Send providers** copies your provider connections and API keys to one paired device, and only when you choose it. The copy passes through your Firebase project encrypted for that device and is deleted there once the device adds or discards it. Sync requires explicit pairing and owner approval. Removing a device prevents future epoch access but cannot erase its existing copies. Android system backup is disabled by the app.

## Permissions and retention

Android uses network access, optional approximate location for weather, optional camera access for pairing and the system scheduler for sync. Permission prompts are controlled by Android. The Android APK also declares microphone access (RECORD_AUDIO) through its recording library. On Android, Keep accepts dictation from your selected keyboard, whose microphone access and data handling depend on that keyboard. On Windows, Keep uses the microphone for local dictation when you start recording. The application can use the platform's speech services and file pickers.

Local content stays until erased or removed from the vault. Erasing chat history retains pinned memories and the Figure. In a synced vault, what you delete or erase is also erased from your Firebase project at the next sync, with no marker of it left there, and from each paired device when that device syncs. Your project holds the encrypted records that exist and a short list of recent changes, not a history. Backups, exported files and any content previously received by providers have their own retention and deletion boundaries. Clear those separately when required.

See [data protection](PROTECTION-AUDIT.md) for the exact storage and replication projections.

Keep is intended for adults aged 18 or older.

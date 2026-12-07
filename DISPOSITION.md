# Keep architecture and disposition

The module table below gives entrypoints. Comments at the implementation point explain invariants and recorded regressions. This document answers cross-module questions; [protection](PROTECTION-AUDIT.md) owns data/disclosure policy, [migration](MIGRATION.md) owns format compatibility.

## Current architecture

The vault owns the active branch pointer. The room owns selection and the draft controller. A reply can finish after the user switches Figures, so the original turn ID travels with the request until the database commits it.

```mermaid
flowchart LR
    Room["Room and composer"] -->|commit user turn and attachment bytes| Vault[(SQLCipher vault)]
    Vault -->|selected branch and eligible context| Session[Conversation]
    Session -->|admit on provider account| Actor[Selected Actor]
    Actor -->|one response stream| Session
    Session -->|filter and save to original turn| Vault
    Session -->|provisional prose| Room
    Vault -->|committed snapshot| Room
    Vault <-->|portable rows and signed witness| Sync[VaultSync]
    Sync <-->|encrypted objects and conditional head update| Remote[Firebase]
```

Changing profiles has two commit points. Restore validates every copied table, its references and message ancestry inside one database transaction. The ready marker then makes the candidate available in the vault picker. Selecting it persists the device's active-profile key before the old session starts shutting down. The original session waits for outstanding turns, draft writes and sync work before releasing its database lock. If the credential write fails, the picker can retry against the same saved profile.

| Responsibility | Owner and boundary | Invariants that matter |
| --- | --- | --- |
| Application lifetime | [main](lib/main.dart), [studio](lib/studio.dart) | One session/sync/voice coordinator for the open vault; a Figure or route switch never changes ownership of in-flight work. Switching vaults drains old work before closing it. |
| Durable data | [vault](lib/vault.dart) | SQLCipher and SQLite commit authoritative rows; screen state derives from committed data. Parent message IDs are immutable; the active head is a cursor. FK ownership and explicit deletions govern all writers. |
| Owner turn and reply | [conversation](lib/conversation.dart), [reply rules](lib/reply_rules.dart), [reply rendering](lib/figure_reply.dart) | The user's message and attachment bytes commit first, including on provider failure. One actual encoded request produces the preview, final reply and wire receipt. Saving to the original branch is distinct from moving the active cursor. The room does not rebuild on every token. Stop cancels the turn's request and every wait before it (forecast, a needed recollection, the account queue) without withdrawing the message; a stopped partial reply is never saved, and stopping a regeneration leaves the saved reply selected. The reply view shows the first character on the next frame and paces the rest by the measured arrival rate, with no fixed hold; pacing changes what is painted, never what is requested or saved. |
| Actor context | [recollection](lib/recollection.dart) | Stable authored identity and completed turns precede changing context. Retained branches, exact source eligibility and budget constrain recall. Recollection is derived from original complete exchanges and never replaces the transcript in storage. After a reply it runs in the background as upkeep; a reply that cannot fit without it runs it first, at reply rank. Upkeep that gave way is not a failure and runs after a later reply. Upkeep that failed sits out 1, 3, 7 and then 15 replies while the Actor route and input limit stay the same; the count is per session and never blocks a needed recollection. A reply does not start upkeep if a note was saved while that reply was in flight. |
| Director | [reflection](lib/reflection.dart), [diary](lib/diary.dart) | Separate model role and independent consent. Only successful validated output and coverage commit together. Manual/automatic work reads the selected branch; automatic work catches up when the application is resumed and idle. A diary's existing eligible passages can reach the Actor independently of consent for future writing. |
| Models and account | [providers](lib/providers.dart), [native formats](lib/native_formats.dart), [model picker](lib/model_picker.dart) | Actor and Director have independent shared/per-Figure selections; a route is an atomic choice, not field-by-field fallback. Portable references point to a locally reviewed connection. All model operations share account admission in one process. Each request has one of three ranks: a reply or regeneration, other work the owner asked for, and work Keep starts by itself. Waiting requests are admitted by rank, then arrival. A running request keeps its slot, with one exception: a background recollection that no pending reply needs ends itself when a reply would otherwise wait behind it. Admission never exceeds the account's declared limit and never starts a second request to get ahead. |
| Replication | [sync](lib/sync.dart), [ledger](lib/ledger_sync.dart), [crypto](lib/ledger_crypto.dart) | The local vault is the authority for its committed state. Signed shared history and membership establish remote claims; apply rows and witness atomically. Deletions cannot be resurrected by an offline edit. Ordinary merge and explicit authoritative cleanup are distinct. |
| Replication scheduling | [foreground coordinator](lib/live_sync.dart), [Android bridge](lib/android_sync.dart), [JobService](android/app/src/main/kotlin/com/sanderstek/keep_reconstruction/KeepSyncJob.kt) | Foreground dirty rows and remote-head notifications wake the same serialized ledger, with periodic reconciliation as fallback. When the foreground listener stops, Android's persisted network/battery-constrained job supplies bounded opportunities for background reconciliation. A cold worker opens the active vault, closes it before the Activity proceeds, and runs sync alone, not the Actor or Director. No separate replication writer or permanent foreground service. |
| Interchange | [backup](lib/backup.dart), [Figure card](lib/figure_card.dart), [Figure ZIP](lib/figure_file.dart) | Backup is a password-protected logical snapshot, separate from live DB and credentials. Editable Figure is a human-readable authored card and album; it does not include relationship history. |
| Device & UI adapter | [navigation](lib/navigation.dart), [lab](lib/lab_controls.dart), [appearance](lib/appearance.dart), [Windows runner](windows/runner/), [Android entrypoint](android/app/src/main/) | One shared destination dispatch map for UI and agents, not a second editor or data API. Debug control inspection discovers actual widget semantics. Native code supplies platform operations the shared Flutter app cannot perform directly. |
| Evidence | [conversation](lib/conversation.dart), [request_stats](lib/request_stats.dart) | Session wire receipts are bounded and transient. Enthusiast stats retain local measured request metadata and exact medians, not synced or archived. Separate transport success, visible prose and successful storage. |

## What was deliberately not carried forward

Keep does not carry two separate Compose room implementations, parallel snapshot/turn-store views, an obligatory Actor bookkeeping task, automatic background app wake for exact reflection schedules, the old Kotlin migration codecs, the old shared-key / KV2 replication writers, a cross-provider image fallback, an extension host, experimental Android NPU inference or health feeds. Optional **explicit** weather and foreground approximate-location selection returned as narrowly scoped context. The selected hosted model or user-configured local endpoint owns inference capability.

The current app keeps local and cloud speech, Windows local dictation, Android keyboard dictation, configured model discovery, independent writing roles, authentic backup/sync, branch history and editable authored material. Changes should preserve these behaviors unless the owner changes scope.

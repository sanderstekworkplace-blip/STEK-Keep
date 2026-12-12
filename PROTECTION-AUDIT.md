# Keep protection boundaries

This document describes Keep’s data protection boundaries.

## Data projections

A device-local vault, encrypted content backup, synced vault and editable Figure are **different projections**, not variants of the same file. The live SQLCipher database and its WAL are protected by a random per-profile key in the OS credential store. Provider definitions/account limits and API credentials are installation configuration, not replicated records. They leave an installation only when the owner chooses [Send providers](#barghest-protected-replication-membership-and-recovery) for one paired device. Local user access to an unlocked application and its clipboard is outside at-rest encryption.

| Material | Encrypted backup | Barghest sync | Editable Figure ZIP |
| --- | --- | --- | --- |
| Authored Figure text, original album photos and approved source documents | Yes | Yes | Yes |
| Transcript, branch ancestry/head, diaries, memories, omissions, recollection, attachments, thought assets and coverage | Yes | Yes (portable records, head and era projections) | No. The one exception is the [readable transcript](#readable-transcript-in-an-editable-figure) the owner switches on for a single export |
| Figure voice reference sample, saved crop variants, weather place | Yes | Yes | No (original editable album artwork only) |
| Shared user profile, per-Figure After Dark, birthday-sharing and Real date and time switches | Yes | Yes | No |
| Per-Figure After Dark fields (the owner’s own words about that Figure) | Yes | Yes | Yes, when a field holds text |
| Compiled Figure from the Soul Engine | Yes | Yes | No |
| Declared date of birth and local preferences | Yes, in the encrypted preferences projection (subject to model-preference filtering) | No, except the explicit preference allowlist below | No |
| Provider ID and active model settings | Yes, valid portable references | Yes, valid portable references | Explicit portable overrides only |
| Private endpoint/model choice | Redacted; see next section | Redacted; preserve recipient-local choice | Actor metadata only; local Director omitted |
| Provider connection definitions, API keys and account limits | No | Not replicated. Sent to one paired device only by the owner’s Send providers action | No |
| Cloud voice keys | No | No | No |
| Unsent text drafts and seen wandering slots | Yes | No | No |
| Last room and each What If composer’s Director toggle | No | No | No |
| Prepared wandering thought and permission to generate it on this device | No | No | No |
| Router session IDs, device identity, sync membership, recovery material and ledger witnesses | No | Not user-record projections; membership/history handled by the protocol | No |
| Last Request wire bodies and Enthusiast stats | No | No | No |

The backup includes a broader preferences projection than sync. A setting that is local *for replication* is not necessarily excluded from a password-encrypted backup. The sync allowlist contains explicit palette, top-portrait fit, reply language, the legacy display-only wandering preference, quiet-hour times and curated Actor/Director lists. Missing rows inherit the current default and do not publish it. Device geometry, birthdate, per-device speech/dictation settings, cached offering controls and paths are not synced.

Schema 24 gives each Figure five After Dark text fields in the owner’s words. They are authored Figure text: they travel with the Figure through Barghest and encrypted vault backups, and an editable Figure file carries each field that holds text, under its own After Dark heading where the owner can read and remove it before sharing the file. The switch itself still stays out of the file. A Figure’s Actor receives the fields only while that Figure’s After Dark switch is on.

The Soul model is a third model role with its own selection table, replicated and backed up exactly as the Director’s. It is called only when the owner presses Compile in Soul Engine. That one request carries the Figure’s name, sex, authored identity and voice fields, who knows what, the owner’s profile name, pet name and pronouns, and, with After Dark on, that Figure’s After Dark fields. It does not carry the scene, lore, transcript, memories, diary, or what the owner shared about themself. The answer is stored as a Figure asset of kind `Soul compile`, one for After Dark on and one for off. The owner can edit that text in Soul Engine, so nothing Keep must say in every request is in it: the statement that both are adults is written by the Actor request itself, ahead of the compiled text. The asset replicates and is backed up with the Figure, is deleted with the Figure, and is left out of editable Figure files and What If rooms.

Sources: [vault projections](lib/vault.dart), [backup](lib/backup.dart), [sync allowlist](lib/sync.dart), [Figure ZIP](lib/figure_file.dart).

### Readable transcript in an editable Figure

**Export editable Figure** asks on every export whether to include the current conversation as a readable transcript. The switch is off each time the dialog opens and the choice is not stored. Leave the option off to share with RC 1.0.13. Turn it on to add a private, readable transcript. The transcript does not restore the conversation.

With the switch off, the ZIP holds what it held before: the card and the album files the card lists. With it on, the ZIP also holds `Conversation transcript.txt`, plain text that anyone who has the ZIP can read. The dialog says so before the file is saved.

| In the transcript | Not in the transcript |
| --- | --- |
| The messages on the branch that is open, oldest first | Other branches, and earlier versions of revised, edited or regenerated messages |
| The owner’s lines under “You”, the Figure’s under its name, scene directions under “Director” | The owner’s profile name |
| A line marking each exchange left out of future replies | The text of that exchange |
| A line marking that a turn had an attached file | The file and its name |
| | `((reply directions))`, drafts, other rooms, memories, diaries, recollection, credentials and Last Request receipts |

Import Figure never opens the transcript. A card cannot list it as an album file, so chat text cannot enter a vault as a source document. Keep RC 1.0.13 and earlier refuse a ZIP that holds the file (“The card leaves files unaccounted for”) until it is deleted from the ZIP. There is no card format change and no vault change. Source: `writeTranscript` and `encodeFigure` in [the Figure ZIP](lib/figure_file.dart).

## Model connection portability

Backups, sync and editable Figure files share the positive `isProviderRef` identifier rule. A portable reference is `provider:` followed by a lowercase ASCII letter and up to 47 lowercase ASCII letters, digits or hyphens. A directly entered or malformed endpoint is a private connection; a valid provider ID does not itself configure or authenticate a destination.

| Operation | Treatment of an explicit private model selection |
| --- | --- |
| Encrypted backup and restore | Actor or Director becomes `Custom model`, with empty endpoint and pin. Cached settings associated with private model endpoints are excluded. |
| Device sync | The sender publishes the same redacted choice. An existing recipient-local private connection for that role is retained. |
| Editable Figure export/import | Actor keeps its model metadata with empty endpoint and pin; import retains it as an “Imported model selection” source document. A private Director override is omitted. |



## Barghest: protected replication, membership and recovery

| Boundary | Current contract |
| --- | --- |
| Enrollment | Creating a KV3 vault or joining via KI3 requires explicit user action. A scan alone does not enable uploads. The invitation expires, anchors membership/history and requests admission; the paired owner compares the fingerprint and approves the new device's identity before the recipient confirms the merge. |
| Membership | Signed chained membership changes authorize individual devices and their epoch key access. Removal rotates future data protection. Recovery uses a separate offline KR3 code and the correct project configuration; it replaces the previous membership and issues a new code. It cannot erase already-downloaded copies. |
| History | The conditional shared head orders signed publications. Readers verify membership, history continuity and their saved witness, then apply the accepted rows and advance the witness in one SQLite transaction. Server timestamps do not decide content ownership. The history is short by design. A signed whole list names every record that exists. It is published with every deletion and after 32 changes. It starts the history again: readers stop there, and the frames before it are erased from the project. |
| Automatic sync | Only paired vaults receive automatic exchange. The foreground REST event stream is a wake-up hint at the configured database origin, not authority to apply rows; actual exchange retains the signed history and membership checks. Android's background job invokes the same ledger, not a separate replication protocol or inference role. |
| Deletion and cleanup | A deletion is never published as a marker. The device publishes a whole list without the record, then erases the record’s ciphertext and the frames that named it. Each other device deletes a record it had seen published and the list no longer names, including an edit to it that device had not sent, and keeps no marker. A record a device made and has not sent stays and is published. A deletion waiting on a device outranks an edit arriving from another. Deferred references are settled according to the data relationship. What If descendants can detach from a peer-deleted parent. **Replace synced vault with this device** publishes the owner's current content as authoritative, unlike ordinary merge. RC 1.0.16 and earlier cannot read a whole list; they stop with a visible error and keep their local records until updated. The first sync of an updated device publishes a whole list, which clears the markers and history an earlier version left in the project. |
| Confidentiality | Authenticated, purpose-bound encrypted records conceal logical row content and associations. Firebase may observe account IDs, membership/activity, authors and ordinals of frames, object counts, size buckets and timing. The project holds the records that exist, one whole list and at most 32 later changes. Nothing in it names, counts or commits to a deleted record. |
| Project check | **Save project** and **Test saved project** run before a vault exists. The device signs in with the login pairing would create, reads its own empty vault path and attempts one read outside it, which Keep’s rules refuse. Nothing is written to the database. A refusal is shown with Firebase’s own reason; that text carries no key or token. |
| Send providers | Provider connections and their API keys do not replicate. From Device sync the owner can send this device’s connections to one paired device. The copy is encrypted to that device’s exchange key, signed by the sender and stored as one object in the owner’s project under a name derived from the vault and the recipient. The recipient verifies that the sender is a current member, lists the connections and saves only those it lacks, and only when the owner chooses **Add to this device**; **Discard** saves nothing. Either choice deletes the hosted copy, and so does removing the recipient from the vault. Until then the sealed copy stays in the project. The recipient’s device ID is shown on both devices so the owner can match them. A member device could send connections the owner did not intend, as it could already publish vault content; each connection names where conversations are sent, which is why nothing is added without the owner’s choice on the receiving device. |
| Limits | Signatures cannot prove availability or detect universal withholding/permanently isolated observations. Previously admitted devices may retain copies. Keep a separate authenticated content backup; neither the service nor the pairing address replaces private recovery custody. |

The application has no Firebase client SDK; it uses REST and the checked-in [Realtime Database rules](sync/database.rules.json). The implementation is [sync.dart](lib/sync.dart), [ledger_sync.dart](lib/ledger_sync.dart), [ledger_crypto.dart](lib/ledger_crypto.dart), and [native keys](lib/device_keys.dart). Use only current KV3-compatible builds; Kotlin, KV2 and shared-secret readers/writers are not current production formats.

## Blackflag: provider and service disclosures

- The common [transport boundary](lib/blackflag.dart) governs inference, discovery, hosted sync, speech and downloads. Public services use authenticated direct HTTPS; credentials are bound to the reviewed destination. Explicit local model connections are separate. Credential-free public downloads have their own integrity check and redirect behavior.
- [Provider configuration and encoders](lib/providers.dart), [native formats](lib/native_formats.dart) and the router description in a provider file, such as [OpenRouter's](docs/openrouter.keep-provider.json), determine the actual request. Direct compatibility does not establish a router's serving company or retention. OpenRouter requests use reviewed model-specific eligible serving tags, zero-retention/data collection options, required parameters and disabled fallback. An owner's permissive hosts remove tags from that reviewed list and cannot add one; a model left with no tag is refused before dispatch. Keep holds no host table. A version 3 provider file describes its service as a router, with the hosts each model may use and the pin fields the service documents, and OpenRouter's table moved from Keep's code into its file on 2026-12-11. Every router connection gets its pin from the file's list: those hosts and no other, fallback off and zero retention required, and a description that lacks either of the last two is refused. The file may also mark hosts as permissive. A mark chooses nothing by itself, and requests follow the owner's selection. NanoGPT does not say which named host answered. An OpenRouter or NanoGPT connection without a host list is refused at dispatch. Retired direct routes are refused. The service's actual behavior requires provider evidence.
- Actor instructions and completed history precede changing recollection, weather and current input; Director's stable quotes precede its task. Anthropic Messages supports explicit ephemeral boundaries where configured. The Responses encoder requests no stored conversation; Gemini uses inline turns; Chat Completions has no explicit breakpoint. No cache warm-ups. Reported usage is evidence, not a guarantee of cache hits or prices.
- Per-Figure router sessions are local opaque identifiers, excluded from export/sync and renewed after history erase. Model calls disclose the submitted prompt and present attachment to the chosen service. Birthday sharing is opt-in and limited to month/day in the Actor request, rechecked before queued dispatch. Real date and time is opt-in per Figure and off by default. With it on, the Actor request carries the local date and time of some of the owner’s messages, which also shows the device’s time zone offset by comparison with the provider’s own clock. With it off, and in every What If room, the request carries no date or time from Keep. Optional weather sends rounded coordinates to the forecast service; the Actor sees only current conditions. Cloud speech discloses played text only to the selected service; system/local voice and local dictation do not require those cloud requests.

- Keep does not look for updates by itself. **Settings → Updates → Check for a new version** downloads the public release record from Keep’s GitHub repository, once, with no credential and no installation or vault detail; GitHub sees the device’s address and the time, as for any download. **Check when Keep opens** is off by default and is a setting of this device: it is not synced or included in a backup. With it on, Keep makes the same single request each time it opens. Keep never downloads or installs a release itself. It shows the install command, or on Android opens the release file in the browser.
- On Ubuntu the one-line installer adds Keep’s signed apt source, hosted on GitHub Pages, after checking its signing key against a hash in the installer. Ubuntu’s own updater then requests Keep’s package list from that address whenever it looks for updates, and installs a newer Keep with the system’s other updates. That is the system package manager, not Keep, and it does not depend on the Updates switch. Removing the source file stops it. A package installed by hand from the release page adds no source.

The authoring and retrieval contract is in [DISPOSITION.md](DISPOSITION.md); for a provider import use the [versioned template](assets/provider-research.txt).

## History erase, pinning and inspector privacy

Erase clears the Figure's transcript, diary, unpinned memories and conversation-derived records, detaches old source links from retained pins, resets its routing session and removes its local draft. Explicit memory deletion remains terminal whether it was pinned or not. A peer pin edit cannot resurrect a deleted record. Director outputs append interpretations and coverage without rewriting owner pin state.

Last Request is session evidence, not a portable or persistent wire archive. It can contain private conversation and attachments; share only reviewed/redacted receipts. Credentials are sent via the authorized header contract and echoed credentials are redacted in captured responses. Clearing the inspector removes its in-memory evidence; no such operation can recall bytes already disclosed to a provider.

Enthusiast stats keeps request outcome, rate and estimate status on the installation/profile. Only the most recently finished measured operation retains detail fields (provider/model, timing, usage and sizes). It does not store complete request/response bodies or sync/archive its rows. Copying a displayed field writes it to the OS clipboard.

## Navigation and lab disclosure

Installed release navigation accepts only **where**, **list**, **open** and **back**. Screen availability can indicate a selected Figure or receipt but replies do not return Figure names, messages, field values or credentials.

The debug kit adds live control discovery and input only for the isolated debuggable lab. Inspection returns the route, reachable controls, caption, state and scroll directions, not ordinary field values or document bodies. Captions can include visible lab names. Public named fields support explicit read/fill; protected fields, credentials and recovery input remain app-only. Use the normal UI actions, not an alternate data-write surface. A view token binds an action to the observed route. See [development kit](docs/development.md#development-kit) and [app navigation](lib/navigation.dart).

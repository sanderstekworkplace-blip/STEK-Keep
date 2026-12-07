# Keep

**Your Figures. Your conversations. Your choice of models.**

Keep is a private, local-first AI roleplay and companionship application for adults on Windows and Android. Author a Figure, give them a voice and a history, and carry the conversation across your own devices.

Keep connects directly to the model provider you configure, including compatible self-hosted models. SandersTek operates no Keep account service or inference gateway. You pay your chosen provider directly for any usage it bills. Figures are fictional AI characters.

## Current version

**RC 1.0.1.** The Windows and Android applications share a Flutter codebase. This repository contains the current source, including the shared menu component introduced after the signed RC 1.0.1 artifacts were built.

## What you can do

- Write as yourself or direct the scene. Keep supports asterisk-format roleplay and has a separate Director composer mode.
- Create Figures with their own identity, voice, album, setting, lore, reply rules and relationship context.
- Choose an Actor to write dialogue and an optional Director to reflect, maintain diaries and record memories.
- Pin memories, revisit branches, regenerate replies, create independent What If rooms and attach pictures when your model supports them.
- Inspect requests, responses, timing and local usage measurements.
- Back up your vault with a password and pair your devices through a Firebase project you control.
- Use on-device or optional cloud speech, customizable portraits and appearance.

## Getting started

1. Open **Settings → Models & providers**. Import a provider configuration or configure a compatible endpoint and enter your own API credential.
2. Select an Actor model. Select a Director if you want reflection and memory-writing operations.
3. Create a Figure or import an editable Figure ZIP, then open the conversation.
4. Open **Settings → Help** for the complete offline guide.

On Windows and Android with a physical keyboard, press **Shift+X** for an asterisk, **Shift+Tab** to switch composer modes, **Ctrl+Enter** to send, **Ctrl+K** for Room tools and **Ctrl+/** for the complete shortcut list.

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

## License

Keep's first-party code is licensed under **GNU AGPL-3.0-only** with the existing runtime-linking permissions. See [LICENSE](LICENSE), [copyright and permissions](LICENSE.md) and [third-party notices](THIRD-PARTY.md).

Keep is a SandersTek project. It is independent of Google Keep.

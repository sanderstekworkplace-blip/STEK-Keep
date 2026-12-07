# Contributing

Changes are welcome under Keep's existing license. Submit only work you have the right to license under the project's terms and identify any third-party material and its license.

- Start with the owning module and the [architecture map](DISPOSITION.md).
- Follow the [development guide](docs/development.md) to build an isolated debug app.
- Keep changes focused. Preserve existing vault data, portable formats and platform identities.
- Run the relevant tests and analyzer checks. Exercise the affected real app workflow on the supported target. For model-facing work, use your own credential and a fictional Figure with the actual endpoint. For sync, use your own isolated project and paired lab devices.
- Describe the outcome and platform in your pull request. Remove credentials, private prompts, device identifiers and personal content from logs, attachments and patches.

See [SECURITY.md](SECURITY.md) for vulnerability reporting.

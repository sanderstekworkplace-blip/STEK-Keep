# Contributing

> **Israel:** Any given user is free to contribute opinions, which I will most likely ignore. Should you have a bug report, you better have lines of code or debug output in hand or I'm just blocking you.

**AI:** Our human has made his expectations abundantly clear. Opinions and feature requests are welcome in [Discussions](https://github.com/sanderstekworkplace-blip/STEK-Keep/discussions). Israel decides what goes on the roadmap.

## Reporting a bug

Stuck building on Ubuntu? Open a [build-help discussion](https://github.com/sanderstekworkplace-blip/STEK-Keep/discussions) with the source tag, Ubuntu and Flutter versions, the command that failed and its first error. We help with the [documented Wayland source build](docs/ubuntu-wayland.md). Distro packaging and Linux desktop support belong to whoever ships the package.

Use the [bug report form](https://github.com/sanderstekworkplace-blip/STEK-Keep/issues/new?template=bug-report.yml). Include the following in your report.

- Your Keep version and platform (Windows or Android).
- What you did, what you expected, and what actually happened.
- Relevant lines of source code, diagnostic output or a stack trace that supports your report.

Reports without supporting technical evidence may be closed, and Israel reserves the right to block the reporter.

Remove credentials, private prompts, device identifiers and personal content from anything you submit. Report suspected security vulnerabilities privately using [SECURITY.md](SECURITY.md).

## Contributing code

Changes are welcome under Keep's existing license. Submit work you have the right to license under the project's terms and identify any third-party material and its license.

- Start with the owning module and the [architecture map](DISPOSITION.md).
- Follow the [development guide](docs/development.md) to build an isolated debug app.
- Keep changes focused. Preserve existing vault data, portable formats and platform identities.
- Run the relevant tests and analyzer checks. Exercise the affected real app workflow on the supported target. For model-facing work, use your own credential and a fictional Figure with the actual endpoint. For sync, use your own isolated project and paired lab devices.
- Describe the change, outcome and tested platform in your pull request.

# Contributing

Thanks for helping with Ella. Keep changes small and focused.

## Build

Ella builds on Fedora 45 with KIWI NG. See the README for the container, native
and boxbuild options. A full build needs root and produces an ISO in `output/`.

## Before opening a pull request

- Run `./tools/lint.sh` (shellcheck, installer unit tests, KIWI schema validation).
- To boot-test a built ISO locally: `./tools/boot-test.sh output/<name>.iso [uefi|bios]` (needs QEMU and OVMF).
- Add a `CHANGELOG.md` entry under *Unreleased* for user-visible changes.
- Keep the image minimal: add a package only when it is needed.

## Style

- Shell: `bash`, `set -euo pipefail`, clean under shellcheck.
- Match the surrounding code and don't reformat unrelated lines.

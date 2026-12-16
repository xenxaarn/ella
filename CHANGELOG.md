# Changelog

## 0.4
- replace kitty terminal with konsole
- Installer: verify the installed system has `graphical.target` as its default and a display manager enabled, instead of writing an ISO that boots to a text login.
- Fix: systemd's first-boot preset disabled Ella's own services (branding, snapshot setup, monthly Btrfs scrub, unattended install). A preset now keeps them enabled.
- Intel, AMD and NVIDIA GPU firmware is now installed. Without it AMD GPUs could fall back to software rendering and a fixed resolution.
- The ISO is hosted on archive.org, Each release links to it and carries `SHA256SUMS`.
- Installer: `--unattended --config FILE` mode, and `ella-autoinstall.service` which runs it inside a VM when the install config is passed as an SMBIOS OEM string.
- CI: the ISO is boot-tested in QEMU (UEFI with Secure Boot, and legacy BIOS): unattended install, then boot of the installed system. Installer helpers and config parsing have unit tests (`tools/test-installer.sh`).
- README: download link, hardware requirements, Secure Boot status, and the full pre-installed package lists.
- Start menu: updated Ella Menu (menu-11-next `3ee9177`), fixing the launcher's menu alignment.

## 0.3
- Start menu: Ella Menu, a Windows-like launcher.
- Snapshots are now bootable: a "Ella snapshots" submenu is added to GRUB (grub-btrfs), so an earlier state can be booted directly.
- Added `CONTRIBUTING.md`, `SECURITY.md` and `docs/architecture.md`.
- Installer: simpler flow. Only username and password are asked up front, plus a yes/no on encryption; one review screen shows disk, language, keyboard, timezone and encryption with a "Change settings" option.
- Installer: a single usable disk is selected automatically; the erase confirmation still names the disk and defaults to "no".
- Installer: encryption is off by default and asked as a yes/no question; choosing yes unlocks with the account password or a separate passphrase.
- Installer: usernames are lowercased for you; Esc or Ctrl-C backs out quietly instead of reporting a failure.
- Installer: timezone is guessed from Fedora's geo-IP service (falls back to the live session's timezone when offline).

## 0.2
- Fluent icon theme (Fluent-dark) is now the default Plasma icon theme.
- Restored Display & Monitor settings (`kscreen`, `systemsettings` added to the image).
- Installer: total and per-step times are shown in minutes and seconds.
- Installer: passwords can be any length (only empty is rejected).

## 0.1 
- KIWI NG live ISO with minimal KDE Plasma and a Kitty terminal installer: UEFI and legacy BIOS, Btrfs with optional LUKS2 encryption, language/keyboard/timezone prompts.
- KDE Discover with RPM and Flatpak support; opt-in multimedia codecs (`ella-codecs`).
- Snapper snapshots around every `dnf` transaction; monthly Btrfs scrub; weekly `fstrim`.
- Themed login screen; `os-release` with Ella name, URLs and image version.
- CI builds the ISO; tagged releases ship checksums.

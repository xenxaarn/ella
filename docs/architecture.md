# Architecture

Ella is a Fedora KDE live ISO built with KIWI NG. The same image is both the
installer environment and the install source.

## Layout

- `Ella.kiwi` — image description: repositories, package lists, ISO/erofs settings.
- `config.sh` — runs in the build chroot; branding, services, Textual install, icon theme.
- `root/` — files copied into the image (installer, scripts, systemd units, branding).
- `root/usr/lib/python3/site-packages/ella_installer/` — the installer: `util`
  (helpers), `install` (engine), `app` (Textual UI).
- `root/usr/bin/ella-install` — launcher that imports the package and runs it.
- `root/usr/libexec/ella/installer-launch` — live-boot entry point (interactive
  or unattended).
- `tools/` — build helpers, lint, and tests.
- `build.sh` — container/native/boxbuild driver; writes the ISO to `output/`.

## Boot flow

The ISO boots straight into the installer — there is no desktop session. The
image's default target is `multi-user.target` (headless), and
`livesys_session` is empty, so no KDE session launches on a live boot.
`ella-installer.service` (conditioned on `rd.live.image`, i.e. live boot only)
takes `/dev/console`, stops any getty, and runs `installer-launch`:

- With no install config, it runs the interactive Textual installer.
- With an install config (VM credential or SMBIOS OEM string), it runs the
  installer unattended and relays progress to the serial port.

The KDE Plasma packages stay in the image, so the *installed* system is still a
full desktop. During configuration the installer sets `graphical.target` in the
target, so the installed machine starts Plasma on first boot.

The GRUB menu is unchanged: "Start Ella" boots the live kernel (which now goes
straight to the installer); the "Test media" and "Troubleshooting" entries are
preserved.

## Install flow

`installer-launch` → `ella-install` → the `ella_installer` engine. The engine
mounts the pristine root at `/run/rootfsbase`, partitions the target (ESP or
BIOS boot, a 1 GiB `/boot`, and a Btrfs root with `@` and `@home`), optionally
LUKS2-encrypts it, rsyncs `/run/rootfsbase` to it, then configures locale,
fstab/crypttab, the kernel/initramfs and GRUB. Nothing from the live session is
carried over. On failure the engine unmounts the target (cleanup), mirroring
the old `trap cleanup EXIT`.

## Snapshots

On first boot `ella-snapper-setup` creates a Snapper config for `/`; the
libdnf5 actions plugin snapshots around every `dnf` transaction. `grub-btrfsd`
mirrors those snapshots into a GRUB submenu so an earlier state can be booted.

## Unattended install and boot tests

`ella-install --unattended --config FILE` skips every prompt; the header of
`root/usr/bin/ella-install` lists the `KEY=VALUE` options (`ERASE=yes` is
mandatory). In a VM, `installer-launch` (started by `ella-installer.service`)
runs it when the guest was started with an install config as an SMBIOS OEM
string (QEMU: `-smbios type=11,value=io.systemd.credential.binary:ella.autoinstall=<base64>`)
or a systemd credential of the same name. It reads the raw DMI table
(`/sys/firmware/dmi/tables/DMI`) because `/sys/firmware/dmi/entries` needs the
dmi-sysfs module, which may not be loaded. The unit is skipped on real
hardware via the `rd.live.image` condition, does nothing without a config, and
relays progress to the first serial port.

`tools/boot-test.sh ISO [uefi|uefi-nosb|bios|diag]` uses this in CI: boot the
ISO in QEMU with 4 GiB RAM, install onto a blank disk, then boot the installed
system (UEFI mode runs with Secure Boot enforced) and wait for the graphical
target. If the installer never starts, it boots the ISO's own kernel directly
with a serial console (`boot-test.sh ISO diag` does only that) and prints what
the live system did. `tools/test-installer.py` unit-tests the helpers, config
parsing, and (with Textual) the UI flow; it runs from `tools/lint.sh`.

# Architecture

Ella is a Fedora KDE live ISO built with KIWI NG. The same image is both the
live desktop and the install source.

## Layout

- `Ella.kiwi` — image description: repositories, package lists, ISO/erofs settings.
- `config.sh` — runs in the build chroot; branding, services, icon theme.
- `root/` — files copied into the image (installer, scripts, systemd units, branding).
- `tools/` — build helpers and lint.
- `build.sh` — container/native/boxbuild driver; writes the ISO to `output/`.

## Install flow

The live session mounts the pristine root at `/run/rootfsbase`. `ella-install`
partitions the target (ESP or BIOS boot, a 1 GiB `/boot`, and a Btrfs root with
`@` and `@home`), optionally LUKS2-encrypts it, rsyncs `/run/rootfsbase` to it,
then configures locale, fstab/crypttab, the kernel/initramfs and GRUB. Nothing
from the live session is carried over.

## Snapshots

On first boot `ella-snapper-setup` creates a Snapper config for `/`; the
libdnf5 actions plugin snapshots around every `dnf` transaction. `grub-btrfsd`
mirrors those snapshots into a GRUB submenu so an earlier state can be booted.

## Unattended install and boot tests

`ella-install --unattended --config FILE` skips every prompt; the header of
`root/usr/bin/ella-install` lists the `KEY=VALUE` options (`ERASE=yes` is
mandatory). In a VM, `ella-autoinstall.service` runs it when the guest was
started with an install config as an SMBIOS OEM string
(QEMU: `-smbios type=11,value=io.systemd.credential.binary:ella.autoinstall=<base64>`).
It reads the raw DMI table (`/sys/firmware/dmi/tables/DMI`) because
`/sys/firmware/dmi/entries` needs the dmi-sysfs module, which may not be
loaded; a systemd credential of the same name works too. The unit is skipped on
real hardware (`ConditionVirtualization=vm`), does nothing without a config, and
hides the interactive installer's autostart. Progress goes to the first serial port.

`tools/boot-test.sh ISO [uefi|uefi-nosb|bios]` uses this in CI: boot the ISO in
QEMU with 4 GiB RAM, install onto a blank disk, then boot the installed system
(UEFI mode runs with Secure Boot enforced) and wait for the graphical target.
If the installer never starts, it boots the ISO's own kernel directly with a serial
console (`boot-test.sh ISO diag` does only that) and prints what the live system did.
`tools/test-installer.sh` unit-tests the config parsing and helpers; it runs
from `tools/lint.sh`.

# Ella <img src="branding/logo.png" width="40" alt="Ella logo">

***Ella*** is a minimal Fedora KDE Plasma desktop built with *KIWI NG*.

![Ella installer](branding/scr1.png)

![Ella live session](branding/scr2.png)

### Download
Each [release](https://github.com/xenxaarn/ella/releases) links to the ISO on archive.org and carries `SHA256SUMS`. Download both, then check it with `sha256sum -c SHA256SUMS`. Or [build it yourself](#build-the-iso).

### Requirements
- x86_64 PC, UEFI or legacy BIOS.
- Disk of 16 GiB or more (the installer erases the one you pick).
- 4 GiB RAM or more recommended.
- Secure Boot: supported, using Fedora's signed shim, GRUB and kernel. Out-of-tree modules such as NVIDIA need a key enrolled first (see [NVIDIA](#nvidia)).

### Install
Boot the ISO to start the installer directly — there is no desktop session to
log into. The installer supports UEFI and legacy BIOS; boot the ISO in the
firmware mode you want installed.

The installer asks for a username and password, picks the disk (it only asks
when more than one is usable), then a simple yes/no on disk encryption (off by
default; if you enable it, the disk unlocks with your account password or a
separate passphrase). Computer name, language, keyboard and timezone get
sensible defaults, shown on a review screen where you can change any of them
before confirming. The installer erases the selected disk and installs with
Btrfs. Choose "Exit and power off" to close the installer without installing.
Installation time depends on the computer and storage; the installer shows phase
timings when it finishes. After installation, remove the media and the system
reboots into the Ella KDE Plasma desktop.

The installer is a terminal UI built with Python [Textual](https://textual.xyz):
one process, fast, and themed to match Ella.

### Build the ISO
```
sudo ./build.sh                 # in a privileged Fedora 45 container (Podman/Docker)
sudo ./build.sh --native        # directly on a Fedora 45 host
```

### Update & Maintain
`sudo dnf upgrade --refresh && sudo systemctl reboot`

### Installing apps
- Use KDE Discover (Flathub and Fedora packages) or `flatpak` for Flathub apps.
- `dnf install` for Fedora packages.

### Snapshots
On first boot Ella creates a [Snapper](http://snapper.io/) config for `/` and takes a Btrfs snapshot before and after every `dnf` transaction (the last 10 are kept). Your home is not snapshotted.
```
sudo snapper -c root list
sudo snapper -c root status 12..13      # what a transaction changed
sudo snapper -c root undochange 12..13  # undo those file changes
```
The snapshots also appear in an *Ella snapshots* submenu in the GRUB boot menu (via grub-btrfs). To roll back, boot the snapshot you want, then make it the default and reboot:
```
sudo snapper -c root rollback 12
sudo systemctl reboot
```
`undochange` reverts individual files without rebooting.

### Multimedia codecs
Open *Install Multimedia Codecs* from the app menu (or run `ella-codecs`). It enables RPM Fusion and swaps `ffmpeg-free` for full `ffmpeg`.

### NVIDIA
Not set up by default. After `ella-codecs`: `sudo dnf install akmod-nvidia`, wait for the module to build, then reboot. With Secure Boot on, enroll a key first (`kmodgenca` + `mokutil --import`) or the module won't load.

### Pre-installed apps
- Firefox
- KDE Plasma
- Dolphin (file manager)
- Kate (text editor)
- Ark (archive manager)
- Spectacle (screenshots)
- Konsole terminal
- Gwenview (image viewer)
- Celluloid and mpv (media players)
- GParted and smartmontools
- Gnote
- KDE Discover software center
- Flatpak (Flathub enabled)
- Podman and Distrobox
- neovim
- btop
- fastfetch

### Pre-installed dev tools
- gcc
- gcc-c++
- clang
- clang-tools-extra
- cmake
- ninja-build
- make
- gdb
- lldb
- valgrind
- git
- curl
- wget
- pkgconf-pkg-config
- openssl-devel
- python3
- python3-pip
- python3-devel

### License
[MIT](LICENSE)

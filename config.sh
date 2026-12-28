#!/bin/bash

set -euxo pipefail

test -f /.kconfig && . /.kconfig
test -f /.profile && . /.profile

: "${kiwi_iname:=Ella}"
echo "Configure image: [$kiwi_iname]..."

/usr/libexec/ella-branding

# Textual TUI framework for the installer (Python 3 and pip are in the image).
# Pinned for reproducible builds; installed to the system site-packages so
# /usr/bin/python3 finds it without extra path setup.
python3 -m pip install --break-system-packages --no-cache-dir "textual==8.2.8"
python3 -c "import textual" || { echo "ERROR: textual failed to install" >&2; exit 1; }

fetch_verified() {
  local url=$1 out=$2 sha=$3 tmp
  tmp=$(mktemp)
  if ! curl -fsSL "$url" -o "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  if ! printf '%s  %s\n' "$sha" "$tmp" | sha256sum -c -; then
    rm -f "$tmp"
    return 1
  fi
  install -m 0644 "$tmp" "$out"
  rm -f "$tmp"
}

echo 'nameserver 1.1.1.1' >/etc/resolv.conf
# Flathub remote.
mkdir -p /etc/flatpak/remotes.d
fetch_verified \
  https://dl.flathub.org/repo/flathub.flatpakrepo \
  /etc/flatpak/remotes.d/flathub.flatpakrepo \
  3371dd250e61d9e1633630073fefda153cd4426f72f4afa0c3373ae2e8fea03a

systemctl enable \
  plasmalogin.service \
  NetworkManager \
  bluetooth \
  power-profiles-daemon \
  firewalld \
  cups.socket \
  fstrim.timer \
  snapper-cleanup.timer \
  ella-snapper-setup.service \
  ella-installer.service \
  ella-btrfs-scrub.timer \
  ella-branding.service \
  ella-branding.path

for lnf in /usr/share/plasma/look-and-feel/*/contents/defaults; do
  [ -f "$lnf" ] || continue
  grep -q '^\[Wallpaper\]' "$lnf" || continue
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    kwriteconfig6 --file "$lnf" --group Wallpaper --key Image Ella
  else
    sed -i '/^\[Wallpaper\]/,/^\[/ s|^Image=.*|Image=Ella|' "$lnf"
  fi
done

sq="'"
dq='"'
for js in /usr/share/plasma/look-and-feel/*/contents/plasmoidsetupscripts/org.kde.plasma.kick*.js; do
  [ -f "$js" ] || continue
  if grep -Eq "writeConfig\([${dq}${sq}]icon[${dq}${sq}]" "$js"; then
    sed -i --follow-symlinks -E "s/(writeConfig\([${dq}${sq}]icon[${dq}${sq}] *, *)[${dq}${sq}][^${dq}${sq}]*[${dq}${sq}]/\1\"ella\"/" "$js"
  else
    printf '\napplet.currentConfigGroup = ["General"];\napplet.writeConfig("icon", "ella");\n' >>"$js"
  fi
done

for d in /usr/share/plymouth/themes/spinner /usr/share/plymouth/themes/bgrt; do
  if [ -e "$d/watermark.png" ] || [ -L "$d/watermark.png" ] || [ "$d" = /usr/share/plymouth/themes/spinner ]; then
    mkdir -p "$d"
    rm -f "$d/watermark.png"
    install -m 0644 /usr/share/ella/plymouth-watermark.png "$d/watermark.png"
  fi
done

# Fluent icon theme (vinceliuice/Fluent-icon-theme, GPL-3.0), pinned; default for Plasma.
fluent_rev=c8a244f571ef8fb47812bdc9dbce76546cedce69
fluent_sha=07b6b593ab557e07f0a7cdb232cda99214af13fb74ad6ce1e77d666057647767
fluent_tmp=$(mktemp -d)
fluent_tgz=$(mktemp)
fetch_verified "https://codeload.github.com/vinceliuice/Fluent-icon-theme/tar.gz/${fluent_rev}" "$fluent_tgz" "$fluent_sha"
tar -xz -C "$fluent_tmp" --strip-components=1 -f "$fluent_tgz"
rm -f "$fluent_tgz"
(cd "$fluent_tmp" && ./install.sh -d /usr/share/icons)
rm -rf "$fluent_tmp"
if command -v kwriteconfig6 >/dev/null 2>&1; then
  kwriteconfig6 --file /etc/xdg/kdeglobals --group Icons --key Theme Fluent-dark
else
  printf '\n[Icons]\nTheme=Fluent-dark\n' >>/etc/xdg/kdeglobals
fi
# Plasma applies the look-and-feel defaults at first login (into ~/.config/kdedefaults),
# which override /etc/xdg/kdeglobals, so the icon theme must be set there as well.
for lnf in /usr/share/plasma/look-and-feel/*/contents/defaults; do
  [ -f "$lnf" ] || continue
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    kwriteconfig6 --file "$lnf" --group kdeglobals --group Icons --key Theme Fluent-dark
  elif grep -q '^\[kdeglobals\]\[Icons\]' "$lnf"; then
    sed -i '/^\[kdeglobals\]\[Icons\]/,/^\[/ s|^Theme=.*|Theme=Fluent-dark|' "$lnf"
  else
    printf '\n[kdeglobals][Icons]\nTheme=Fluent-dark\n' >>"$lnf"
  fi
done

if command -v kwriteconfig6 >/dev/null 2>&1; then
  kwriteconfig6 --file /etc/xdg/kdeglobals --group General --key TerminalApplication konsole
  kwriteconfig6 --file /etc/xdg/kdeglobals --group General --key TerminalService konsole.desktop
else
  printf '\n[General]\nTerminalApplication=konsole\nTerminalService=konsole.desktop\n' \
    >>/etc/xdg/kdeglobals
fi

# Ella Menu (xenxaarn/menu-11-next), the default launcher.
menu_rev=3ee9177fa7f4943e4a6226f29603b385718b40ed
menu_sha=6180565e572d2350b7e65b00fc706cecfac45f4428619bd185f7dc9bbdb0ab20
menu_tmp=$(mktemp -d)
menu_tgz=$(mktemp)
fetch_verified "https://codeload.github.com/xenxaarn/menu-11-next/tar.gz/${menu_rev}" "$menu_tgz" "$menu_sha"
tar -xz -C "$menu_tmp" --strip-components=1 -f "$menu_tgz"
rm -f "$menu_tgz"
menu_dir=/usr/share/plasma/plasmoids/org.ella.menu
install -d "$menu_dir"
cp -r "$menu_tmp/metadata.json" "$menu_tmp/contents" "$menu_tmp/NOTICE.md" "$menu_dir/"
rm -rf "$menu_tmp"
{ grep -rlFZ 'org.kde.plasma.kickoff' /usr/share/plasma --include='*.js' || true; } |
  while IFS= read -r -d '' js; do
    case $js in */plasmoidsetupscripts/*) continue ;; esac
    sed -i --follow-symlinks 's/org\.kde\.plasma\.kickoff/org.ella.menu/g' "$js"
  done
for lnf in /usr/share/plasma/look-and-feel/*/contents; do
  [ -d "$lnf" ] || continue
  mkdir -p "$lnf/plasmoidsetupscripts"
  printf 'applet.currentConfigGroup = ["General"];\napplet.writeConfig("icon", "ella");\n' \
    >"$lnf/plasmoidsetupscripts/org.ella.menu.js"
done

# Bootable snapshots: grub-btrfs adds a snapshots submenu to GRUB (GPL-3.0), pinned.
grub_btrfs_rev=38cd2fa419e4c1c0f1e345a374b37c040c170047
grub_btrfs_sha=6d6a080383ac1c3eac8f0d3c9b298f3b61891c0460f517029aba994c507ce69a
grub_btrfs_tmp=$(mktemp -d)
grub_btrfs_tgz=$(mktemp)
fetch_verified "https://codeload.github.com/Antynea/grub-btrfs/tar.gz/${grub_btrfs_rev}" "$grub_btrfs_tgz" "$grub_btrfs_sha"
tar -xz -C "$grub_btrfs_tmp" --strip-components=1 -f "$grub_btrfs_tgz"
rm -f "$grub_btrfs_tgz"
make -C "$grub_btrfs_tmp" install GRUB_UPDATE_EXCLUDE=true
rm -rf "$grub_btrfs_tmp"
sed -i \
  -e 's|^#\?GRUB_BTRFS_MKCONFIG=.*|GRUB_BTRFS_MKCONFIG=/usr/bin/grub2-mkconfig|' \
  -e 's|^#\?GRUB_BTRFS_GRUB_DIRNAME=.*|GRUB_BTRFS_GRUB_DIRNAME="/boot/grub2"|' \
  -e 's|^#\?GRUB_BTRFS_SCRIPT_CHECK=.*|GRUB_BTRFS_SCRIPT_CHECK=grub2-script-check|' \
  -e 's|^#\?GRUB_BTRFS_ENABLE_CRYPTODISK=.*|GRUB_BTRFS_ENABLE_CRYPTODISK="false"|' \
  /etc/default/grub-btrfs/config
for expected in \
  'GRUB_BTRFS_MKCONFIG=/usr/bin/grub2-mkconfig' \
  'GRUB_BTRFS_GRUB_DIRNAME="/boot/grub2"' \
  'GRUB_BTRFS_SCRIPT_CHECK=grub2-script-check' \
  'GRUB_BTRFS_ENABLE_CRYPTODISK="false"'; do
  grep -qxF "$expected" /etc/default/grub-btrfs/config
done
systemctl enable grub-btrfsd.service

rm -f /etc/resolv.conf
ln -sf ../run/systemd/resolve/stub-resolv.conf /etc/resolv.conf

# Keep the installed system graphical.
systemctl set-default graphical.target

rm -f /etc/machine-id
echo 'uninitialized' >/etc/machine-id
rm -f /var/lib/systemd/random-seed

echo "GRUB_DEFAULT=saved" >>/etc/default/grub
echo "GRUB_DISABLE_SUBMENU=true" >>/etc/default/grub
echo "GRUB_DISABLE_RECOVERY=true" >>/etc/default/grub

passwd -d root
passwd -l root

touch /var/lib/rpm/.updated
touch /var/lib/rpm/.rpmdb

# The live boot is headless (multi-user.target): the installer service takes the
# console straight away. The installer sets graphical.target in the *installed*
# system during configuration, so the installed machine still starts Plasma.
systemctl set-default multi-user.target

chmod 0755 /usr/bin/ella-install /usr/bin/ella-codecs /usr/libexec/ella-branding /usr/libexec/ella/installer-launch /usr/libexec/ella/snapper-dnf /usr/libexec/ella/snapper-setup
echo "Ella image configuration complete"

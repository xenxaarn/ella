#!/bin/bash

set -euxo pipefail

test -f /.kconfig && . /.kconfig
test -f /.profile && . /.profile

: "${kiwi_iname:=Ella}"
echo "Configure image: [$kiwi_iname]..."

/usr/libexec/ella-branding

echo 'nameserver 1.1.1.1' >/etc/resolv.conf
# Flathub remote.
mkdir -p /etc/flatpak/remotes.d
curl -fsSL https://dl.flathub.org/repo/flathub.flatpakrepo -o /etc/flatpak/remotes.d/flathub.flatpakrepo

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
  ella-autoinstall.service \
  ella-btrfs-scrub.timer \
  ella-branding.service \
  ella-branding.path

for lnf in /usr/share/plasma/look-and-feel/*/contents/defaults; do
  [ -f "$lnf" ] || continue
  grep -q '^\[Wallpaper\]' "$lnf" || continue
  sed -i '/^\[Wallpaper\]/,/^\[/ s|^Image=.*|Image=Ella|' "$lnf"
  grep -q '^Image=Ella$' "$lnf" || printf '\n[Wallpaper]\nImage=Ella\n' >>"$lnf"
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
fluent_tmp=$(mktemp -d)
curl -fsSL "https://codeload.github.com/vinceliuice/Fluent-icon-theme/tar.gz/${fluent_rev}" |
  tar -xz -C "$fluent_tmp" --strip-components=1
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
  if grep -q '^\[kdeglobals\]\[Icons\]' "$lnf"; then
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
menu_tmp=$(mktemp -d)
curl -fsSL "https://codeload.github.com/xenxaarn/menu-11-next/tar.gz/${menu_rev}" |
  tar -xz -C "$menu_tmp" --strip-components=1
menu_dir=/usr/share/plasma/plasmoids/org.ella.menu
install -d "$menu_dir"
cp -r "$menu_tmp/metadata.json" "$menu_tmp/contents" "$menu_tmp/NOTICE.md" "$menu_dir/"
rm -rf "$menu_tmp"
{ grep -rlF 'org.kde.plasma.kickoff' /usr/share/plasma --include='*.js' || true; } |
  while read -r js; do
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
grub_btrfs_tmp=$(mktemp -d)
curl -fsSL "https://codeload.github.com/Antynea/grub-btrfs/tar.gz/${grub_btrfs_rev}" |
  tar -xz -C "$grub_btrfs_tmp" --strip-components=1
make -C "$grub_btrfs_tmp" install GRUB_UPDATE_EXCLUDE=true
rm -rf "$grub_btrfs_tmp"
# Point grub-btrfs at Fedora's GRUB names/locations and allow encrypted roots.
sed -i \
  -e 's|^#\?GRUB_BTRFS_MKCONFIG=.*|GRUB_BTRFS_MKCONFIG=/usr/bin/grub2-mkconfig|' \
  -e 's|^#\?GRUB_BTRFS_GRUB_DIRNAME=.*|GRUB_BTRFS_GRUB_DIRNAME="/boot/grub2"|' \
  -e 's|^#\?GRUB_BTRFS_SCRIPT_CHECK=.*|GRUB_BTRFS_SCRIPT_CHECK=grub2-script-check|' \
  -e 's|^#\?GRUB_BTRFS_ENABLE_CRYPTODISK=.*|GRUB_BTRFS_ENABLE_CRYPTODISK="true"|' \
  /etc/default/grub-btrfs/config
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

# Anaconda stays installed (the live boot needs it) but never shows a launcher.
for f in /usr/share/applications/liveinst.desktop /usr/share/applications/org.fedoraproject.AnacondaInstaller.desktop; do
  if [ -f "$f" ]; then
    sed -i "/^NoDisplay=/d; /^\[Desktop Entry\]/a NoDisplay=true" "$f"
  fi
done

chmod 0755 /usr/bin/ella-install /usr/bin/ella-codecs /usr/libexec/ella/autoinstall
echo "Ella image configuration complete"

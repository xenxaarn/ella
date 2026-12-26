#!/usr/bin/env bash
# Unit tests for the pure parts of ella-install (helpers and unattended config
# parsing). Needs only bash; nothing touches disks. Run: ./tools/test-installer.sh
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
# shellcheck source=../root/usr/bin/ella-install
source root/usr/bin/ella-install
set +e +E # the installer sets -e; the tests check exit codes themselves

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pass=0
fail=0

ok() { pass=$((pass + 1)); }
bad() {
  fail=$((fail + 1))
  echo "FAIL: $1" >&2
}
eq() { if [[ $2 == "$3" ]]; then ok; else bad "$1: got '$2', want '$3'"; fi; }
yes() { if "$@" >/dev/null 2>&1; then ok; else bad "should succeed: $*"; fi; }
no() { if "$@" >/dev/null 2>&1; then bad "should fail: $*"; else ok; fi; }

# Stand-ins for things that need a live system.
list_disks() { printf '%-16s %9s  %s [%s]\n' /dev/vda 20G QEMU virtio /dev/vdb 32G QEMU virtio; }
detect_keyboard() { echo us; }

# Run load_config + apply_config on $1 in a subshell and print the results.
run_cfg() {
  (
    # shellcheck disable=SC2034 # read by apply_config
    NEW_HOSTNAME=ella TZ_NAME=UTC KB_LAYOUT="" ENCRYPT=0
    load_config "$1" && apply_config && echo "$DISK|$NEW_USER|$NEW_HOSTNAME|$ENCRYPT|$LUKS_SAME|$LUKS_PASS|$KB_LAYOUT|$AFTER|$CMDLINE_EXTRA|$USER_PASS"
  ) 2>/dev/null
}
cfg() { # cfg NAME line... -> path of a config file
  local f=$tmp/$1
  shift
  printf '%s\n' "$@" >"$f"
  echo "$f"
}

# --- helpers
eq part_path_sda "$(part_path /dev/sda 2)" /dev/sda2
eq part_path_nvme "$(part_path /dev/nvme0n1 3)" /dev/nvme0n1p3
eq part_path_vda "$(part_path /dev/vda 1)" /dev/vda1
yes valid_hostname ella
yes valid_hostname my-pc1
no valid_hostname -bad
no valid_hostname bad-
no valid_hostname Upper
no valid_hostname ""
yes valid_username alex
yes valid_username a_b-1
no valid_username Alex
no valid_username 1abc
no valid_username root
no valid_username ""

# --- unattended config
base=(USERNAME=alex PASSWORD='pa=ss word' ERASE=yes)
# two usable disks + DISK=auto must be refused
list_disks() { printf '%-16s %9s  %s [%s]\n' /dev/vda 20G QEMU virtio; }
eq auto_single "$(run_cfg "$(cfg b "${base[@]}")")" "/dev/vda|alex|ella|0|1||us|none||pa=ss word"
eq explicit_disk "$(run_cfg "$(cfg c "${base[@]}" DISK=/dev/vda)")" "/dev/vda|alex|ella|0|1||us|none||pa=ss word"
eq luks_same "$(run_cfg "$(cfg d "${base[@]}" ENCRYPT=1)")" "/dev/vda|alex|ella|1|1|pa=ss word|us|none||pa=ss word"
eq luks_sep "$(run_cfg "$(cfg e "${base[@]}" ENCRYPT=1 LUKS_PASSPHRASE=disk-pass)")" "/dev/vda|alex|ella|1|0|disk-pass|us|none||pa=ss word"
eq extras "$(run_cfg "$(cfg f "${base[@]}" AFTER=poweroff 'CMDLINE_EXTRA=console=ttyS0 loglevel=7' HOSTNAME=box KEYBOARD=de '# comment' '')")" "/dev/vda|alex|box|0|1||de|poweroff|console=ttyS0 loglevel=7|pa=ss word"

list_disks() { printf '%-16s %9s  %s [%s]\n' /dev/vda 20G QEMU virtio /dev/vdb 32G QEMU virtio; }
no bash -c "$(declare -f run_cfg load_config apply_config valid_username valid_hostname list_disks detect_keyboard die); \
  MIN_DISK_GIB=16 NEW_HOSTNAME=ella TZ_NAME=UTC KB_LAYOUT='' ENCRYPT=0; \
  load_config '$(cfg g "${base[@]}")' && apply_config"
eq two_disks_explicit "$(run_cfg "$(cfg h "${base[@]}" DISK=/dev/vdb)")" "/dev/vdb|alex|ella|0|1||us|none||pa=ss word"

# --- config that must be rejected
neg() { # neg NAME line...
  local out
  out=$(run_cfg "$(cfg "$@")")
  eq "reject_$1" "$out" ""
}
neg no_erase USERNAME=alex PASSWORD=x DISK=/dev/vda
neg erase_no USERNAME=alex PASSWORD=x ERASE=no DISK=/dev/vda
neg no_user PASSWORD=x ERASE=yes DISK=/dev/vda
neg bad_user USERNAME=root PASSWORD=x ERASE=yes DISK=/dev/vda
neg no_pass USERNAME=alex ERASE=yes DISK=/dev/vda
neg empty_pass USERNAME=alex PASSWORD= ERASE=yes DISK=/dev/vda
neg unknown_key "${base[@]}" FOO=bar DISK=/dev/vda
neg no_equals "${base[@]}" DISK=/dev/vda junk
neg bad_disk "${base[@]}" DISK=/dev/sdz
neg live_disk "${base[@]}" DISK=/dev/sr0
neg bad_encrypt "${base[@]}" ENCRYPT=2 DISK=/dev/vda
neg bad_after "${base[@]}" AFTER=explode DISK=/dev/vda
neg bad_tz "${base[@]}" TIMEZONE=Mars/Base DISK=/dev/vda
neg bad_host "${base[@]}" HOSTNAME=-x DISK=/dev/vda
neg bad_locale "${base[@]}" 'LOCALE=en US' DISK=/dev/vda
neg bad_kb "${base[@]}" 'KEYBOARD=us"; rm' DISK=/dev/vda
neg cmd_pipe "${base[@]}" 'CMDLINE_EXTRA=a|b' DISK=/dev/vda
neg cmd_quote "${base[@]}" 'CMDLINE_EXTRA=a"b' DISK=/dev/vda
no bash -c "$(declare -f load_config die); load_config '$tmp/does-not-exist'"

# errors must never echo the password
leak=$(
  (
    load_config "$(cfg i USERNAME=root PASSWORD=hunter2 ERASE=yes FOO=bar)"
  ) 2>&1
)
if [[ $leak == *hunter2* ]]; then bad "password leaked in an error message"; else ok; fi

# --- argument parsing
no bash -c "$(declare -f parse_args die usage); UNATTENDED=0 CONFIG=''; parse_args --unattended"
no bash -c "$(declare -f parse_args die usage); UNATTENDED=0 CONFIG=''; parse_args --bogus"
yes bash -c "$(declare -f parse_args die usage); UNATTENDED=0 CONFIG=''; parse_args --unattended --config /x"

# --- cleanup must not unmount a pre-existing target before formatting
cleanup_log=$tmp/cleanup-umount.log
rm -f "$cleanup_log"
(
  mountpoint() { return 0; }
  findmnt() { return 1; }
  umount() { printf 'umount\n' >>"$cleanup_log"; }
  main --help >/dev/null 2>&1
)
if [[ -s $cleanup_log ]]; then
  bad "cleanup unmounted the target during --help"
else
  ok
fi

rm -f "$cleanup_log"
(
  export CLEANUP_TARGET=1
  mountpoint() { return 0; }
  findmnt() { return 1; }
  umount() { printf 'umount\n' >>"$cleanup_log"; }
  cleanup
)
if grep -qx 'umount' "$cleanup_log"; then
  ok
else
  bad "cleanup did not unmount an authorized target"
fi

echo "installer tests: $pass passed, $fail failed"
((fail == 0))

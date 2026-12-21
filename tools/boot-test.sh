#!/usr/bin/env bash
# Boot-test an Ella ISO in QEMU: boot the live ISO, install it unattended onto a
# blank disk, then boot the installed system and wait for the graphical target.
#
#   tools/boot-test.sh ISO [uefi|uefi-nosb|bios|diag]   (default: uefi, Secure Boot on)
#
# If the live system does not start the installer, a diagnostic boot follows: the
# ISO's own kernel and initrd are booted directly with a serial console, so the
# log shows what the live system did. 'diag' runs only that.
#
# Needs qemu-system-x86_64, qemu-img and (for UEFI) OVMF firmware. Uses KVM if
# /dev/kvm is writable, otherwise slow software emulation (raise the timeouts).
# The VM gets 4 GiB RAM, matching the README's recommendation.
# Serial logs and screenshots (PNG, taken every few minutes and on failure) are
# kept in $WORK (default: a temp dir) for debugging.
set -euo pipefail

iso=${1:?usage: boot-test.sh ISO [uefi|uefi-nosb|bios]}
mode=${2:-uefi}
START_TIMEOUT=${START_TIMEOUT:-} # live ISO up and installer started (default: 600s with KVM, 2400s without)
INSTALL_TIMEOUT=${INSTALL_TIMEOUT:-1800}
BOOT_TIMEOUT=${BOOT_TIMEOUT:-900}
RAM_MB=${RAM_MB:-4096}
KVM_REQUIRED=${KVM_REQUIRED:-0}
WORK=${WORK:-$(mktemp -d)}
mkdir -p "$WORK"
[[ -f $iso ]] || {
  echo "no such ISO: $iso" >&2
  exit 2
}

# ---- firmware
code="" vars=""
case $mode in
uefi | uefi-nosb)
  if [[ $mode == uefi ]]; then
    pairs=("/usr/share/OVMF/OVMF_CODE_4M.secboot.fd:/usr/share/OVMF/OVMF_VARS_4M.ms.fd"
      "/usr/share/edk2/ovmf/OVMF_CODE.secboot.fd:/usr/share/edk2/ovmf/OVMF_VARS.secboot.fd")
  else
    pairs=("/usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd"
      "/usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd")
  fi
  for pair in "${pairs[@]}"; do
    if [[ -f ${pair%%:*} && -f ${pair##*:} ]]; then
      code=${pair%%:*}
      vars=${pair##*:}
      break
    fi
  done
  code=${OVMF_CODE:-$code}
  vars=${OVMF_VARS:-$vars}
  [[ -f $code && -f $vars ]] || {
    echo "OVMF firmware not found; set OVMF_CODE and OVMF_VARS" >&2
    exit 2
  }
  ;;
bios | diag) ;;
*)
  echo "unknown mode: $mode" >&2
  exit 2
  ;;
esac

# ---- common QEMU arguments
if [[ -w /dev/kvm ]]; then
  accel=(-accel kvm -cpu host)
  START_TIMEOUT=${START_TIMEOUT:-600}
else
  if [[ $KVM_REQUIRED == 1 ]]; then
    {
      echo "FAIL ($mode): /dev/kvm is not writable and KVM_REQUIRED=1."
      ls -l /dev/kvm 2>&1 || true
      id
    } >"$WORK/summary.txt" 2>&1
    echo "FAIL ($mode): /dev/kvm is not writable and KVM_REQUIRED=1." >&2
    echo "  Boot tests under software emulation take hours and time out; fix the runner instead." >&2
    echo "  Locally: unset KVM_REQUIRED (or set 0) to fall back to slow emulation." >&2
    exit 3
  fi
  accel=(-accel tcg -cpu max)
  START_TIMEOUT=${START_TIMEOUT:-2400}
  echo "warning: no /dev/kvm, using slow emulation (raise the timeouts)" >&2
fi
base=(qemu-system-x86_64 -machine "q35,smm=on" -m "$RAM_MB" -smp 2 "${accel[@]}"
  -display none -vga std -nic none -no-reboot -monitor "unix:$WORK/mon.sock,server,nowait")
if [[ $mode != bios && $mode != diag ]]; then
  cp "$vars" "$WORK/vars.fd"
  base+=(-global "driver=cfi.pflash01,property=secure,value=on"
    -drive "if=pflash,format=raw,unit=0,file=$code,readonly=on"
    -drive "if=pflash,format=raw,unit=1,file=$WORK/vars.fd")
fi
command -v qemu-img >/dev/null || { echo "qemu-img not found" >&2; exit 2; }
qemu-system-x86_64 --version | head -n 1
echo "    accel: ${accel[*]}  ram: ${RAM_MB}M  start timeout: ${START_TIMEOUT}s"
command -v xorriso >/dev/null || echo "    warning: xorriso missing, the diagnostic boot will be skipped" >&2
qemu-img create -q -f qcow2 "$WORK/disk.qcow2" 20G
disk=(-drive "file=$WORK/disk.qcow2,if=none,id=d0,format=qcow2" -device "virtio-blk-pci,drive=d0,bootindex=1")

# ---- unattended config, handed over as a systemd credential (SMBIOS OEM string)
cat >"$WORK/install.conf" <<CONF
USERNAME=ella
PASSWORD=ella-ci-test
ERASE=yes
DISK=auto
AFTER=poweroff
CMDLINE_EXTRA=console=ttyS0 loglevel=7 systemd.show_status=1
CONF
cred=$(base64 -w0 "$WORK/install.conf")

pid=""
cleanup() {
  if [[ -n $pid ]] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    for _ in {1..10}; do
      kill -0 "$pid" 2>/dev/null || return 0
      sleep 0.5
    done
    kill -9 "$pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT

# shot NAME: save the guest screen as $WORK/NAME.png via the QEMU monitor.
shot() {
  [[ -S $WORK/mon.sock ]] || return 0
  python3 - "$WORK/mon.sock" "$WORK/$1" <<'PYEOF' || echo "warning: screenshot $1 failed" >&2
import os, socket, struct, sys, time, zlib
sock, base = sys.argv[1], sys.argv[2]
s = socket.socket(socket.AF_UNIX)
s.settimeout(10)
s.connect(sock)
time.sleep(0.3)
s.recv(65536)
s.sendall(f"screendump {base}.ppm\n".encode())
time.sleep(2)
with open(base + ".ppm", "rb") as f:
    d = f.read()
i = 0
tokens = []
while len(tokens) < 4:
    while i < len(d) and d[i] in b" \t\r\n":
        i += 1
    if i < len(d) and d[i] == 35:
        while i < len(d) and d[i] != 10:
            i += 1
        continue
    j = i
    while j < len(d) and d[j] not in b" \t\r\n":
        j += 1
    if j == i:
        raise ValueError("truncated ppm header")
    tokens.append(d[i:j])
    i = j
if tokens[0] != b"P6" or tokens[3] != b"255":
    raise ValueError("unsupported ppm format")
w, h = int(tokens[1]), int(tokens[2])
px = d[i + 1:]
if len(px) != w * h * 3:
    raise ValueError("truncated ppm data")
raw = b"".join(b"\0" + px[y * w * 3:(y + 1) * w * 3] for y in range(h))
def chunk(t, b):
    return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b) & 0xFFFFFFFF)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
with open(base + ".png", "wb") as f:
    f.write(png)
os.remove(base + ".ppm")
PYEOF
}

# wait_for LOG TIMEOUT REGEX [REGEX...]: succeed when all patterns appear in LOG,
# fail when QEMU exits first (after a last look at the log) or on timeout.
phase=p1
wait_for() {
  local log=$1 timeout=$2 re missing t=0
  shift 2
  while ((t < timeout)); do
    missing=0
    for re in "$@"; do grep -aqE "$re" "$log" 2>/dev/null || missing=1; done
    ((missing)) || return 0
    if ! kill -0 "$pid" 2>/dev/null; then
      for re in "$@"; do grep -aqE "$re" "$log" 2>/dev/null || return 1; done
      return 0
    fi
    sleep 5
    t=$((t + 5))
    if ((t % 180 == 0)); then shot "${phase}-${t}s"; fi
  done
  return 1
}

# diag_boot: boot the ISO's kernel and initrd directly (SeaBIOS, so no Secure Boot
# check) with the console on the serial port, and print what the live system did.
diag_boot() {
  local d=$WORK/isoboot cfg line kpath ipath cmd
  echo "==> diagnostic boot (kernel and initrd from the ISO, serial console on)"
  command -v xorriso >/dev/null || {
    echo "    xorriso is not installed, skipping" >&2
    return 0
  }
  mkdir -p "$d"
  xorriso -osirrox on -indev "$iso" -extract /boot "$d" >/dev/null 2>&1 || {
    echo "    could not read /boot from the ISO" >&2
    return 0
  }
  cfg=$(find "$d" -name grub.cfg | head -n 1)
  [[ -n $cfg ]] || {
    echo "    no grub.cfg in the ISO" >&2
    return 0
  }
  line=$(grep -m1 -E '^[[:space:]]*linux[[:space:]]' "$cfg" || true)
  kpath=$(awk '{ print $2 }' <<<"$line" | sed 's/^([^)]*)//')
  ipath=$(grep -m1 -E '^[[:space:]]*initrd[[:space:]]' "$cfg" | awk '{ print $2 }' | sed 's/^([^)]*)//' || true)
  cmd=$(awk '{ $1 = ""; $2 = ""; sub(/^ +/, ""); print }' <<<"$line")
  if [[ ! -f $d${kpath#/boot} || ! -f $d${ipath#/boot} ]]; then
    echo "    kernel/initrd from grub.cfg not found in the ISO: '$kpath' '$ipath'" >&2
    return 0
  fi
  echo "    kernel command line: $cmd"
  qemu-img create -q -f qcow2 "$WORK/diag.qcow2" 20G
  phase=diag
  qemu-system-x86_64 -machine q35 -m "$RAM_MB" -smp 2 "${accel[@]}" -display none -vga std -nic none \
    -no-reboot -monitor "unix:$WORK/mon.sock,server,nowait" \
    -kernel "$d${kpath#/boot}" -initrd "$d${ipath#/boot}" \
    -append "$cmd console=ttyS0 loglevel=7 systemd.show_status=1" \
    -drive "file=$WORK/diag.qcow2,if=none,id=d0,format=qcow2" -device virtio-blk-pci,drive=d0 \
    -drive "file=$iso,media=cdrom,readonly=on,if=none,id=cd0" -device ide-cd,drive=cd0 \
    -smbios "type=11,value=io.systemd.credential.binary:ella.autoinstall=$cred" \
    -serial "file:$WORK/diag.log" &
  pid=$!
  wait_for "$WORK/diag.log" "${DIAG_TIMEOUT:-420}" 'ELLA-AUTOINSTALL: (start|OK|FAILED)' || true
  shot diag-end
  cleanup
  pid=""
  local clean
  clean=$(sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' "$WORK/diag.log" | tr -d '\r\000')
  echo "--- diagnostic boot: lines mentioning ella, failures, emergency mode, targets"
  grep -aiE 'ella|fail|emergency|dracut|panic|Reached target|login:' <<<"$clean" | tail -n 60 || true
  echo "--- diagnostic boot: last 80 lines"
  tail -n 80 <<<"$clean"
}

fail() {
  shot "${phase}-fail"
  {
    echo "FAIL ($mode) in phase $phase: $1"
    echo
    echo "--- error lines from $2"
    grep -aiE 'error|fail|die|cannot|not found|no such|panic|missing' "$2" | tail -n 25 || true
    [[ -s $WORK/qemu-$phase.err ]] && { echo; echo "--- QEMU stderr"; tail -n 30 "$WORK/qemu-$phase.err"; }
    echo
    echo "--- last 60 lines of $2"
    tail -n 60 "$2" || true
  } >"$WORK/summary.txt" 2>&1
  echo "FAIL ($mode): $1" >&2
  echo "--- last lines of $2" >&2
  tail -n 60 "$2" >&2 || true
  if [[ $phase == p1 ]]; then
    cleanup
    pid=""
    diag_boot || true
    if [[ -f $WORK/diag.log ]]; then
      {
        echo
        echo "--- diagnostic boot (kernel direct, serial console)"
        sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' "$WORK/diag.log" | tr -d '\r\000' |
          grep -aiE 'ella|fail|emergency|dracut|panic|error' | tail -n 40 || true
      } | tee -a "$WORK/summary.txt" >&2
    fi
  fi
  echo "logs kept in $WORK" >&2
  exit 1
}

if [[ $mode == diag ]]; then
  diag_boot
  exit 0
fi

# ---- phase 1: live ISO -> unattended install
echo "==> [$mode] phase 1: boot the ISO and install (timeout ${INSTALL_TIMEOUT}s)"
"${base[@]}" "${disk[@]}" \
  -drive "file=$iso,media=cdrom,readonly=on,if=none,id=cd0" -device "ide-cd,drive=cd0,bootindex=0" \
  -smbios "type=11,value=io.systemd.credential.binary:ella.autoinstall=$cred" \
  -serial "file:$WORK/install.log" >"$WORK/qemu-p1.err" 2>&1 &
: >"$WORK/install.log"
pid=$!
wait_for "$WORK/install.log" "$START_TIMEOUT" 'ELLA-AUTOINSTALL: start' ||
  fail "the installer did not start within ${START_TIMEOUT}s: the live ISO did not boot, or ella-autoinstall.service did not find the config (see the screenshots)" "$WORK/install.log"
echo "    live system is up, installer started"
wait_for "$WORK/install.log" "$INSTALL_TIMEOUT" 'ELLA-AUTOINSTALL: (OK|FAILED)' ||
  fail "no install result within ${INSTALL_TIMEOUT}s" "$WORK/install.log"
grep -aq 'ELLA-AUTOINSTALL: OK' "$WORK/install.log" || fail "installer reported failure" "$WORK/install.log"
# AFTER=poweroff: QEMU exits by itself.
for _ in {1..24}; do
  kill -0 "$pid" 2>/dev/null || break
  sleep 5
done
cleanup
wait "$pid" 2>/dev/null || true
pid=""
echo "    installed OK"

# ---- phase 2: boot the installed system (no ISO)
phase=p2
echo "==> [$mode] phase 2: boot the installed system (timeout ${BOOT_TIMEOUT}s)"
probe=$(base64 -w0 <<'UNIT'
[Unit]
Description=Ella CI boot probe
[Service]
Type=simple
ExecStart=/bin/sh -c 'for i in $$(seq 60); do sleep 5; if systemctl -q is-active graphical.target && systemctl -q is-active display-manager.service; then echo "ELLA-BOOT: OK" >/dev/ttyS0; exit 0; fi; done; { echo "ELLA-BOOT: error, no graphical session"; systemctl get-default; systemctl --no-pager list-jobs; systemctl --no-pager --failed; systemctl --no-pager status display-manager.service; echo "ELLA-BOOT: FAILED"; } >/dev/ttyS0 2>&1'
UNIT
)
dropin=$(printf '[Unit]\nWants=ella-probe.service\n' | base64 -w0)

patterns=('ELLA-BOOT: (OK|FAILED)')
[[ $mode == uefi ]] && patterns+=('Secure boot enabled')
: >"$WORK/boot.log"
"${base[@]}" "${disk[@]}" -serial "file:$WORK/boot.log" \
  -smbios "type=11,value=io.systemd.credential.binary:systemd.extra-unit.ella-probe.service=$probe" \
  -smbios "type=11,value=io.systemd.credential.binary:systemd.unit-dropin.multi-user.target=$dropin" \
  >"$WORK/qemu-p2.err" 2>&1 &
pid=$!
wait_for "$WORK/boot.log" "$BOOT_TIMEOUT" "${patterns[@]}" ||
  fail "the installed system never reported back${patterns[1]:+ (or Secure Boot was off)}" "$WORK/boot.log"
grep -aq 'ELLA-BOOT: OK' "$WORK/boot.log" ||
  fail "installed system did not reach the graphical target" "$WORK/boot.log"
cleanup
pid=""
echo "PASS ($mode): installed and booted${patterns[1]:+ with Secure Boot enforced}"

#!/usr/bin/env python3
"""Unit tests for the Ella installer's pure parts and its Textual UI.

Tests the helper functions, unattended config parsing/validation, argument
parsing, and (if Textual is importable) the interactive UI flow with mocked
hardware detection. Nothing touches real disks.

Run: python3 tools/test-installer.py
"""

from __future__ import annotations

import os
import sys
import tempfile

# Make the bundled package importable regardless of install location.
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "root/usr/lib/python3/site-packages"))

from ella_installer import util  # noqa: E402
from ella_installer.install import (InstallerError, apply_config,  # noqa: E402
                                    load_config, parse_args)

passed = 0
failed = 0


def ok(name: str) -> None:
    global passed
    passed += 1


def bad(name: str, detail: str = "") -> None:
    global failed
    failed += 1
    print(f"FAIL: {name} {detail}", file=sys.stderr)


def eq(name: str, got, want) -> None:
    if got == want:
        ok(name)
    else:
        bad(name, f"got {got!r}, want {want!r}")


def raises(name: str, fn, *a, **k) -> bool:
    try:
        fn(*a, **k)
    except (InstallerError, SystemExit):
        ok(name)
        return True
    except Exception:
        bad(name, "raised unexpected exception")
        return False
    bad(name, "did not raise")
    return False


# ---- helpers ---------------------------------------------------------------
eq("part_path_sda", util.part_path("/dev/sda", 2), "/dev/sda2")
eq("part_path_nvme", util.part_path("/dev/nvme0n1", 3), "/dev/nvme0n1p3")
eq("part_path_vda", util.part_path("/dev/vda", 1), "/dev/vda1")

raises("valid_hostname_bad_dash_start", lambda: (_ for _ in ()).throw(
    InstallerError()) if not util.valid_hostname("-bad") else None)
if util.valid_hostname("ella"): ok("valid_hostname_ella")
else: bad("valid_hostname_ella")
if util.valid_hostname("my-pc1"): ok("valid_hostname_my-pc1")
else: bad("valid_hostname_my-pc1")
if not util.valid_hostname("-bad"): ok("valid_hostname_reject_dash_start")
else: bad("valid_hostname_reject_dash_start")
if not util.valid_hostname("bad-"): ok("valid_hostname_reject_dash_end")
else: bad("valid_hostname_reject_dash_end")
if not util.valid_hostname("Upper"): ok("valid_hostname_reject_upper")
else: bad("valid_hostname_reject_upper")
if not util.valid_hostname(""): ok("valid_hostname_reject_empty")
else: bad("valid_hostname_reject_empty")

if util.valid_username("alex"): ok("valid_username_alex")
else: bad("valid_username_alex")
if util.valid_username("a_b-1"): ok("valid_username_a_b-1")
else: bad("valid_username_a_b-1")
if not util.valid_username("Alex"): ok("valid_username_reject_upper")
else: bad("valid_username_reject_upper")
if not util.valid_username("1abc"): ok("valid_username_reject_digit_start")
else: bad("valid_username_reject_digit_start")
if not util.valid_username("root"): ok("valid_username_reject_root")
else: bad("valid_username_reject_root")
if not util.valid_username(""): ok("valid_username_reject_empty")
else: bad("valid_username_reject_empty")

# ---- unattended config -----------------------------------------------------
# Mock hardware detection so apply_config can resolve the disk.
_disks = [util.Disk("/dev/vda", 20 * 1024 ** 3, "QEMU", "virtio")]
util.list_disks = lambda: list(_disks)
util.detect_keyboard = lambda: "us"


def cfg_file(lines: list[str]) -> str:
    f = tempfile.NamedTemporaryFile("w", suffix=".conf", delete=False)
    f.write("\n".join(lines) + "\n")
    f.close()
    return f.name


def run_cfg(lines: list[str]) -> str:
    path = cfg_file(lines)
    try:
        c = apply_config(load_config(path))
        return "|".join([c.disk, c.new_user, c.new_hostname, str(int(c.encrypt)),
                         str(int(c.luks_same)), c.luks_pass, c.kb_layout,
                         c.after, c.cmdline_extra, c.user_pass])
    except InstallerError:
        return ""
    finally:
        os.unlink(path)


base = ["USERNAME=alex", "PASSWORD=pa=ss word", "ERASE=yes"]
eq("auto_single", run_cfg(base),
   "/dev/vda|alex|ella|0|1||us|none||pa=ss word")
eq("explicit_disk", run_cfg(base + ["DISK=/dev/vda"]),
   "/dev/vda|alex|ella|0|1||us|none||pa=ss word")
eq("luks_same", run_cfg(base + ["ENCRYPT=1"]),
   "/dev/vda|alex|ella|1|1|pa=ss word|us|none||pa=ss word")
eq("luks_sep", run_cfg(base + ["ENCRYPT=1", "LUKS_PASSPHRASE=disk-pass"]),
   "/dev/vda|alex|ella|1|0|disk-pass|us|none||pa=ss word")
eq("extras", run_cfg(base + ["AFTER=poweroff",
                             "CMDLINE_EXTRA=console=ttyS0 loglevel=7",
                             "HOSTNAME=box", "KEYBOARD=de", "# comment", ""]),
   "/dev/vda|alex|box|0|1||de|poweroff|console=ttyS0 loglevel=7|pa=ss word")

# Two usable disks + DISK=auto must be refused.
_disks[:] = [util.Disk("/dev/vda", 20 * 1024 ** 3, "QEMU", "virtio"),
             util.Disk("/dev/vdb", 32 * 1024 ** 3, "QEMU", "virtio")]
eq("two_disks_auto_refused", run_cfg(base), "")
eq("two_disks_explicit", run_cfg(base + ["DISK=/dev/vdb"]),
   "/dev/vdb|alex|ella|0|1||us|none||pa=ss word")
_disks[:] = [util.Disk("/dev/vda", 20 * 1024 ** 3, "QEMU", "virtio")]

# Configs that must be rejected.
for name, lines in [
    ("no_erase", ["USERNAME=alex", "PASSWORD=x", "DISK=/dev/vda"]),
    ("erase_no", ["USERNAME=alex", "PASSWORD=x", "ERASE=no", "DISK=/dev/vda"]),
    ("no_user", ["PASSWORD=x", "ERASE=yes", "DISK=/dev/vda"]),
    ("bad_user", ["USERNAME=root", "PASSWORD=x", "ERASE=yes", "DISK=/dev/vda"]),
    ("no_pass", ["USERNAME=alex", "ERASE=yes", "DISK=/dev/vda"]),
    ("empty_pass", ["USERNAME=alex", "PASSWORD=", "ERASE=yes", "DISK=/dev/vda"]),
    ("unknown_key", base + ["FOO=bar", "DISK=/dev/vda"]),
    ("bad_disk", base + ["DISK=/dev/sdz"]),
    ("live_disk", base + ["DISK=/dev/sr0"]),
    ("bad_encrypt", base + ["ENCRYPT=2"]),
    ("bad_after", base + ["AFTER=explode"]),
    ("bad_tz", base + ["TIMEZONE=Mars/Base"]),
    ("bad_host", base + ["HOSTNAME=-x"]),
    ("bad_locale", base + ["LOCALE=en US"]),
    ("bad_kb", base + ['KEYBOARD=us"; rm']),
    ("cmd_pipe", base + ["CMDLINE_EXTRA=a|b"]),
    ("cmd_quote", base + ['CMDLINE_EXTRA=a"b']),
]:
    if run_cfg(lines) == "":
        ok(f"reject_{name}")
    else:
        bad(f"reject_{name}", "should have been rejected")

# no-equals line
if run_cfg(base + ["DISK=/dev/vda", "junk"]) == "":
    ok("reject_no_equals")
else:
    bad("reject_no_equals", "should have been rejected")

# password must never leak in error messages
leak_path = cfg_file(["USERNAME=root", "PASSWORD=hunter2", "ERASE=yes", "FOO=bar"])
try:
    apply_config(load_config(leak_path))
    bad("no_password_leak", "should have raised")
except InstallerError as exc:
    if "hunter2" in str(exc):
        bad("no_password_leak", "password leaked in error")
    else:
        ok("no_password_leak")
os.unlink(leak_path)

# load_config on a missing file
raises("load_config_missing", load_config, "/nonexistent/ella.conf")

# ---- argument parsing ------------------------------------------------------
u, cf = parse_args(["--unattended", "--config", "/x"])
eq("parse_args_unattended", (u, cf), (True, "/x"))
raises("parse_args_no_config", parse_args, ["--unattended"])
raises("parse_args_bogus", parse_args, ["--bogus"])

# ---- Textual UI flow (optional) -------------------------------------------
def ui_tests() -> None:
    try:
        import asyncio
        from ella_installer.app import InstallerApp
        from ella_installer.install import InstallConfig
    except ImportError as exc:
        print(f"note: skipping UI tests ({exc})")
        return

    # Mock detection so the UI can run headlessly.
    util.list_disks = lambda: [util.Disk("/dev/vda", 64 * 1024 ** 3, "QEMU", "virtio")]
    util.detect_keyboard = lambda: "us"
    util.detect_timezone = lambda: "UTC"
    util.list_locales = lambda: ["en_US.UTF-8", "en_GB.UTF-8",
                                 "de_DE.UTF-8", "fr_FR.UTF-8"]
    util.list_keymaps = lambda: ["us", "de", "fr", "gb"]
    util.list_timezones = lambda: ["UTC", "Asia/Tokyo", "Europe/London",
                                   "America/New_York"]

    async def flow() -> None:
        cfg = InstallConfig()
        app = InstallerApp(cfg)
        async with app.run_test(size=(140, 30)) as pilot:
            assert any("Welcome to Ella" in str(w.render())
                       for w in app.screen.query("Static"))
            await pilot.click("#install")
            await pilot.pause()
            app.screen.query_one("#user").value = "alex"
            app.screen.query_one("#pass1").value = "secret"
            app.screen.query_one("#pass2").value = "secret"
            await pilot.click("#next")
            await pilot.pause()
            assert app.screen.query_one("#disks")
            assert cfg.new_user == "alex"
            ok("ui_account_to_disk")
            app.screen.query_one("#disks").highlighted = 0
            await pilot.click("#next")
            await pilot.pause()
            assert app.screen.query_one("#enc")
            assert cfg.disk == "/dev/vda"
            ok("ui_disk_to_encryption")
            await pilot.click("#next")
            await pilot.pause()
            assert "Ready to install Ella" in str(
                app.screen.query_one("#nav-title").render())
            summary = str(app.screen.query_one("#review-body").children[0].render())
            assert "alex" in summary and "/dev/vda" in summary
            ok("ui_encryption_to_review")
            # language round-trip
            await pilot.click("#set-lang")
            await pilot.pause()
            app.screen.query_one("#filter").value = "de_DE"
            app.screen.query_one("#picker").highlighted = 0
            await pilot.click("#next")
            await pilot.pause()
            assert cfg.locale_name == "de_DE.UTF-8"
            ok("ui_language_roundtrip")
            # hostname round-trip
            await pilot.click("#set-host")
            await pilot.pause()
            app.screen.query_one("#host").value = "my-box"
            await pilot.click("#next")
            await pilot.pause()
            assert cfg.new_hostname == "my-box"
            ok("ui_hostname_roundtrip")
            # encryption on (account password)
            await pilot.click("#set-enc")
            await pilot.pause()
            app.screen.query_one("#enc").value = True
            app.screen.query_one("#unlock").highlighted = 0
            await pilot.click("#next")
            await pilot.pause()
            assert cfg.encrypt and cfg.luks_same
            ok("ui_encryption_on_roundtrip")

    try:
        asyncio.run(flow())
    except Exception as exc:  # noqa: BLE001
        bad("ui_flow", str(exc))


ui_tests()

print(f"installer tests: {passed} passed, {failed} failed")
sys.exit(0 if failed == 0 else 1)

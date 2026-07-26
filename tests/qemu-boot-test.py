#!/usr/bin/env python3
"""
=============================================================================
 qemu-boot-test.py :: boot the Shellwood ISO and collect real evidence
=============================================================================
 There is no KVM in the build environment, so QEMU runs in pure software
 emulation (TCG). That is slow but faithful: the kernel, the initrd, casper,
 systemd, X and XFCE all genuinely execute.

 Modes
   bios      boot the ISO through its own BIOS/El-Torito path (proves the
             bootloader), screenshotting GRUB and then the desktop
   uefi      same, through OVMF, proving the UEFI boot path
   selftest  direct-kernel boot with `shellwood.selftest` on the command line
             so the in-image harness streams its results to the serial port

 Artifacts land in out/validation/<mode>/ : screenshots, serial log, verdict.
=============================================================================
"""
import argparse
import os
import re
import shutil
import socket
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OVMF_CODE = "/usr/share/OVMF/OVMF_CODE_4M.fd"
OVMF_VARS = "/usr/share/OVMF/OVMF_VARS_4M.fd"


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


class Monitor:
    """Thin client for QEMU's human monitor over a unix socket."""

    def __init__(self, path):
        self.path = path
        self.sock = None

    def connect(self, timeout=60):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if os.path.exists(self.path):
                try:
                    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s.settimeout(10)
                    s.connect(self.path)
                    self.sock = s
                    time.sleep(0.5)
                    self._drain()
                    return True
                except OSError:
                    pass
            time.sleep(0.5)
        return False

    def _drain(self):
        if not self.sock:
            return b""
        self.sock.settimeout(0.6)
        buf = b""
        try:
            while True:
                chunk = self.sock.recv(65536)
                if not chunk:
                    break
                buf += chunk
        except (socket.timeout, OSError):
            pass
        return buf

    def cmd(self, command):
        if not self.sock:
            return ""
        try:
            self.sock.sendall((command + "\n").encode())
            time.sleep(0.7)
            return self._drain().decode(errors="replace")
        except OSError as exc:
            log(f"monitor command failed: {exc}")
            return ""

    def screendump(self, path):
        self.cmd(f"screendump {path}")
        for _ in range(20):
            if os.path.exists(path) and os.path.getsize(path) > 1000:
                return True
            time.sleep(0.4)
        return False


def to_png(ppm, png):
    """Convert QEMU's PPM screendump to PNG."""
    try:
        from PIL import Image
        with Image.open(ppm) as im:
            im.convert("RGB").save(png, optimize=True)
        os.remove(ppm)
        return True
    except Exception as exc:                       # noqa: BLE001
        log(f"  png conversion failed: {exc}")
        return False


def frame_signature(png):
    """Cheap fingerprint so we can tell when the screen stops changing."""
    try:
        from PIL import Image
        import hashlib
        with Image.open(png) as im:
            small = im.convert("RGB").resize((64, 48))
            return hashlib.md5(small.tobytes()).hexdigest()[:12]
    except Exception:                              # noqa: BLE001
        return "?"


def frame_stats(png):
    """Mean brightness and colour spread: distinguishes a blank screen from a
    text console from a rendered desktop."""
    try:
        from PIL import Image
        import statistics
        with Image.open(png) as im:
            rgb = im.convert("RGB").resize((160, 120))
            px = list(rgb.getdata())
        lum = [0.299 * r + 0.587 * g + 0.114 * b for r, g, b in px]
        uniq = len(set(px))
        return round(statistics.mean(lum), 1), uniq
    except Exception:                              # noqa: BLE001
        return (0.0, 0)


def build_cmd(mode, iso, outdir, mon_sock, serial_log, memory, extracted=None):
    common = [
        "qemu-system-x86_64",
        "-accel", "tcg,thread=multi",
        "-smp", "2",
        "-m", str(memory),
        "-cpu", "Nehalem",
        "-vga", "std",
        "-display", "none",
        "-monitor", f"unix:{mon_sock},server,nowait",
        "-serial", f"file:{serial_log}",
        "-rtc", "base=utc",
        "-no-reboot",
        "-netdev", "user,id=n0",
        "-device", "e1000,netdev=n0",
    ]
    if mode == "bios":
        return common + ["-machine", "pc", "-cdrom", iso, "-boot", "d"]
    if mode == "uefi":
        vars_copy = os.path.join(outdir, "OVMF_VARS.fd")
        if not os.path.exists(vars_copy):
            shutil.copy(OVMF_VARS, vars_copy)
        return common + [
            "-machine", "q35",
            "-drive", f"if=pflash,format=raw,unit=0,readonly=on,file={OVMF_CODE}",
            "-drive", f"if=pflash,format=raw,unit=1,file={vars_copy}",
            "-cdrom", iso, "-boot", "d",
        ]
    if mode == "selftest":
        kernel = os.path.join(extracted, "vmlinuz")
        initrd = os.path.join(extracted, "initrd")
        append = ("boot=casper shellwood.selftest debug "
                  "console=tty0 console=ttyS0,115200n8")
        return common + [
            "-machine", "pc",
            "-cdrom", iso,
            "-kernel", kernel, "-initrd", initrd, "-append", append,
        ]
    raise SystemExit(f"unknown mode {mode}")


def extract_boot_files(iso, dest):
    """Pull the kernel and initrd out of the ISO.

    Uses xorriso rather than a loop mount: iso9660 is not available as a kernel
    filesystem in every build container (it is not in this one), and xorriso
    reads the image directly.
    """
    os.makedirs(dest, exist_ok=True)
    vmlinuz = os.path.join(dest, "vmlinuz")
    initrd = os.path.join(dest, "initrd")
    if os.path.exists(vmlinuz) and os.path.exists(initrd):
        log("  boot files already extracted")
        return dest
    for src, dst in (("/casper/vmlinuz", vmlinuz), ("/casper/initrd", initrd)):
        if os.path.exists(dst):
            os.remove(dst)
        r = subprocess.run(
            ["xorriso", "-indev", iso, "-osirrox", "on", "-extract", src, dst],
            capture_output=True, text=True)
        if not os.path.exists(dst) or os.path.getsize(dst) == 0:
            raise SystemExit(f"could not extract {src} from ISO:\n{r.stderr[-800:]}")
        log(f"  extracted {src} ({os.path.getsize(dst)//1024} KB)")
    return dest


def run(mode, iso, timeout, shot_every, memory):
    outdir = os.path.join(ROOT, "out", "validation", mode)
    os.makedirs(outdir, exist_ok=True)
    mon_sock = f"/tmp/qmon-{mode}.sock"
    serial_log = os.path.join(outdir, "serial.log")
    for p in (mon_sock, serial_log):
        if os.path.exists(p):
            os.remove(p)

    extracted = None
    if mode == "selftest":
        extracted = extract_boot_files(iso, os.path.join(ROOT, "build", "bootfiles"))

    cmd = build_cmd(mode, iso, outdir, mon_sock, serial_log, memory, extracted)
    log(f"mode={mode}  timeout={timeout}s  mem={memory}MB")
    log("qemu: " + " ".join(cmd))

    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    mon = Monitor(mon_sock)
    if not mon.connect(60):
        log("!! could not connect to QEMU monitor")

    shots, seen_sigs = [], {}
    started = time.time()
    next_shot = started + 12
    done_reason = "timeout"
    last_serial_size = -1
    stall_since = None

    while time.time() - started < timeout:
        if proc.poll() is not None:
            err = proc.stderr.read().decode(errors="replace")[-2000:] if proc.stderr else ""
            done_reason = f"qemu exited rc={proc.returncode}"
            if err.strip():
                log("qemu stderr: " + err.strip()[:600])
            break

        # ---- serial-driven completion for the selftest run -----------------
        if os.path.exists(serial_log):
            sz = os.path.getsize(serial_log)
            if sz != last_serial_size:
                last_serial_size = sz
                stall_since = None
            with open(serial_log, "rb") as fh:
                text = fh.read().decode(errors="replace")
            if "@@@SHELLWOOD_SELFTEST_END_SESSION@@@" in text:
                done_reason = "session self-test completed"
                # one last screenshot of the finished desktop
                ppm = os.path.join(outdir, "final.ppm")
                png = os.path.join(outdir, f"{len(shots):02d}-final.png")
                if mon.screendump(ppm) and to_png(ppm, png):
                    shots.append(png)
                break

        # ---- periodic screenshots ------------------------------------------
        if time.time() >= next_shot:
            idx = len(shots)
            elapsed = int(time.time() - started)
            ppm = os.path.join(outdir, f"shot{idx:02d}.ppm")
            png = os.path.join(outdir, f"{idx:02d}-t{elapsed:04d}s.png")
            if mon.screendump(ppm) and to_png(ppm, png):
                sig = frame_signature(png)
                lum, uniq = frame_stats(png)
                shots.append(png)
                seen_sigs[sig] = seen_sigs.get(sig, 0) + 1
                log(f"  shot {idx:02d} t={elapsed}s  lum={lum} colours={uniq} sig={sig}")
            next_shot = time.time() + shot_every

        time.sleep(2)

    log(f"finished: {done_reason}")
    try:
        mon.cmd("quit")
    except Exception:                              # noqa: BLE001
        pass
    time.sleep(2)
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=15)
        except subprocess.TimeoutExpired:
            proc.kill()

    # ---------------------------------------------------------- verdict -----
    serial_text = ""
    if os.path.exists(serial_log):
        with open(serial_log, "rb") as fh:
            serial_text = fh.read().decode(errors="replace")

    verdict = {
        "mode": mode,
        "reason": done_reason,
        "duration_s": int(time.time() - started),
        "screenshots": len(shots),
        "serial_bytes": len(serial_text),
    }
    for name, pattern in [
        ("kernel_booted", r"Linux version|Command line:"),
        ("casper_started", r"casper|Ubuntu|live"),
        ("systemd_started", r"systemd\[1\]|Reached target|Starting"),
        ("selftest_system", r"@@@SHELLWOOD_SELFTEST_BEGIN_SYSTEM@@@"),
        ("selftest_session", r"@@@SHELLWOOD_SELFTEST_BEGIN_SESSION@@@"),
    ]:
        verdict[name] = bool(re.search(pattern, serial_text, re.I))

    m = re.findall(r"SELFTEST_SUMMARY pass=(\d+) fail=(\d+) warn=(\d+) skip=(\d+) total=(\d+)",
                   serial_text)
    if m:
        p, f, w, s, t = m[-1]
        verdict["selftest"] = {"pass": int(p), "fail": int(f), "warn": int(w),
                               "skip": int(s), "total": int(t)}

    with open(os.path.join(outdir, "verdict.txt"), "w", encoding="utf-8") as fh:
        for k, v in verdict.items():
            fh.write(f"{k}={v}\n")

    log("verdict: " + ", ".join(f"{k}={v}" for k, v in verdict.items()))
    log(f"artifacts: {outdir}")
    return verdict


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["bios", "uefi", "selftest"])
    ap.add_argument("--iso", default=None)
    ap.add_argument("--timeout", type=int, default=1800)
    ap.add_argument("--shot-every", type=int, default=60)
    ap.add_argument("--memory", type=int, default=2560)
    a = ap.parse_args()

    iso = a.iso
    if not iso:
        cands = [os.path.join(ROOT, "out", f) for f in os.listdir(os.path.join(ROOT, "out"))
                 if f.endswith(".iso")]
        if not cands:
            sys.exit("no ISO found in out/")
        iso = cands[0]

    v = run(a.mode, iso, a.timeout, a.shot_every, a.memory)
    sys.exit(0 if v.get("kernel_booted") else 1)


if __name__ == "__main__":
    main()

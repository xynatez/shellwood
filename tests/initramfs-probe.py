#!/usr/bin/env python3
"""
Boot the ISO with `break=bottom`, which drops initramfs-tools into a busybox
shell just before it would hand over to the real init, and drive that shell
over the serial port to find out what casper actually did.

This is the only way to see inside a failing initramfs: passing `debug` makes
initramfs-tools redirect its trace to /run/initramfs/initramfs.debug, which is
lost when init dies and the kernel panics.
"""
import os
import socket
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ISO = sys.argv[1] if len(sys.argv) > 1 else \
    os.path.join(ROOT, "out", "Shellwood-Research-1.0-amd64.iso")
SOCK = "/tmp/ser-probe.sock"
BOOTF = os.path.join(ROOT, "build", "bootfiles")

COMMANDS = [
    "echo ===MOUNTS===; cat /proc/mounts",
    "echo ===ROFS===; ls /rofs 2>&1 | head -20; echo rofs_count=$(ls /rofs 2>/dev/null | wc -l)",
    "echo ===ROOT===; ls /root 2>&1 | head -20; echo root_count=$(ls /root 2>/dev/null | wc -l)",
    "echo ===CDROM===; ls /cdrom 2>&1; ls /cdrom/casper 2>&1 | head",
    "echo ===BLOCK===; ls /dev/sr* /dev/sd* /dev/loop* 2>&1 | head -20",
    "echo ===DEBUGLOG===; tail -60 /run/initramfs/initramfs.debug 2>&1",
    "echo ===CASPERGREP===; grep -nE 'rofs|squashfs|mount_images|setup_unionfs|Unable' "
    "/run/initramfs/initramfs.debug 2>/dev/null | tail -40",
    "echo ===DONEPROBE===",
]


def main():
    for f in (SOCK,):
        if os.path.exists(f):
            os.remove(f)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(SOCK)
    srv.listen(1)

    cmd = [
        "qemu-system-x86_64", "-accel", "tcg,thread=multi", "-smp", "2",
        "-m", "3072", "-cpu", "Nehalem", "-vga", "std", "-display", "none",
        "-machine", "pc", "-no-reboot",
        "-cdrom", ISO,
        "-kernel", os.path.join(BOOTF, "vmlinuz"),
        "-initrd", os.path.join(BOOTF, "initrd"),
        "-append", "boot=casper break=bottom console=ttyS0,115200n8",
        "-serial", f"unix:{SOCK}",
    ]
    print("launching:", " ".join(cmd), flush=True)
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    srv.settimeout(180)
    conn, _ = srv.accept()
    conn.settimeout(2)

    buf = b""
    deadline = time.time() + 600
    prompt_seen = False
    sent = 0

    while time.time() < deadline:
        try:
            chunk = conn.recv(65536)
            if chunk:
                buf += chunk
                sys.stdout.write(chunk.decode(errors="replace"))
                sys.stdout.flush()
        except socket.timeout:
            pass
        except OSError:
            break

        tail = buf[-4000:].decode(errors="replace")
        if not prompt_seen and ("(initramfs)" in tail or "BusyBox" in tail):
            prompt_seen = True
            print("\n### initramfs shell detected -- probing ###\n", flush=True)
            time.sleep(2)

        if prompt_seen and sent < len(COMMANDS):
            try:
                conn.sendall((COMMANDS[sent] + "\n").encode())
            except OSError:
                break
            sent += 1
            time.sleep(6)

        if "===DONEPROBE===" in tail and sent >= len(COMMANDS):
            time.sleep(3)
            break

    try:
        conn.close()
    except OSError:
        pass
    proc.terminate()
    try:
        proc.wait(timeout=10)
    except subprocess.TimeoutExpired:
        proc.kill()
    out = os.path.join(ROOT, "out", "validation", "initramfs-probe.log")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as fh:
        fh.write(buf)
    print(f"\n\n### probe log written to {out} ({len(buf)} bytes) ###")


if __name__ == "__main__":
    main()

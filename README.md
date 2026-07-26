# Shellwood-Research 1.0 &mdash; ISO

This orphan branch carries **only** the installable image. The build system,
the validation harness and the validation report live on
[`main`](../../tree/main) &mdash; this branch is deliberately kept separate so a
source checkout stays lightweight.

## Getting the ISO

```bash
git clone --branch iso --single-branch https://github.com/xynatez/shellwood.git shellwood-iso
cd shellwood-iso
./join.sh
```

`join.sh` verifies every part, concatenates them, and checks the reassembled
image against its SHA-256 before telling you it succeeded.

## Why it is split

GitHub rejects any single file larger than 100 MB, and the image is 1.93 GiB.
It is therefore stored as 21 sequential chunks of at most 95 MiB. Concatenating
them in order reproduces the original byte for byte.

A GitHub *Release* asset would normally be the right home for a file this size
(the limit there is 2 GiB), and the image fits. It was published this way
instead because the environment that produced it could reach GitHub over git
but not over the REST API. If you would rather have a Release, run this from a
machine with normal network access after reassembling:

```bash
gh release create v1.0 Shellwood-Research-1.0-amd64.iso \
  --title "Shellwood-Research 1.0 (Sequoia)" \
  --notes-file ../RELEASE-NOTES.md
```

## Image details

| | |
|---|---|
| File | `Shellwood-Research-1.0-amd64.iso` |
| Size | 2,072,248,320 bytes (1.93 GiB) |
| Base | Ubuntu 24.04 LTS (Noble), `minbase` debootstrap |
| Kernel | 6.8.0-136-generic |
| Boot | Hybrid BIOS + UEFI, isohybrid (writable straight to USB) |
| Live user | `shellwood`, autologin, shell `/usr/bin/zsh` |
| Filesystem | squashfs, zstd level 19 |

Boot menu entries: live session, safe graphics, verbose, install, media check,
and a self-test entry that streams a full feature report to the serial console.

## Writing to a USB stick

```bash
sudo dd if=Shellwood-Research-1.0-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

Replace `/dev/sdX` with the whole device, not a partition.

## Verification summary

Every figure below was measured on this exact image &mdash; the ISO was booted
in QEMU and the checks ran inside the running system.

| Layer | Result |
|---|---|
| ISO structure (El Torito, squashfs, contents) | 62 pass / 0 fail |
| In-chroot self-test | 72 pass / 0 fail |
| Live **BIOS** boot | **74 pass / 0 fail** |
| Live **UEFI** boot | **74 pass / 0 fail** |

See `VALIDATION-REPORT.html` on `main` for the per-feature detail and the
screenshots taken from the booted desktop.

# Shellwood-Research

A lightweight, macOS-styled Linux distribution that runs Windows programs.

Built on a minimal **Ubuntu 24.04 LTS (Noble)** base — Debian-family, `apt`/`dpkg`,
same tooling as Debian proper — with XFCE, the WhiteSur theme set, Plank, a global
menu, Touchegg gestures, Wine with automatic `.exe` association, ZSH with cross-OS
aliases, a curated Flatpak software centre, Timeshift snapshots and automatic
hardware tuning.

---

---

## Download the installable ISO

The image lives on the [`iso`](../../tree/iso) branch, split into 21 chunks
because GitHub rejects single files over 100 MB:

```bash
git clone --branch iso --single-branch https://github.com/xynatez/shellwood.git shellwood-iso
cd shellwood-iso && ./join.sh
```

`join.sh` verifies every part, concatenates them and checks the reassembled
image against its SHA-256 (`1874817823…dc3e8`, 2,072,248,320 bytes) before
reporting success.

The rendered validation report is [`VALIDATION-REPORT.html`](VALIDATION-REPORT.html);
screenshots taken from the booted desktop are in [`docs/`](docs).

| Layer | Result |
|---|---|
| ISO structure | 62 pass / 0 fail |
| In-chroot self-test | 72 pass / 0 fail |
| Live BIOS boot (QEMU) | **74 pass / 0 fail** |
| Live UEFI boot (QEMU) | **74 pass / 0 fail** |

## Quick start

```bash
sudo ./build.sh all          # full build, ~60-90 min on a fast link
ls -lh out/*.iso
```

Individual stages, all resumable — a completed stage is stamped in
`build/.stamps/` and skipped on the next run:

```bash
sudo ./build.sh bootstrap    # debootstrap the Ubuntu base
sudo ./build.sh prepare      # apt sources, i386 multiarch, policy guards
sudo ./build.sh assets       # fetch WhiteSur + Ulauncher sources (host side)
sudo ./build.sh packages     # install the six package manifests
sudo ./build.sh includes     # overlay the configuration tree
sudo ./build.sh hooks        # run in-chroot customisation
sudo ./build.sh finalize     # casper identity, initramfs, cleanup
sudo ./build.sh squash       # build filesystem.squashfs
sudo ./build.sh iso          # assemble the hybrid BIOS/UEFI ISO
```

To redo a stage, delete its stamp: `rm build/.stamps/hook-010-themes.chroot`.

### Build host requirements

Root (for `debootstrap`, `chroot`, loop mounts), ~25 GB free disk, and:

```bash
apt-get install debootstrap squashfs-tools xorriso isolinux syslinux-common \
  grub-efi-amd64-bin grub-pc-bin mtools dosfstools rsync git \
  qemu-system-x86 ovmf python3-pil
```

---

## Layout

```
build.sh                     staged build orchestrator
config/
  package-lists/*.list       what gets installed, grouped by concern
  hooks/pre/*.chroot         run before packages (debconf preseeding)
  hooks/post/*.chroot        run after packages (theming, Wine, services…)
  includes.chroot/           file tree overlaid verbatim onto the rootfs
tests/
  validate-iso.sh            structural validation of the finished ISO
  qemu-boot-test.py          boots the ISO under QEMU and collects evidence
assets/                      third-party sources, fetched by `stage_assets`
out/                         the finished ISO, checksum and validation output
```

The design principle throughout: **declare configuration as files in
`includes.chroot`, and use hooks only for things that must be computed inside
the target system** (resolving an installed theme's real name, registering
binfmt handlers, building a Wine prefix).

---

## What is in the image

### Foundation and performance

| Component | Detail |
|---|---|
| Base | Ubuntu 24.04 LTS, `minbase` debootstrap — nothing pulled in by default |
| Kernel | `linux-image-generic`, single kernel kept |
| Live layer | `casper` |
| Compressed swap | `zram`, sized by RAM tier (150 % / 100 % / 50 %) |
| Power | TLP, enabled **only when a battery is present** |
| OOM safety | `earlyoom`, protecting Xorg/xfwm4/session processes |
| Auto-tuning | `/usr/libexec/shellwood/hw-autotune`, runs before the display manager |

`hw-autotune` reads RAM, core count, chassis type, disk rotation and
virtualisation status at every boot, then picks a tier and writes zram size,
`vm.swappiness`, I/O scheduler, CPU governor and — on the lowest tier — disables
compositing. It writes a readable profile to
`/var/lib/shellwood/hardware-profile.txt`.

### Desktop

XFCE, deliberately itemised rather than installed via the `xfce4` metapackage,
so the image stays minimal.

- **Theme** WhiteSur GTK + WhiteSur icons + WhiteSur cursors, applied globally
  (GTK2, GTK3, xfwm4, LightDM greeter)
- **Top panel** menu · **global menu** · spacer · tray · volume · clipboard ·
  battery · clock · session
- **Dock** Plank at the bottom, centred, intelligent hide, pre-populated
- **Window controls** close/minimise/maximise on the left, macOS order
- **Global menu** `xfce4-appmenu-plugin` plus `appmenu-gtk2/3-module`, exported
  via `GTK_MODULES` from `/etc/profile.d/shellwood-appmenu.sh`

### Windows executables

Three independent mechanisms, so a `.exe` runs however the user reaches it:

1. **`binfmt_misc`** — the kernel itself hands any PE/COFF binary to Wine, so
   `./setup.exe` works from a shell.
2. **MIME + `.desktop`** — `shellwood-wine.desktop` claims every Windows
   executable MIME type; `/etc/xdg/mimeapps.list` makes it the system default, so
   a double-click in Thunar just works, with no terminal.
3. **`shellwood-exe`** — the wrapper the above resolve to. It copies a pre-built
   Wine prefix on first use (instant rather than a minute of `wineboot`), picks
   `wine` / `msiexec` / `wine cmd` by file type, and reports failures in a dialog
   instead of dying silently.

Wine 9.0 with i386 multiarch enabled for 32-bit binaries. Winetricks, Q4Wine and
PlayOnLinux are pre-installed. Font substitutions map Arial → Liberation Sans,
Calibri → Carlito, Cambria → Caladea and so on, so Windows applications lay out
correctly without the licence-gated Microsoft core fonts.

### Shell

ZSH is the default for root, for every existing account, and for every account
created later (`adduser` `DSHELL`, `useradd` `SHELL`). The required cross-OS
aliases —`dir` → `ls`, `ipconfig` → `ip addr show` — are defined in
`/etc/skel/.zshrc`, and again in `/etc/zsh/zshrc` so they exist even for a user
with no personal config, and again in `/etc/profile.d/` for bash.

Roughly 70 aliases in total cover Windows (`cls`, `copy`, `del`, `tasklist`,
`tracert`, `explorer`, `notepad`) and macOS (`open`, `pbcopy`, `say`, `diskutil`)
muscle memory.

### Search, snapping, gestures

- **Super+Space** → `shellwood-search`, which dispatches to Ulauncher if present,
  otherwise a rofi themed to look like Spotlight, otherwise `xfce4-appfinder`.
  Binding a dispatcher rather than a binary means the shortcut cannot break.
- **`shellwood-snap`** implements halves, quarters, thirds, two-thirds, centre,
  maximise and restore. It reads `_NET_WORKAREA`, so it respects the panel strut
  and the dock rather than assuming the whole screen is usable. Bound to
  Super+arrows and Super+numpad.
- **Touchegg** with three- and four-finger swipes and pinches mapped to Mission
  Control, Show Desktop, workspace switching and Launchpad, dispatched through
  `shellwood-gesture` so behaviours can change without editing XML.

### Software, backup, drivers

- **Shellwood Software** (`shellwood-store`) — a GTK front end over a curated
  catalogue of 26 cross-platform mappings. Searching *Photoshop* returns GIMP,
  Krita and Photopea; *WinRAR* returns Xarchiver and PeaZip; *Time Machine*
  returns Timeshift. Installs via Flatpak by preference, APT otherwise. Anything
  outside the curated set hands off to GNOME Software.
- **Timeshift**, scheduled daily + weekly + on-boot by the first-boot agent, with
  sensible excludes (caches, trash, Wine temp).
- **Driver manager** wrapping `ubuntu-drivers`, offered by the first-run wizard
  and available afterwards as *Additional Drivers*.

---

## Validation

```bash
sudo ./tests/validate-iso.sh                    # structure, El Torito, squashfs
sudo ./tests/qemu-boot-test.py selftest         # boot + in-VM feature tests
sudo ./tests/qemu-boot-test.py bios             # BIOS boot path + screenshots
sudo ./tests/qemu-boot-test.py uefi             # UEFI boot path + screenshots
shellwood-selftest                              # from inside a running system
```

`shellwood-selftest` ships inside the image and checks every advertised feature,
printing one `PASS`/`FAIL`/`WARN`/`SKIP` line per check plus a machine-readable
summary. It runs three times over the life of a build: inside the chroot at the
end of the build, at boot inside the VM (results streamed to the serial port when
`shellwood.selftest` is on the kernel command line), and on demand by a user.

The image also ships two genuine PE32+ binaries compiled with mingw-w64 at
`/usr/share/shellwood/tests/`, so "Wine works" is proven by executing a real
Windows program rather than by checking that a package is installed.

---

## Notes and known constraints

- **Bottles** is published by its developers as a Flatpak only; there is no
  upstream `.deb`. The image ships Flatpak with the Flathub remote configured and
  a first-run wizard that installs Bottles on request. Q4Wine and PlayOnLinux
  provide the same prefix management offline.
- **Microsoft core fonts and .NET** are downloaded by Winetricks from
  SourceForge/Microsoft at install time and are licence-gated. The image ships
  metric-compatible substitutes and offers the genuine downloads from the
  first-run wizard.
- The build was produced on a network that could not reach Debian's own mirrors,
  Flathub, WineHQ or SourceForge; Ubuntu's archive is the only package source
  used. Adjust `BASE_MIRROR` in `build.sh` for a different mirror.

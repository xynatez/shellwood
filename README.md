# Shellwood-Research 1.1

A lightweight, macOS-styled Linux distribution that runs Windows programs.

Built on a minimal **Ubuntu 24.04 LTS (Noble)** base — Debian-family, `apt`/`dpkg`,
same tooling as Debian proper — with XFCE, the WhiteSur theme set, Plank, a global
menu, Touchegg gestures, Wine with automatic `.exe` association, ZSH with cross-OS
aliases, a curated Flatpak software centre, Timeshift snapshots and automatic
hardware tuning.

> **This branch (`build1.1`) is the complete 1.1 release:** build system, the ISO
> itself (split into 22 parts under `parts/`) and the validation report.

---

## Download the ISO

```bash
git clone --branch build1.1 --single-branch https://github.com/xynatez/shellwood.git
cd shellwood && ./join.sh
```

`join.sh` verifies every chunk against `SHA256SUMS.parts`, concatenates them, then
checks the reassembled image against `SHA256SUMS.iso` before reporting success.
It refuses to produce a silently-corrupt 2 GB file.

| | |
|---|---|
| Image | `Shellwood-Research-1.1-amd64.iso` |
| Size | 2,164,260,864 bytes (2.1 GB) |
| SHA-256 | `3f22518e5271049791a63a2559ff6bfd35919c91fba0a7ced9194735cac1636e` |
| Boot | Hybrid — BIOS (El Torito + isohybrid MBR) **and** UEFI (FAT ESP) |
| Live user | `shellwood`, autologin, passwordless sudo |

Write it to a USB stick or boot it directly:

```bash
sudo dd if=Shellwood-Research-1.1-amd64.iso of=/dev/sdX bs=4M status=progress oflag=sync
qemu-system-x86_64 -m 4096 -cdrom Shellwood-Research-1.1-amd64.iso
```

---

## What changed in 1.1

| Area | Change |
|---|---|
| **Boot animation** | Plymouth theme built from the supplied 60-frame sequence, registered through `update-alternatives` *and* `/etc/plymouth/plymouthd.conf` |
| **Wallpaper** | The supplied Shellwood logo artwork, rendered at 4K / 1080p / low-res and set as the system default |
| **Ghostlink** | New: drag a file onto the window, get a link + QR code for any device on the same LAN. No server, no account, no data cost |
| **Shellwood Apps** | New: a searchable, categorised list of *everything* installed, including entries XFCE's menu hides |
| **Bluetooth** | `bluez` + `blueman` + `libspa-0.2-bluetooth`, service enabled, applet autostarted |
| **Networking** | Ubuntu's `10-globally-managed-devices.conf` neutralised, `dns=default`, netplan pointed at NetworkManager — the "no internet in a VM" failure is fixed at source |
| **VM integration** | `open-vm-tools`, `spice-vdagent`, `qemu-guest-agent`, VirtualBox guest utils → copy/paste and resolution changes work host↔guest on VMware, VirtualBox, QEMU/KVM |
| **Resolution** | `xfce4-settings` display panel plus `arandr` and `read-edid` as fallbacks |
| **`.deb` install** | `gdebi` registered as the double-click handler; `libu2f-udev` present so Chrome's dependencies resolve |
| **Browser** | Falkon (QtWebEngine/Chromium) and Epiphany preinstalled; one-click `shellwood-install-chrome` for genuine Google Chrome |
| **Build correctness** | Package manifest verification, squashfs mount-point assertions, El Torito duplicate-prefix guard — see *Build system* below |

---

## Validation

Everything below was produced by actually running the thing, not by inspection.

| Layer | Result |
|---|---|
| ISO structure (`tests/validate-iso.sh`) | 62 pass / 0 fail |
| Package manifest verification | 227 requested / 227 installed |
| In-chroot self-test | 91 pass / 0 fail / 5 warn / 2 skip |
| **Live BIOS boot in QEMU, system phase** | **94 pass / 0 fail / 3 warn / 1 skip (of 98)** |
| Live BIOS boot, graphical session phase | see `VALIDATION-REPORT.html` |

The three warnings are the three genuinely deferred items, and they warn rather
than fail on purpose:

- **Bottles** — published upstream as a Flatpak only; Flathub was unreachable from
  the build network. Offered by the first-run wizard. Q4Wine and PlayOnLinux cover
  the same ground offline.
- **Flathub remote** — added on first boot once a network exists.
- **Timeshift schedule** — written by the first-boot agent on an *installed*
  system; scheduling snapshots of a read-only live session would be meaningless.

```bash
sudo ./tests/validate-iso.sh                # structure, El Torito, squashfs
sudo ./tests/qemu-boot-test.py selftest     # boot + stream 98 checks over serial
sudo ./tests/qemu-boot-test.py bios         # BIOS boot path + screenshots
sudo ./tests/qemu-boot-test.py uefi         # UEFI boot path + screenshots
shellwood-selftest                          # from inside a running system
```

`shellwood-selftest` ships **inside** the image and checks every advertised
feature, printing one `PASS`/`FAIL`/`WARN`/`SKIP` line per check plus a
machine-readable summary. It runs three times over the life of a build: in the
chroot at the end of the build, at boot inside the VM (results streamed to the
serial port when `shellwood.selftest` is on the kernel command line), and on
demand by a user.

The image also ships two genuine PE32+ binaries compiled with mingw-w64 at
`/usr/share/shellwood/tests/`, so "Wine works" is proven by executing a real
Windows program rather than by checking that a package is installed.

---

## Build it yourself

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
sudo ./build.sh packages     # install the nine package manifests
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
patches/
  shellwood-netfix.sh        standalone NetworkManager repair for 1.0 installs
tests/
  validate-iso.sh            structural validation of the finished ISO
  qemu-boot-test.py          boots the ISO under QEMU and collects evidence
  initramfs-probe.py         interactive initramfs shell over a serial socket
  make-report.py             renders VALIDATION-REPORT.html
parts/                       the ISO, in 95 MB chunks (GitHub caps files at 100 MB)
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
- **Boot** Plymouth theme animating the supplied 60-frame sequence, then straight
  into an autologin session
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
   Wine prefix on first use, picks `wine` / `msiexec` / `wine cmd` by file type,
   and reports failures in a dialog instead of dying silently.

Wine 9.0 with i386 multiarch enabled for 32-bit binaries. Winetricks, Q4Wine and
PlayOnLinux are pre-installed. Font substitutions map Arial → Liberation Sans,
Calibri → Carlito, Cambria → Caladea and so on, so Windows applications lay out
correctly without the licence-gated Microsoft core fonts.

`.deb` packages double-click into `gdebi`, which resolves dependencies rather
than failing the way bare `dpkg -i` does.

### Ghostlink — instant file transfer to any device

Drag a file onto the Ghostlink window (dock, far right). It starts a one-shot
HTTP server bound to the machine's LAN address, mints a single-use
`secrets.token_urlsafe` token, and shows both the URL and a QR code. Any phone,
tablet or laptop on the same Wi-Fi scans it and downloads — no account, no cloud
relay, no mobile data. Range requests are honoured so a large transfer resumes.
The share expires after 30 minutes or when the window closes.

It is deliberately LAN-only: nothing is uploaded anywhere, which is what makes it
free to run and private by construction.

### Shell

ZSH is the default for root, for every existing account, and for every account
created later (`adduser` `DSHELL`, `useradd` `SHELL`). The required cross-OS
aliases — `dir` → `ls`, `ipconfig` → `ip addr show` — are defined in
`/etc/skel/.zshrc`, again in `/etc/zsh/zshrc` so they exist even for a user with
no personal config, and again in `/etc/profile.d/` for bash.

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
- **Touchegg 1.1** with three- and four-finger drags and pinches mapped to Mission
  Control, Show Desktop, workspace switching and Launchpad, dispatched through
  `shellwood-gesture`. The config uses the 1.x schema (`DRAG`/`TAP`/`PINCH`,
  parameters as element text) because that is what Noble ships — a 2.x config is
  parsed but silently does nothing.

### Software, backup, drivers

- **Shellwood Software** (`shellwood-store`) — a GTK front end over a curated
  catalogue of 26 cross-platform mappings. Searching *Photoshop* returns GIMP,
  Krita and Photopea; *WinRAR* returns Xarchiver and PeaZip; *Time Machine*
  returns Timeshift. Installs via Flatpak by preference, APT otherwise. Anything
  outside the curated set hands off to GNOME Software.
- **Shellwood Apps** (`shellwood-apps`) — everything actually installed, grouped
  and searchable, including entries the XFCE menu hides.
- **Timeshift**, scheduled daily + weekly + on-boot by the first-boot agent, with
  sensible excludes (caches, trash, Wine temp).
- **Driver manager** wrapping `ubuntu-drivers`, offered by the first-run wizard
  and available afterwards as *Additional Drivers*.

---

## Notes and known constraints

These are stated plainly rather than papered over.

- **Bottles** is published by its developers as a Flatpak only; there is no
  upstream `.deb`. The image ships Flatpak and a first-run wizard that installs
  Bottles on request. Q4Wine and PlayOnLinux provide the same prefix management
  offline.
- **Microsoft core fonts and .NET** are downloaded by Winetricks from
  SourceForge/Microsoft at install time and are licence-gated. The image ships
  metric-compatible substitutes and offers the genuine downloads from the
  first-run wizard.
- **Google Chrome** is not bundled. Google distributes it only from
  `dl.google.com` and its licence forbids third-party redistribution.
  `shellwood-install-chrome` (in the menu, and offered by the wizard) fetches it
  from Google directly in one click. Falkon uses the same Chromium engine and is
  there from the start.
- The build was produced on a network that could not reach Debian's own mirrors,
  Flathub, WineHQ or SourceForge; Ubuntu's archive is the only package source
  used. Adjust `BASE_MIRROR` in `build.sh` for a different mirror.
- Validation ran under **QEMU TCG** — software emulation, no `/dev/kvm` on the
  build host. Everything is genuinely executed, just slowly; timings in the
  report are not representative of real hardware.

---

## Repairing a 1.0 install

If you already installed 1.0 and NetworkManager will not bring up the network,
`patches/shellwood-netfix.sh` fixes it in place without reinstalling:

```bash
sudo ./patches/shellwood-netfix.sh --check    # report only
sudo ./patches/shellwood-netfix.sh            # apply
sudo ./patches/shellwood-netfix.sh --undo     # roll back
```

It backs up to `/var/backups/shellwood` (deliberately *outside* `conf.d`, so the
backup is not itself parsed as configuration), asks
`NetworkManager --print-config` which file it is rejecting, and validates the new
configuration *before* restarting the service.

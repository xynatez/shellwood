#!/bin/bash
# =============================================================================
#  Shellwood-Research  ::  ISO build orchestrator
# =============================================================================
#  A staged, resumable builder for a macOS-flavoured, Wine-enabled XFCE live
#  distribution built on a minimal Ubuntu 24.04 LTS (Debian-family) base.
#
#  Usage:  ./build.sh [stage ...]
#          ./build.sh all
#
#  Stages: bootstrap prepare packages hooks includes finalize squash iso
# =============================================================================
set -Eeuo pipefail

# ---------------------------------------------------------------- identity --
DISTRO_NAME="Shellwood-Research"
DISTRO_ID="shellwood"
DISTRO_VERSION="1.1"
DISTRO_CODENAME="Sequoia"
BASE_SUITE="noble"
BASE_MIRROR="${BASE_MIRROR:-https://archive.ubuntu.com/ubuntu/}"

# ------------------------------------------------------------------- paths --
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$HERE/build"
CHROOT="$BUILD/chroot"
ISOROOT="$BUILD/iso"
CONFIG="$HERE/config"
OUT="$HERE/out"
LOGS="$HERE/logs"
STAMP="$BUILD/.stamps"
# ISO_PATH may be overridden to produce a variant image (for example the
# validation build, whose default GRUB entry runs the self-test).
ISO_PATH="${ISO_PATH:-$OUT/${DISTRO_NAME}-${DISTRO_VERSION}-amd64.iso}"
# GRUB_DEFAULT selects which menu entry boots unattended; entry 5 is the
# self-test used by the automated validation harness.
GRUB_DEFAULT="${GRUB_DEFAULT:-0}"

mkdir -p "$BUILD" "$OUT" "$LOGS" "$STAMP"

# ------------------------------------------------------------------ output --
c_reset=$'\e[0m'; c_blue=$'\e[1;34m'; c_grn=$'\e[1;32m'; c_red=$'\e[1;31m'; c_yel=$'\e[1;33m'
say()  { printf '%s==>%s %s\n' "$c_blue" "$c_reset" "$*"; }
ok()   { printf '%s [OK]%s %s\n' "$c_grn" "$c_reset" "$*"; }
warn() { printf '%s [!!]%s %s\n' "$c_yel" "$c_reset" "$*" >&2; }
die()  { printf '%s[FAIL]%s %s\n' "$c_red" "$c_reset" "$*" >&2; exit 1; }

done_stage()  { [ -f "$STAMP/$1" ]; }
mark_stage()  { touch "$STAMP/$1"; }

# ------------------------------------------------------- chroot mount mgmt --
mount_pseudo() {
  mkdir -p "$CHROOT"/{proc,sys,dev/pts,run}
  mountpoint -q "$CHROOT/proc"    || mount -t proc  proc    "$CHROOT/proc"
  mountpoint -q "$CHROOT/sys"     || mount -t sysfs sysfs   "$CHROOT/sys"
  mountpoint -q "$CHROOT/dev"     || mount --bind /dev      "$CHROOT/dev"
  mountpoint -q "$CHROOT/dev/pts" || mount -t devpts devpts "$CHROOT/dev/pts"
  mountpoint -q "$CHROOT/run"     || mount -t tmpfs tmpfs   "$CHROOT/run"
}
umount_pseudo() {
  for m in run dev/pts dev sys proc; do
    mountpoint -q "$CHROOT/$m" && umount -lf "$CHROOT/$m" 2>/dev/null || true
  done
}
trap umount_pseudo EXIT

# Run a command inside the chroot with a sane, non-interactive environment.
inchroot() {
  mount_pseudo
  chroot "$CHROOT" /usr/bin/env -i \
    HOME=/root PATH=/usr/sbin:/usr/bin:/sbin:/bin TERM=xterm \
    DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true \
    LC_ALL=C LANG=C \
    http_proxy="${http_proxy:-}" https_proxy="${https_proxy:-}" \
    HTTP_PROXY="${HTTP_PROXY:-}" HTTPS_PROXY="${HTTPS_PROXY:-}" \
    no_proxy="${no_proxy:-}" NO_PROXY="${NO_PROXY:-}" \
    "$@"
}

# Expand a package list file into a plain, comment-free argument list.
expand_list() {
  sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' "$1"
}

# =============================================================================
#  STAGE: bootstrap
# =============================================================================
stage_bootstrap() {
  if done_stage bootstrap; then ok "bootstrap already complete"; return; fi
  say "debootstrap ${BASE_SUITE} -> ${CHROOT}"
  debootstrap --arch=amd64 --variant=minbase \
    --components=main,universe,restricted,multiverse \
    --include=apt-utils,ca-certificates,gnupg,locales \
    "$BASE_SUITE" "$CHROOT" "$BASE_MIRROR" 2>&1 | tee "$LOGS/debootstrap.log" | tail -3
  mark_stage bootstrap; ok "bootstrap"
}

# =============================================================================
#  STAGE: prepare  -- apt sources, multiarch, policy guards
# =============================================================================
stage_prepare() {
  say "preparing chroot (sources, i386 multiarch, policy guards)"

  cat > "$CHROOT/etc/apt/sources.list" <<EOF
deb ${BASE_MIRROR} ${BASE_SUITE} main restricted universe multiverse
deb ${BASE_MIRROR} ${BASE_SUITE}-updates main restricted universe multiverse
deb https://security.ubuntu.com/ubuntu ${BASE_SUITE}-security main restricted universe multiverse
EOF

  # Never let a package start a daemon inside the chroot.
  cat > "$CHROOT/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
  chmod +x "$CHROOT/usr/sbin/policy-rc.d"

  # Keep the image lean: no recommended extras, no docs/translations.
  cat > "$CHROOT/etc/apt/apt.conf.d/00shellwood" <<'EOF'
APT::Install-Recommends "false";
APT::Install-Suggests   "false";
Acquire::Languages      "none";
EOF
  cat > "$CHROOT/etc/dpkg/dpkg.cfg.d/01_nodoc" <<'EOF'
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/man/*
path-exclude=/usr/share/groff/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/lintian/*
EOF

  # Identity
  echo "$DISTRO_ID" > "$CHROOT/etc/hostname"
  cat > "$CHROOT/etc/hosts" <<EOF
127.0.0.1   localhost
127.0.1.1   ${DISTRO_ID}
::1         localhost ip6-localhost ip6-loopback
EOF

  # If the build host sits behind a TLS-intercepting proxy, its extra root
  # certificates must be visible inside the chroot or every HTTPS apt fetch
  # fails with "certificate is NOT trusted". These are build-environment
  # artefacts and are removed again in stage_finalize -- shipping a proxy's CA
  # in a public ISO would mean every user trusts that proxy.
  if ls /usr/local/share/ca-certificates/*.crt >/dev/null 2>&1; then
    mkdir -p "$CHROOT/usr/local/share/ca-certificates"
    cp /usr/local/share/ca-certificates/*.crt "$CHROOT/usr/local/share/ca-certificates/"
    inchroot update-ca-certificates >/dev/null 2>&1 || true
    say "  imported $(ls /usr/local/share/ca-certificates/*.crt | wc -l) build-host CA certificate(s)"
  fi

  # 32-bit Windows binaries need the i386 architecture enabled.
  inchroot dpkg --add-architecture i386
  inchroot apt-get update -qq 2>&1 | tail -2

  # ZSH becomes the default shell for every account created from here on.
  sed -i 's|^DSHELL=.*|DSHELL=/bin/zsh|' "$CHROOT/etc/adduser.conf" 2>/dev/null || \
    echo 'DSHELL=/bin/zsh' >> "$CHROOT/etc/adduser.conf"

  ok "prepare"
}

# =============================================================================
#  STAGE: packages
# =============================================================================
stage_packages() {
  say "installing package lists"
  # The cleanup hook empties /var/lib/apt/lists to shrink the image. On a
  # resumed build that leaves apt with no candidates at all, so refresh the
  # indices whenever they are missing rather than failing with the very
  # confusing "has no installation candidate".
  if ! ls "$CHROOT"/var/lib/apt/lists/*_Packages* >/dev/null 2>&1; then
    say "  apt indices absent -- refreshing"
    inchroot apt-get update -qq 2>&1 | tail -2
  fi
  # Pre-package hooks (multiarch tweaks, debconf preseeds)
  for h in "$CONFIG"/hooks/pre/*.chroot; do
    [ -e "$h" ] || continue
    say "  pre-hook $(basename "$h")"
    cp "$h" "$CHROOT/tmp/hook.sh"; chmod +x "$CHROOT/tmp/hook.sh"
    inchroot /tmp/hook.sh || die "pre-hook $(basename "$h") failed"
    rm -f "$CHROOT/tmp/hook.sh"
  done

  for list in "$CONFIG"/package-lists/*.list; do
    name="$(basename "$list")"
    if done_stage "pkg-$name"; then ok "  $name already installed"; continue; fi
    say "  installing $name"
    mapfile -t pkgs < <(expand_list "$list")
    [ "${#pkgs[@]}" -eq 0 ] && continue
    inchroot apt-get install -y --no-install-recommends "${pkgs[@]}" \
      2>&1 | tee "$LOGS/pkg-$name.log" | grep -Ei '^(Setting up|Err|E:|W: )' | tail -5 || true
    # Verify apt actually succeeded rather than trusting the pipeline exit code
    if grep -qE '^E: ' "$LOGS/pkg-$name.log"; then
      grep -E '^E: ' "$LOGS/pkg-$name.log" | head -10
      die "package list $name failed"
    fi
    mark_stage "pkg-$name"
    ok "  $name"
  done
  ok "packages"
}

# =============================================================================
#  STAGE: includes  -- overlay the configuration tree into the rootfs
# =============================================================================
stage_includes() {
  say "overlaying includes.chroot"
  rsync -a --no-owner --no-group "$CONFIG/includes.chroot/" "$CHROOT/"
  # Everything under bin/libexec must be executable
  find "$CHROOT/usr/local/bin" "$CHROOT/usr/libexec/shellwood" \
       -type f -exec chmod 755 {} \; 2>/dev/null || true
  ok "includes"
}

# =============================================================================
#  STAGE: assets  -- fetch third-party sources on the HOST
# =============================================================================
#  Fetching here rather than inside the chroot keeps the build reproducible,
#  keeps network configuration in one place, and means a mirror outage fails
#  fast instead of halfway through a chroot hook.
# =============================================================================
ASSETS="$HERE/assets"
fetch_git() {  # fetch_git <url> <dir> [ref]
  local url="$1" dir="$ASSETS/$2" ref="${3:-}"
  if [ -d "$dir/.git" ]; then ok "  asset $2 already present"; return 0; fi
  say "  cloning $2"
  if git clone --depth 1 ${ref:+--branch "$ref"} -q "$url" "$dir" 2>>"$LOGS/assets.log"; then
    ok "  $2 ($(du -sh "$dir" | cut -f1))"
  else
    warn "  could not fetch $2 -- dependent hook will fall back"
    rm -rf "$dir"; return 1
  fi
}
stage_assets() {
  say "staging third-party assets"
  mkdir -p "$ASSETS"
  fetch_git https://github.com/vinceliuice/WhiteSur-gtk-theme.git    WhiteSur-gtk-theme  || true
  fetch_git https://github.com/vinceliuice/WhiteSur-icon-theme.git   WhiteSur-icon-theme || true
  fetch_git https://github.com/vinceliuice/WhiteSur-cursors.git      WhiteSur-cursors    || true
  fetch_git https://github.com/Ulauncher/Ulauncher.git               Ulauncher           || true
  mark_stage assets
  ok "assets"
}

# =============================================================================
#  STAGE: hooks  -- post-install customisation run inside the chroot
# =============================================================================
stage_hooks() {
  say "running post-install hooks"
  # Make staged assets visible to the hooks
  if [ -d "$ASSETS" ]; then
    mkdir -p "$CHROOT/tmp/assets"
    rsync -a --no-owner --no-group "$ASSETS/" "$CHROOT/tmp/assets/"
  fi
  # inchroot() runs `env -i`, so hooks inherit nothing. Anything a hook needs to
  # know about the build has to be handed over as a file. Without this the
  # branding hook has to hardcode a version string, which then silently drifts
  # out of step with DISTRO_VERSION at the top of this script.
  cat > "$CHROOT/tmp/shellwood-build-env" <<EOF
DISTRO_NAME="${DISTRO_NAME}"
DISTRO_VERSION="${DISTRO_VERSION}"
DISTRO_CODENAME="${DISTRO_CODENAME}"
BASE_SUITE="${BASE_SUITE}"
EOF
  for h in "$CONFIG"/hooks/post/*.chroot; do
    [ -e "$h" ] || continue
    n="$(basename "$h")"
    if done_stage "hook-$n"; then ok "  $n already run"; continue; fi
    say "  hook $n"
    cp "$h" "$CHROOT/tmp/hook.sh"; chmod +x "$CHROOT/tmp/hook.sh"
    if inchroot /tmp/hook.sh 2>&1 | tee "$LOGS/hook-$n.log" | tail -4; then
      mark_stage "hook-$n"; ok "  $n"
    else
      die "hook $n failed -- see $LOGS/hook-$n.log"
    fi
    rm -f "$CHROOT/tmp/hook.sh"
  done
  ok "hooks"
}

# =============================================================================
#  STAGE: finalize  -- live-session identity, initramfs, cleanup
# =============================================================================
#  Guard against a cleanup hook (or an over-eager `apt autoremove`) having
#  silently removed something the package lists explicitly asked for. An
#  earlier revision lost xfce4-session this way and produced an ISO that
#  installed a desktop it could not start; the build should refuse to package
#  that rather than let it reach an ISO.
verify_manifest() {
  say "verifying the package manifest survived the build"
  local installed missing expected
  installed="$(mktemp)"; expected="$(mktemp)"; missing="$(mktemp)"
  inchroot dpkg-query -W -f='${Package} ${Status}\n' 2>/dev/null \
    | awk '$3=="ok" && $4=="installed"{print $1}' | sort -u > "$installed"
  cat "$CONFIG"/package-lists/*.list \
    | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' \
    | grep -v ':i386' | grep -v '|' | sort -u > "$expected"
  # Packages the build deliberately removes again once they have done their job.
  local BUILD_ONLY="sassc libglib2.0-dev-bin"
  comm -23 "$expected" "$installed" > "$missing"
  for b in $BUILD_ONLY; do sed -i "/^$b$/d" "$missing"; done

  if [ -s "$missing" ]; then
    warn "packages requested but NOT installed:"
    sed 's/^/       - /' "$missing" >&2
    say "attempting repair"
    inchroot apt-get update -qq 2>&1 | tail -2 || true
    mapfile -t fix < "$missing"
    inchroot apt-get install -y --no-install-recommends "${fix[@]}" 2>&1 | tail -3 || true
    inchroot dpkg-query -W -f='${Package} ${Status}\n' 2>/dev/null \
      | awk '$3=="ok" && $4=="installed"{print $1}' | sort -u > "$installed"
    comm -23 "$expected" "$installed" > "$missing"
    for b in $BUILD_ONLY; do sed -i "/^$b$/d" "$missing"; done
    [ -s "$missing" ] && { sed 's/^/       - /' "$missing" >&2; die "manifest still incomplete after repair"; }
  fi
  ok "manifest complete: $(wc -l < "$expected") requested packages all present"
  rm -f "$installed" "$expected" "$missing"
}

#  Run the shipped self-test harness inside the chroot. Deliberately after
#  verify_manifest, so the report describes the image that will actually be
#  packaged rather than an intermediate state.
run_chroot_selftest() {
  say "running the in-chroot self-test"
  inchroot chmod +x /usr/local/bin/shellwood-selftest 2>/dev/null || true
  inchroot /usr/local/bin/shellwood-selftest --offline 2>&1 \
    | tee "$LOGS/selftest-chroot.log" | sed -e 's/\x1b\[[0-9;]*m//g' \
    | grep -E '^(FAIL|WARN|SKIP)|SELFTEST_SUMMARY' || true
  local summary
  summary="$(sed -e 's/\x1b\[[0-9;]*m//g' "$LOGS/selftest-chroot.log" | grep -o 'SELFTEST_SUMMARY.*' | tail -1)"
  ok "chroot self-test: ${summary:-no summary}"
}

stage_finalize() {
  say "finalising rootfs"
  verify_manifest
  run_chroot_selftest

  # --- casper live-session identity -----------------------------------------
  cat > "$CHROOT/etc/casper.conf" <<EOF
export USERNAME="${DISTRO_ID}"
export USERFULLNAME="${DISTRO_NAME} Live"
export HOST="${DISTRO_ID}"
export BUILD_SYSTEM="Ubuntu"
export FLAVOUR="${DISTRO_NAME}"
EOF

  # --- os identity ----------------------------------------------------------
  cat > "$CHROOT/etc/os-release" <<EOF
PRETTY_NAME="${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME})"
NAME="${DISTRO_NAME}"
VERSION_ID="${DISTRO_VERSION}"
VERSION="${DISTRO_VERSION} (${DISTRO_CODENAME})"
VERSION_CODENAME=${DISTRO_CODENAME,,}
ID=${DISTRO_ID}
ID_LIKE="ubuntu debian"
HOME_URL="https://example.invalid/shellwood"
SUPPORT_URL="https://example.invalid/shellwood/support"
UBUNTU_CODENAME=${BASE_SUITE}
EOF
  cp "$CHROOT/etc/os-release" "$CHROOT/usr/lib/os-release"
  echo "${DISTRO_NAME} ${DISTRO_VERSION} \\n \\l" > "$CHROOT/etc/issue"
  echo "${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME})" > "$CHROOT/etc/legal" 2>/dev/null || true

  # --- locale ---------------------------------------------------------------
  inchroot bash -c 'echo "en_US.UTF-8 UTF-8" > /etc/locale.gen && locale-gen >/dev/null 2>&1'
  echo 'LANG="en_US.UTF-8"' > "$CHROOT/etc/default/locale"

  # --- initramfs (must contain the casper live-boot hooks) ------------------
  say "  regenerating initramfs"
  KVER="$(basename "$(ls -1d "$CHROOT"/lib/modules/*/ | head -1)")"
  inchroot update-initramfs -u -k "$KVER" 2>&1 | tail -3
  [ -f "$CHROOT/boot/initrd.img-$KVER" ] || die "initramfs generation produced no image"

  # --- remove build-environment trust anchors -------------------------------
  # The proxy CAs imported in stage_prepare must never reach a user's machine.
  if ls "$CHROOT"/usr/local/share/ca-certificates/*.crt >/dev/null 2>&1; then
    rm -f "$CHROOT"/usr/local/share/ca-certificates/*.crt
    inchroot update-ca-certificates --fresh >/dev/null 2>&1 || true
    say "  build-host CA certificates removed from the image"
  fi

  # --- cleanup --------------------------------------------------------------
  say "  cleaning caches"
  # NOT `apt-get autoremove`. Nothing in this image is safe to autoremove: the
  # package set is itemised rather than pulled in by metapackages, so apt sees
  # most of the desktop as an orphaned dependency. An earlier build silently
  # lost xfce4-session and x11-xserver-utils to exactly this line. Unwanted
  # packages are removed by name in hooks/post/090-cleanup.chroot instead.
  inchroot apt-get clean
  rm -f  "$CHROOT/usr/sbin/policy-rc.d"
  rm -rf "$CHROOT"/tmp/* "$CHROOT"/var/lib/apt/lists/* "$CHROOT"/var/cache/apt/archives/*.deb
  rm -rf "$CHROOT"/var/log/* "$CHROOT"/root/.cache "$CHROOT"/root/.bash_history
  : > "$CHROOT/etc/machine-id"
  rm -f "$CHROOT"/etc/ssh/ssh_host_* 2>/dev/null || true

  # Verify once more *after* the cleanup. The first call proves the build
  # installed what was asked for; this one proves the cleanup did not undo it.
  verify_manifest

  umount_pseudo
  mark_stage finalize
  ok "finalize"
}

# =============================================================================
#  STAGE: squash
# =============================================================================
stage_squash() {
  say "building squashfs"
  umount_pseudo
  mkdir -p "$ISOROOT/casper" "$ISOROOT/boot/grub" "$ISOROOT/EFI/boot" "$ISOROOT/.disk"

  KVER="$(basename "$(ls -1d "$CHROOT"/lib/modules/*/ | head -1)")"
  cp "$CHROOT/boot/vmlinuz-$KVER"    "$ISOROOT/casper/vmlinuz"
  cp "$CHROOT/boot/initrd.img-$KVER" "$ISOROOT/casper/initrd"

  # Package manifest -- casper uses this to know what to remove on install.
  inchroot dpkg-query -W --showformat='${Package} ${Version}\n' \
    > "$ISOROOT/casper/filesystem.manifest" 2>/dev/null
  cp "$ISOROOT/casper/filesystem.manifest" "$ISOROOT/casper/filesystem.manifest-desktop"
  for p in casper calamares calamares-settings-debian; do
    sed -i "/^$p /d" "$ISOROOT/casper/filesystem.manifest-desktop"
  done

  # Compression choice: zstd is what Ubuntu itself uses for live images. At
  # level 19 it lands within a few percent of xz's ratio while compressing
  # several times faster, which matters a great deal on a 2-core builder.
  # Set SQUASHFS_COMP=xz for the last few percent of size at much greater cost.
  rm -f "$ISOROOT/casper/filesystem.squashfs"
  local comp="${SQUASHFS_COMP:-zstd}"
  local -a copts
  case "$comp" in
    xz)   copts=(-comp xz -Xbcj x86) ;;
    zstd) copts=(-comp zstd -Xcompression-level 19) ;;
    *)    copts=(-comp "$comp") ;;
  esac
  # CRITICAL: unmount here, not at the top of the stage. Generating the package
  # manifest above goes through inchroot, which re-mounts /proc, /sys, /dev and
  # /run. If they are still mounted when mksquashfs runs it walks into
  # chroot/proc/kcore -- a 128 TB pseudo-file -- and the build appears to hang
  # forever at a few dozen megabytes.
  umount_pseudo
  for m in proc sys dev run; do
    mountpoint -q "$CHROOT/$m" && die "$CHROOT/$m is still mounted; refusing to squash"
  done

  # The mount points must EXIST in the image, empty. Do not add them to -e:
  # mksquashfs's exclusions drop the directory itself, not just its contents,
  # and a root filesystem with no /proc, /sys, /dev or /run cannot be booted --
  # casper fails to bind-mount them, init cannot open /dev/console, and the
  # kernel panics with "Attempted to kill init". Unmounting them above (and
  # asserting it) is what keeps their contents out; their presence is required.
  for d in proc sys dev run tmp mnt media; do
    mkdir -p "$CHROOT/$d"
  done
  chmod 1777 "$CHROOT/tmp"

  say "  compressing with $comp"
  mksquashfs "$CHROOT" "$ISOROOT/casper/filesystem.squashfs" \
    "${copts[@]}" -b 1M -noappend -no-progress -processors "$(nproc)" \
    -e tmp/assets tmp/hook.sh boot/vmlinuz* boot/initrd.img* 2>&1 | tail -4

  # Fail loudly rather than shipping an unbootable image again.
  #
  # List ONCE into a file instead of piping into `grep -q` per directory.
  # `grep -q` exits the moment it matches, which sends SIGPIPE to unsquashfs;
  # under `set -o pipefail` that makes the whole pipeline non-zero and the
  # check fails even though the directory is present. It is timing-dependent,
  # so it passes on some runs and not others -- the worst kind of test.
  local sqlist; sqlist="$(mktemp)"
  unsquashfs -l "$ISOROOT/casper/filesystem.squashfs" > "$sqlist" 2>/dev/null || true
  for d in proc sys dev run; do
    grep -qx "squashfs-root/$d" "$sqlist" \
      || { rm -f "$sqlist"; die "/$d is missing from the squashfs -- image would not boot"; }
  done
  ok "  mount points /proc /sys /dev /run present ($(wc -l < "$sqlist") entries)"
  rm -f "$sqlist"

  printf '%s' "$(du -sx --block-size=1 "$CHROOT" | cut -f1)" > "$ISOROOT/casper/filesystem.size"

  # .disk metadata -- what identifies the medium to the installer
  echo "${DISTRO_NAME} ${DISTRO_VERSION} \"${DISTRO_CODENAME}\" - Release amd64" > "$ISOROOT/.disk/info"
  echo "${DISTRO_NAME}"     > "$ISOROOT/.disk/base_installable"
  echo "live-desktop"        > "$ISOROOT/.disk/cd_type"
  echo "https://example.invalid/shellwood" > "$ISOROOT/.disk/release_notes_url"

  mark_stage squash
  ok "squashfs: $(du -h "$ISOROOT/casper/filesystem.squashfs" | cut -f1)"
}

# =============================================================================
#  STAGE: iso  -- hybrid BIOS + UEFI bootable image
# =============================================================================
stage_iso() {
  say "assembling hybrid BIOS/UEFI ISO"
  local LABEL="SHELLWOOD"

  # ---- GRUB menu -----------------------------------------------------------
  cat > "$ISOROOT/boot/grub/grub.cfg" <<EOF
set default=${GRUB_DEFAULT}
set timeout=10
set gfxpayload=keep

insmod all_video
insmod gfxterm
insmod png
terminal_output gfxterm

menuentry "Try ${DISTRO_NAME} (live session)" {
    linux  /casper/vmlinuz boot=casper quiet splash ---
    initrd /casper/initrd
}
menuentry "Try ${DISTRO_NAME} (safe graphics)" {
    linux  /casper/vmlinuz boot=casper nomodeset xforcevesa quiet splash ---
    initrd /casper/initrd
}
menuentry "Try ${DISTRO_NAME} (verbose / debug)" {
    linux  /casper/vmlinuz boot=casper debug systemd.log_level=debug ---
    initrd /casper/initrd
}
menuentry "Install ${DISTRO_NAME}" {
    linux  /casper/vmlinuz boot=casper only-ubiquity quiet splash ---
    initrd /casper/initrd
}
menuentry "Check disc for defects" {
    linux  /casper/vmlinuz boot=casper integrity-check quiet splash ---
    initrd /casper/initrd
}
menuentry "Run platform self-test (validation)" {
    linux  /casper/vmlinuz boot=casper shellwood.selftest console=tty0 console=ttyS0,115200n8 ---
    initrd /casper/initrd
}
EOF

  # ---- BIOS: El Torito core image -----------------------------------------
  # IMPORTANT: `-O i386-pc-eltorito` already prepends cdboot.img to the core
  # image. Concatenating cdboot.img again -- as a lot of hand-rolled ISO
  # recipes do -- produces a double prefix: the BIOS loads the first cdboot,
  # which jumps to what it expects to be the GRUB kernel and finds a second
  # cdboot instead. The result is a machine that prints "Booting from DVD/CD…"
  # and hangs there forever, with no error. Write grub-mkimage's output
  # directly and nothing else.
  mkdir -p "$ISOROOT/boot/grub/i386-pc"
  grub-mkimage -O i386-pc-eltorito -p /boot/grub \
    -o "$ISOROOT/boot/grub/i386-pc/eltorito.img" \
    biosdisk iso9660 part_msdos fat ext2 normal linux linux16 configfile \
    search search_label search_fs_uuid search_fs_file test all_video gfxterm \
    png echo videotest videoinfo loadenv minicmd sleep reboot halt
  cp -r /usr/lib/grub/i386-pc/*.mod /usr/lib/grub/i386-pc/*.lst "$ISOROOT/boot/grub/i386-pc/" 2>/dev/null || true

  # Sanity check: the image must begin with cdboot exactly once.
  if cmp -s -n 512 -i 2048:0 "$ISOROOT/boot/grub/i386-pc/eltorito.img" \
        /usr/lib/grub/i386-pc/cdboot.img; then
    die "eltorito.img contains a duplicated cdboot prefix -- it will not boot"
  fi

  # ---- UEFI: bootx64.efi inside a FAT El Torito image ----------------------
  grub-mkimage -O x86_64-efi -p /boot/grub -o "$BUILD/bootx64.efi" \
    part_gpt part_msdos fat iso9660 normal linux configfile \
    search search_label search_fs_uuid search_fs_file test all_video gfxterm \
    png echo efi_gop efi_uga loadenv minicmd sleep reboot halt
  cp "$BUILD/bootx64.efi" "$ISOROOT/EFI/boot/bootx64.efi"

  rm -f "$BUILD/efiboot.img"
  mkfs.vfat -n SHELLEFI -C "$BUILD/efiboot.img" 8192 >/dev/null
  mmd   -i "$BUILD/efiboot.img" ::/EFI ::/EFI/BOOT
  mcopy -i "$BUILD/efiboot.img" "$BUILD/bootx64.efi" ::/EFI/BOOT/BOOTX64.EFI
  cp "$BUILD/efiboot.img" "$ISOROOT/boot/grub/efiboot.img"

  # ---- checksums -----------------------------------------------------------
  ( cd "$ISOROOT" && find . -type f ! -name md5sum.txt ! -path './boot/grub/efiboot.img' \
      -exec md5sum {} \; > md5sum.txt )

  # ---- master image --------------------------------------------------------
  rm -f "$ISO_PATH"
  xorriso -as mkisofs \
    -iso-level 3 -full-iso9660-filenames -joliet -joliet-long -rational-rock \
    -volid "$LABEL" \
    -appid "${DISTRO_NAME} ${DISTRO_VERSION}" \
    -publisher "${DISTRO_NAME} Project" \
    -preparer "${DISTRO_NAME} build.sh" \
    -eltorito-boot boot/grub/i386-pc/eltorito.img \
      -no-emul-boot -boot-load-size 4 -boot-info-table \
      --grub2-boot-info \
    -eltorito-alt-boot \
      -e boot/grub/efiboot.img -no-emul-boot \
      -isohybrid-gpt-basdat \
    -isohybrid-mbr /usr/lib/ISOLINUX/isohdpfx.bin \
    -output "$ISO_PATH" \
    "$ISOROOT" 2>&1 | tail -6

  [ -f "$ISO_PATH" ] || die "ISO was not produced"
  ( cd "$OUT" && sha256sum "$(basename "$ISO_PATH")" > "$(basename "$ISO_PATH").sha256" )
  mark_stage iso
  ok "ISO: $ISO_PATH ($(du -h "$ISO_PATH" | cut -f1))"
}

# =============================================================================
#  driver
# =============================================================================
STAGES=("$@")
[ "${#STAGES[@]}" -eq 0 ] && STAGES=(all)
if [ "${STAGES[0]}" = "all" ]; then
  STAGES=(bootstrap prepare assets packages includes hooks finalize squash iso)
fi
for s in "${STAGES[@]}"; do
  case "$s" in
    bootstrap|prepare|assets|packages|includes|hooks|finalize|squash|iso) "stage_$s" ;;
    *) die "unknown stage: $s" ;;
  esac
done
say "done."

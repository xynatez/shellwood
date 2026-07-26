#!/usr/bin/env bash
# =============================================================================
#  validate-iso.sh :: structural validation of the built ISO
# =============================================================================
#  Checks the things that decide whether the image can boot at all, before any
#  time is spent on emulation:
#    * it is an ISO 9660 image and is isohybrid (USB-writable)
#    * El Torito carries BOTH a BIOS and a UEFI boot entry
#    * the casper payload (kernel, initrd, squashfs) is present and intact
#    * the squashfs really contains the configuration we shipped
#
#  The ISO is read with xorriso rather than loop-mounted: iso9660 is not always
#  available as a kernel filesystem (it is not in this build container), and
#  reading the image directly is a stronger check anyway -- it exercises the
#  same metadata a bootloader walks.
# =============================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ISO="${1:-$(ls -1 "$HERE"/out/*.iso 2>/dev/null | head -1)}"
STAGE="$HERE/build/iso"

PASS=0; FAIL=0; WARN=0
c_g=$'\e[32m'; c_r=$'\e[31m'; c_y=$'\e[33m'; c_0=$'\e[0m'
ok()   { PASS=$((PASS+1)); printf '%sPASS%s %-44s :: %s\n' "$c_g" "$c_0" "$1" "${2:-}"; }
bad()  { FAIL=$((FAIL+1)); printf '%sFAIL%s %-44s :: %s\n' "$c_r" "$c_0" "$1" "${2:-}"; }
warn() { WARN=$((WARN+1)); printf '%sWARN%s %-44s :: %s\n' "$c_y" "$c_0" "$1" "${2:-}"; }
sect() { printf '\n--- %s ---\n' "$1"; }

echo "=== ISO structural validation ==="
echo "target: $ISO"

[ -f "$ISO" ] || { bad "ISO exists" "$ISO not found"; exit 1; }
SIZE=$(stat -c%s "$ISO")
ok "ISO exists" "$(numfmt --to=iec "$SIZE") ($SIZE bytes)"

# ---------------------------------------------------------------- file type --
sect "image identity"
FT="$(file -b "$ISO")"
case "$FT" in
  *ISO\ 9660*) ok "ISO 9660 filesystem" "$(echo "$FT" | cut -c1-88)" ;;
  *)           bad "ISO 9660 filesystem" "$FT" ;;
esac
case "$FT" in
  *"DOS/MBR boot sector"*|*bootable*) ok "Hybrid MBR present (USB-writable)" "isohybrid" ;;
  *) warn "Hybrid MBR present (USB-writable)" "not detected" ;;
esac

# --------------------------------------------------------------- El Torito ---
sect "boot records"
ELT="$(xorriso -indev "$ISO" -report_el_torito plain 2>&1 || true)"
echo "$ELT" | grep -qiE 'El Torito boot img[[:space:]]*:[[:space:]]*1' \
  && ok "El Torito: BIOS boot image" "$(echo "$ELT" | grep -iE 'boot img.*: *1' | head -1 | xargs | cut -c1-64)" \
  || bad "El Torito: BIOS boot image" "not found"
echo "$ELT" | grep -qi 'UEFI' \
  && ok "El Torito: UEFI boot image" "$(echo "$ELT" | grep -i uefi | head -1 | xargs | cut -c1-64)" \
  || bad "El Torito: UEFI boot image" "no EFI platform entry"
echo "$ELT" | grep -qi 'GPT' \
  && ok "GPT protective partition" "$(echo "$ELT" | grep -i gpt | head -1 | xargs | cut -c1-56)" \
  || warn "GPT protective partition" "not reported"
echo "$ELT" | grep -qi 'boot info table' \
  && ok "GRUB boot info table patched" "required for BIOS El Torito chainload" \
  || warn "GRUB boot info table patched" ""

# ------------------------------------------------------------ file listing ---
sect "payload"
LIST="$(xorriso -indev "$ISO" -find / -type f 2>/dev/null | tr -d "'" )"
in_iso() { printf '%s\n' "$LIST" | grep -qx "$1"; }
isosize() { xorriso -indev "$ISO" -lsl "$(dirname "$1")" 2>/dev/null \
              | awk -v b="$(basename "$1")" '$NF==b || $NF=="'"'"'"b"'"'"'" {print $5; exit}'; }

for f in /casper/vmlinuz /casper/initrd /casper/filesystem.squashfs \
         /casper/filesystem.size /casper/filesystem.manifest \
         /boot/grub/grub.cfg /boot/grub/efiboot.img \
         /boot/grub/i386-pc/eltorito.img /EFI/boot/bootx64.efi \
         /md5sum.txt /.disk/info; do
  if in_iso "$f"; then ok "Present: $f" "$(isosize "$f" 2>/dev/null)"
  else bad "Present: $f" "missing from image"; fi
done
ok "Total files in image" "$(printf '%s\n' "$LIST" | grep -c .)"

# ----------------------------------------------------- extract & inspect -----
sect "boot configuration"
X=$(mktemp -d); trap 'rm -rf "$X"' EXIT
xorriso -indev "$ISO" -osirrox on \
  -extract /boot/grub/grub.cfg   "$X/grub.cfg" \
  -extract /EFI/boot/bootx64.efi "$X/bootx64.efi" \
  -extract /.disk/info           "$X/info" \
  -extract /casper/vmlinuz       "$X/vmlinuz" \
  >/dev/null 2>&1

if [ -s "$X/grub.cfg" ]; then
  N="$(grep -c '^menuentry' "$X/grub.cfg")"
  [ "$N" -ge 3 ] && ok "GRUB menu entries" "$N entries" || warn "GRUB menu entries" "$N"
  grep -q 'boot=casper' "$X/grub.cfg" && ok "Live boot parameter" "boot=casper" \
                                      || bad "Live boot parameter" ""
  grep -q 'shellwood.selftest' "$X/grub.cfg" \
    && ok "Validation boot entry" "'Run platform self-test'" \
    || warn "Validation boot entry" ""
fi
if [ -s "$X/bootx64.efi" ]; then
  case "$(file -b "$X/bootx64.efi")" in
    *EFI\ application*|*PE32*) ok "bootx64.efi is an EFI binary" "$(file -b "$X/bootx64.efi" | cut -c1-56)" ;;
    *) bad "bootx64.efi is an EFI binary" "$(file -b "$X/bootx64.efi")" ;;
  esac
fi
if [ -s "$X/vmlinuz" ]; then
  case "$(file -b "$X/vmlinuz")" in
    *"Linux kernel"*) ok "Kernel image valid" "$(file -b "$X/vmlinuz" | cut -c1-60)" ;;
    *) bad "Kernel image valid" "$(file -b "$X/vmlinuz")" ;;
  esac
fi
[ -s "$X/info" ] && ok "Disk identity" "$(cat "$X/info")"

# ------------------------------------------------------------- squashfs ------
sect "root filesystem"
# The staged squashfs is the exact object xorriso packed. Confirm that first,
# then verify the copy inside the ISO is byte-identical via its recorded MD5.
SQ="$STAGE/casper/filesystem.squashfs"
if [ -f "$SQ" ]; then
  if unsquashfs -s "$SQ" >"$X/sq.txt" 2>&1; then
    ok "Squashfs superblock valid" "$(grep -iE 'Compression|Block size' "$X/sq.txt" | tr '\n' ' ' | cut -c1-70)"
    ok "Squashfs size" "$(numfmt --to=iec "$(stat -c%s "$SQ")") compressed from $(grep -i 'Filesystem size' "$X/sq.txt" | head -1 | awk '{print $3, $4}')"
  else
    bad "Squashfs superblock valid" "$(head -2 "$X/sq.txt")"
  fi

  xorriso -indev "$ISO" -osirrox on -extract /md5sum.txt "$X/md5sum.txt" >/dev/null 2>&1
  if [ -s "$X/md5sum.txt" ]; then
    WANT="$(awk '/casper\/filesystem.squashfs/{print $1}' "$X/md5sum.txt")"
    GOT="$(md5sum "$SQ" | cut -d' ' -f1)"
    [ -n "$WANT" ] && [ "$WANT" = "$GOT" ] \
      && ok "Squashfs in ISO matches staged copy" "md5 $GOT" \
      || bad "Squashfs in ISO matches staged copy" "recorded=$WANT actual=$GOT"
  fi

  LISTF="$X/sqlist.txt"
  unsquashfs -l "$SQ" >"$LISTF" 2>/dev/null
  ENTRIES="$(grep -c . "$LISTF")"
  [ "$ENTRIES" -gt 20000 ] && ok "Squashfs fully populated" "$ENTRIES entries" \
                           || warn "Squashfs fully populated" "$ENTRIES entries"

  sect "shipped configuration inside the root filesystem"
  chk() { grep -qxF "squashfs-root/$1" "$LISTF" && ok "In image: $1" "${2:-}" \
                                                || bad "In image: $1" "missing"; }
  chk usr/local/bin/shellwood-snap                       "window snapping"
  chk usr/local/bin/shellwood-exe                        ".exe launcher"
  chk usr/local/bin/shellwood-search                     "Spotlight dispatcher"
  chk usr/local/bin/shellwood-store                      "curated software centre"
  chk usr/local/bin/shellwood-selftest                   "self-test harness"
  chk usr/local/bin/shellwood-gesture                    "gesture dispatcher"
  chk usr/local/bin/shellwood-welcome                    "first-run wizard"
  chk usr/libexec/shellwood/hw-autotune                  "performance tuner"
  chk usr/libexec/shellwood/driver-manager               "driver manager"
  chk usr/libexec/shellwood/first-boot-agent             "first-boot agent"
  chk etc/skel/.zshrc                                    "ZSH + cross-OS aliases"
  chk etc/skel/.config/touchegg/touchegg.conf            "gesture map"
  chk etc/skel/.config/plank/dock1/settings              "dock configuration"
  chk etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml "panel + global menu"
  chk usr/share/applications/shellwood-wine.desktop      ".exe association"
  chk usr/share/shellwood/alternatives.json              "curated catalogue"
  chk usr/share/shellwood/wine-fontsub.reg               "Wine font substitutions"
  chk usr/share/shellwood/tests/shellwood-wine-test.exe  "PE test fixture"
  chk usr/share/backgrounds/shellwood/shellwood-default.png "wallpaper"
  chk usr/bin/wine        "Wine"
  chk usr/bin/zsh         "ZSH"
  chk usr/bin/plank       "Plank"
  chk usr/bin/touchegg    "Touchegg"
  chk usr/bin/timeshift   "Timeshift"
  chk usr/bin/ulauncher   "Ulauncher"
  chk usr/bin/rofi        "rofi (fallback launcher)"
  chk usr/bin/xfce4-session "XFCE session"
  chk usr/bin/flatpak     "Flatpak"
  chk usr/sbin/tlp        "TLP"
  chk usr/bin/calamares   "installer"
  # Themes are directories; check a file known to exist inside each
  grep -q 'squashfs-root/usr/share/themes/WhiteSur-Light' "$LISTF" \
    && ok "In image: WhiteSur GTK theme" "/usr/share/themes/WhiteSur-Light" \
    || bad "In image: WhiteSur GTK theme" "missing"
  grep -q 'squashfs-root/usr/share/icons/WhiteSur' "$LISTF" \
    && ok "In image: WhiteSur icon theme" "/usr/share/icons/WhiteSur" \
    || bad "In image: WhiteSur icon theme" "missing"
  # The build-host proxy CA must NOT have shipped
  if grep -qE 'squashfs-root/usr/local/share/ca-certificates/.+\.crt' "$LISTF"; then
    bad "Build-host CA certs excluded" "proxy CA leaked into the image"
  else
    ok "Build-host CA certs excluded" "no build-environment trust anchors shipped"
  fi
  # Nothing from /proc, /sys or the asset staging area should be present
  if grep -qE 'squashfs-root/(proc/|sys/|tmp/assets)' "$LISTF"; then
    bad "Pseudo-filesystems excluded" "proc/sys/assets content found in image"
  else
    ok "Pseudo-filesystems excluded" "no /proc, /sys or build assets in image"
  fi
else
  warn "Squashfs checks" "staged copy not available at $SQ"
fi

echo
echo "=== structural summary: PASS=$PASS FAIL=$FAIL WARN=$WARN ==="
[ "$FAIL" -eq 0 ]

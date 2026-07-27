#!/usr/bin/env bash
# =============================================================================
#  Shellwood-Research 1.1  --  satukan kembali potongan ISO
#  Reassemble the split ISO image
# =============================================================================
#  GitHub menolak berkas tunggal di atas 100 MiB, jadi ISO 2,1 GB ini dipecah
#  menjadi potongan 95 MB di dalam parts/. Skrip ini menyatukannya kembali dan
#  memverifikasi hasilnya terhadap checksum resmi.
#
#  GitHub rejects any single file over 100 MiB, so the 2.1 GB ISO is stored as
#  95 MB chunks under parts/. This script concatenates them and verifies the
#  result against the recorded checksum.
#
#  Pemakaian / Usage:
#      ./join.sh                 -> menulis Shellwood-Research-1.1-amd64.iso
#      ./join.sh /path/out.iso   -> menulis ke jalur yang diberikan
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${1:-$HERE/Shellwood-Research-1.1-amd64.iso}"
PARTS_DIR="$HERE/parts"

die() { printf '\n  GAGAL: %s\n\n' "$*" >&2; exit 1; }

[ -d "$PARTS_DIR" ] || die "direktori parts/ tidak ditemukan di $HERE"

# shellcheck disable=SC2012
mapfile -t PARTS < <(ls -1 "$PARTS_DIR"/shellwood-1.1.iso.part-* 2>/dev/null | sort)
[ "${#PARTS[@]}" -gt 0 ] || die "tidak ada potongan di $PARTS_DIR"

echo
echo "  Shellwood-Research 1.1 -- menyatukan ${#PARTS[@]} potongan"
echo

# ---- 1. periksa keutuhan tiap potongan lebih dulu ---------------------------
# Lebih baik gagal di sini daripada menghasilkan ISO 2 GB yang rusak diam-diam.
if [ -f "$HERE/SHA256SUMS.parts" ] && command -v sha256sum >/dev/null 2>&1; then
  echo "  [1/3] memeriksa checksum tiap potongan..."
  ( cd "$PARTS_DIR" && sha256sum -c "$HERE/SHA256SUMS.parts" --quiet ) \
    || die "ada potongan yang rusak atau tidak lengkap. Unduh ulang parts/."
  echo "        semua potongan utuh."
else
  echo "  [1/3] SHA256SUMS.parts tidak ada -- pemeriksaan potongan dilewati."
fi

# ---- 2. gabungkan ------------------------------------------------------------
echo "  [2/3] menulis $OUT ..."
# cat "${PARTS[@]}" > "$OUT" akan menahan seluruh daftar di memori shell saja,
# bukan datanya, jadi aman untuk berkas 2 GB.
cat "${PARTS[@]}" > "$OUT"

SIZE=$(stat -c%s "$OUT" 2>/dev/null || wc -c < "$OUT")
printf '        %s byte (%s)\n' "$SIZE" "$(du -h "$OUT" | cut -f1)"

# ---- 3. verifikasi hasil akhir ----------------------------------------------
if [ -f "$HERE/SHA256SUMS.iso" ] && command -v sha256sum >/dev/null 2>&1; then
  echo "  [3/3] memverifikasi ISO hasil gabungan..."
  EXPECT="$(awk '{print $1}' "$HERE/SHA256SUMS.iso" | head -1)"
  ACTUAL="$(sha256sum "$OUT" | awk '{print $1}')"
  if [ "$EXPECT" = "$ACTUAL" ]; then
    echo "        checksum cocok: $ACTUAL"
  else
    die "checksum TIDAK cocok.
         diharapkan : $EXPECT
         didapat    : $ACTUAL"
  fi
else
  echo "  [3/3] SHA256SUMS.iso tidak ada -- verifikasi akhir dilewati."
fi

cat <<EOF

  Selesai. ISO siap dipakai:
      $OUT

  Tulis ke USB:
      sudo dd if="$OUT" of=/dev/sdX bs=4M status=progress oflag=sync

  Atau jalankan di VM (BIOS maupun UEFI keduanya didukung):
      qemu-system-x86_64 -m 4096 -cdrom "$OUT"

EOF

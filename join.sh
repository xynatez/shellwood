#!/usr/bin/env bash
# =============================================================================
#  Reassemble the Shellwood-Research ISO from its parts.
# =============================================================================
#  GitHub rejects any single file over 100 MB, so the 1.93 GiB image is stored
#  here as 21 sequential chunks. Concatenating them in order reproduces the
#  original image byte for byte; the SHA-256 below proves it.
#
#  Usage:  ./join.sh [output.iso]
# =============================================================================
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
OUT="${1:-Shellwood-Research-1.0-amd64.iso}"

command -v sha256sum >/dev/null || { echo "sha256sum is required" >&2; exit 1; }

echo "==> verifying the 21 parts"
( cd parts && sha256sum -c ../SHA256SUMS.parts --quiet ) \
  || { echo "part checksums do not match -- re-download the parts" >&2; exit 1; }

echo "==> concatenating -> $OUT"
# Numeric-sorted so part10 cannot come before part2 under an odd locale.
cat $(ls -1 parts/*.part* | sort -V) > "$OUT"

echo "==> verifying the assembled image"
EXPECT="$(awk '{print $1}' SHA256SUMS.iso)"
ACTUAL="$(sha256sum "$OUT" | awk '{print $1}')"
if [ "$EXPECT" = "$ACTUAL" ]; then
  printf '\n  OK  %s\n      sha256 %s\n      %s bytes\n\n' \
    "$OUT" "$ACTUAL" "$(stat -c%s "$OUT")"
  echo "Write it to a USB stick with:"
  echo "    sudo dd if=$OUT of=/dev/sdX bs=4M status=progress oflag=sync"
else
  echo "CHECKSUM MISMATCH" >&2
  echo "  expected $EXPECT" >&2
  echo "  actual   $ACTUAL" >&2
  exit 1
fi

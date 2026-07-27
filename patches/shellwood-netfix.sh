#!/usr/bin/env bash
# =============================================================================
#  shellwood-netfix.sh  --  perbaikan jaringan Shellwood-Research 1.0
# =============================================================================
#  MASALAH
#  -------
#  Paket network-manager Ubuntu memasang berkas
#
#      /usr/lib/NetworkManager/conf.d/10-globally-managed-devices.conf
#
#  yang berisi:
#
#      unmanaged-devices=*,except:type:wifi,except:type:gsm,except:type:cdma
#
#  Itu varian untuk instalasi SERVER. Artinya: NetworkManager hanya mengurus
#  wifi/gsm/cdma dan sengaja MENGABAIKAN ethernet (karena di server ethernet
#  diurus netplan/systemd-networkd).
#
#  Ubuntu Desktop menimpa berkas itu dengan berkas kosong. Image ini dibangun
#  dari debootstrap minbase tanpa paket ubuntu-desktop, sehingga tidak pernah
#  mendapat penimpaan tersebut -- kesalahan pada proses build image, bukan pada
#  konfigurasi Anda.
#
#  Akibatnya:
#    * Di mesin virtual (VirtualBox/VMware/QEMU) tidak ada perangkat wifi sama
#      sekali, hanya ethernet virtual. NetworkManager tidak mengelola apa pun,
#      jadi jaringan MATI TOTAL dan menu Wi-Fi kosong.
#    * Di laptop fisik, wifi jalan tetapi kabel LAN tidak.
#
#  Masalah kedua: /usr/lib/NetworkManager/conf.d/10-dns-resolved.conf memaksa
#  "dns=systemd-resolved", padahal paket systemd-resolved tidak terpasang di
#  image ini. DNS jadi tidak pernah ditulis: IP bisa didapat, tetapi nama domain
#  tidak bisa diresolusi.
#
#  YANG DILAKUKAN SKRIP INI
#  ------------------------
#    1. Mengosongkan 10-globally-managed-devices.conf (seperti Ubuntu Desktop).
#    2. Menambah /etc/NetworkManager/conf.d/99-shellwood-manage-all.conf sebagai
#       lapis kedua yang tetap berlaku walau paket network-manager diperbarui.
#    3. Menyetel dns=default agar NetworkManager menulis /etc/resolv.conf sendiri.
#    4. Menambah /etc/netplan/01-network-manager-all.yaml (renderer NetworkManager).
#    5. Menjadikan semua perangkat "managed" dan menyalakan ulang NetworkManager.
#    6. Memverifikasi hasilnya dan melaporkan status.
#
#  Aman dijalankan berulang kali (idempoten). Cadangan berkas asli disimpan di
#  /var/backups/shellwood/ -- sengaja DI LUAR conf.d, karena berkas cadangan
#  yang diletakkan di dalam direktori konfigurasi akan ikut terbaca oleh
#  perkakas yang memindai direktori itu dan membuat hasil pemeriksaan keliru.
#
#  PEMAKAIAN
#    sudo bash shellwood-netfix.sh          # perbaiki
#    sudo bash shellwood-netfix.sh --check  # hanya periksa, tanpa mengubah
#    sudo bash shellwood-netfix.sh --undo   # kembalikan seperti semula
# =============================================================================
set -uo pipefail

GMD=/usr/lib/NetworkManager/conf.d/10-globally-managed-devices.conf
MANAGE=/etc/NetworkManager/conf.d/99-shellwood-manage-all.conf
DNSCONF=/etc/NetworkManager/conf.d/99-shellwood-dns.conf
NETPLAN=/etc/netplan/01-network-manager-all.yaml
BAKDIR=/var/backups/shellwood

g=$'\e[32m'; r=$'\e[31m'; y=$'\e[33m'; b=$'\e[1m'; n=$'\e[0m'
[ -t 1 ] || { g=""; r=""; y=""; b=""; n=""; }
say()  { printf '%s==>%s %s\n' "$b" "$n" "$*"; }
ok()   { printf '  %sOK%s   %s\n' "$g" "$n" "$*"; }
bad()  { printf '  %sGAGAL%s %s\n' "$r" "$n" "$*"; }
warn() { printf '  %s!%s    %s\n' "$y" "$n" "$*"; }

MODE="${1:-apply}"

# ------------------------------------------------------------------ root -----
if [ "$MODE" != "--check" ] && [ "$(id -u)" -ne 0 ]; then
  echo "Jalankan dengan sudo:  sudo bash $0 ${MODE#apply}" >&2
  exit 1
fi

# ---------------------------------------------------------------- laporan ----
report() {
  say "Status jaringan sekarang"
  local rule
  # Hanya *.conf: itulah yang dibaca NetworkManager. Memindai seluruh isi
  # direktori akan ikut menangkap berkas cadangan dan salinan lama.
  rule="$(grep -hs '^unmanaged-devices=' /usr/lib/NetworkManager/conf.d/*.conf \
          /etc/NetworkManager/conf.d/*.conf 2>/dev/null | tail -1)"
  case "$rule" in
    *'*,except'*) bad "aturan berlaku: ${rule}  <-- ethernet diabaikan" ;;
    '')           ok  "tidak ada aturan unmanaged-devices (semua dikelola)" ;;
    *)            ok  "aturan berlaku: ${rule:-'(kosong)'}" ;;
  esac

  local dns
  dns="$(grep -hs '^dns=' /usr/lib/NetworkManager/conf.d/*.conf \
         /etc/NetworkManager/conf.d/*.conf /etc/NetworkManager/NetworkManager.conf \
         2>/dev/null | tail -1 | cut -d= -f2)"
  if [ "$dns" = "systemd-resolved" ] && ! command -v resolvectl >/dev/null 2>&1; then
    bad "dns=systemd-resolved tetapi systemd-resolved tidak terpasang"
  else
    ok "mode DNS: ${dns:-default}"
  fi

  if command -v nmcli >/dev/null 2>&1; then
    echo
    printf '  %-14s %-12s %s\n' "PERANGKAT" "TIPE" "STATUS"
    nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null | grep -v '^lo:' \
      | awk -F: '{printf "  %-14s %-12s %s\n", $1, $2, $3}' || true
  fi

  echo
  if command -v ip >/dev/null 2>&1; then
    local addrs
    addrs="$(ip -4 -brief addr show scope global 2>/dev/null | awk '{print $1" "$3}' | paste -sd', ' -)"
    [ -n "$addrs" ] && ok "alamat IP: $addrs" || warn "belum ada alamat IP"
  fi
  echo "  DNS terkonfigurasi: $(grep -c '^nameserver' /etc/resolv.conf 2>/dev/null || echo 0) server"
}

# ------------------------------------------------------------------ undo -----
if [ "$MODE" = "--undo" ]; then
  say "Mengembalikan konfigurasi semula"
  [ -f "$BAKDIR/10-globally-managed-devices.conf" ] && \
    { mv -f "$BAKDIR/10-globally-managed-devices.conf" "$GMD"; ok "dipulihkan: $GMD"; }
  rm -f "$MANAGE" "$DNSCONF" && ok "dihapus: berkas 99-shellwood-*"
  [ -f "$BAKDIR/01-network-manager-all.yaml" ] \
    && mv -f "$BAKDIR/01-network-manager-all.yaml" "$NETPLAN" || rm -f "$NETPLAN"
  systemctl restart NetworkManager 2>/dev/null && ok "NetworkManager dimulai ulang"
  exit 0
fi

# ----------------------------------------------------------------- check -----
if [ "$MODE" = "--check" ]; then
  report
  exit 0
fi

# ----------------------------------------------------------------- apply -----
say "Menerapkan perbaikan jaringan Shellwood-Research"

# 0) Bersihkan konfigurasi NetworkManager yang rusak.
#    Satu berkas cacat di conf.d membuat NetworkManager MENOLAK SELURUH
#    konfigurasi dan gagal start. Ini mudah terjadi bila perintah perbaikan
#    disalin-tempel dan backslash pada "\n" hilang di perjalanan, sehingga
#    berkas berisi satu baris "[main]ndns=default" alih-alih dua baris.
#
#    Jangan menebak keabsahan berkas dengan pola sendiri: "[main]ndns=default"
#    diawali "[" sehingga lolos heuristik sederhana, padahal ditolak parser.
#    Tanyakan langsung kepada NetworkManager berkas mana yang gagal dibaca --
#    ia menyebut nama berkasnya -- lalu buang berkas itu saja.
say "Memeriksa berkas konfigurasi NetworkManager yang rusak"
if command -v NetworkManager >/dev/null 2>&1; then
  BROKEN=0
  for _ in 1 2 3 4 5; do
    BADFILE="$(NetworkManager --print-config 2>&1 \
               | sed -n 's|^Failed to read configuration: \([^:]*\):.*|\1|p' | head -1)"
    [ -z "$BADFILE" ] && break
    [ -f "$BADFILE" ] || break
    mkdir -p "$BAKDIR"; cp -a "$BADFILE" "$BAKDIR/" 2>/dev/null || true
    ISI="$(head -c 60 "$BADFILE" | tr -d '\n')"
    rm -f "$BADFILE"
    bad "dibuang (ditolak NetworkManager): $BADFILE"
    echo "        isinya: '$ISI'"
    BROKEN=$((BROKEN+1))
  done
  [ "$BROKEN" -eq 0 ] && ok "tidak ada berkas konfigurasi yang rusak" \
                      || ok "$BROKEN berkas rusak dibuang (cadangan di $BAKDIR/)"
else
  warn "NetworkManager tidak ditemukan, lewati pemeriksaan"
fi

# 1) kosongkan berkas biang masalah, simpan cadangan sekali saja
if [ -f "$GMD" ] && grep -q 'unmanaged-devices=\*' "$GMD" 2>/dev/null; then
  # Cadangan disimpan DI LUAR conf.d. Menaruhnya di dalam direktori itu
  # membuat berkas cadangan ikut terbaca oleh perkakas apa pun yang memindai
  # direktori tersebut, sehingga pemeriksaan bisa melaporkan aturan lama yang
  # sebenarnya sudah tidak berlaku.
  mkdir -p "$BAKDIR"
  [ -f "$BAKDIR/10-globally-managed-devices.conf" ] || cp -a "$GMD" "$BAKDIR/"
  : > "$GMD"
  ok "dikosongkan: $GMD (cadangan: $BAKDIR/)"
else
  ok "$GMD sudah tidak bermasalah"
fi

# 2) lapis kedua di /etc (menang atas /usr/lib, tahan pembaruan paket)
mkdir -p /etc/NetworkManager/conf.d
cat > "$MANAGE" <<'EOF'
# Shellwood-Research: NetworkManager mengelola SEMUA perangkat jaringan.
# Menimpa /usr/lib/NetworkManager/conf.d/10-globally-managed-devices.conf yang
# secara bawaan hanya mengizinkan wifi/gsm/cdma sehingga ethernet diabaikan.
[keyfile]
unmanaged-devices=
EOF
ok "ditulis: $MANAGE"

# 3) DNS ditangani NetworkManager sendiri (systemd-resolved tidak terpasang)
if command -v resolvectl >/dev/null 2>&1 && systemctl is-enabled systemd-resolved >/dev/null 2>&1; then
  ok "systemd-resolved tersedia, mode DNS dibiarkan apa adanya"
else
  cat > "$DNSCONF" <<'EOF'
# Shellwood-Research: systemd-resolved tidak terpasang pada image ini, jadi
# NetworkManager harus menulis /etc/resolv.conf sendiri.
[main]
dns=default
EOF
  ok "ditulis: $DNSCONF (dns=default)"
fi

# 4) netplan menyerahkan semua perangkat ke NetworkManager
if [ -d /etc/netplan ]; then
  mkdir -p "$BAKDIR"
  [ -f "$NETPLAN" ] && [ ! -f "$BAKDIR/01-network-manager-all.yaml" ] \
    && cp -a "$NETPLAN" "$BAKDIR/" || true
  cat > "$NETPLAN" <<'EOF'
network:
  version: 2
  renderer: NetworkManager
EOF
  chmod 600 "$NETPLAN"
  ok "ditulis: $NETPLAN"
  command -v netplan >/dev/null 2>&1 && netplan generate >/dev/null 2>&1 || true
fi

# 5) resolv.conf statis peninggalan build menghalangi NM
if [ -f /etc/resolv.conf ] && [ ! -L /etc/resolv.conf ] && ! grep -q 'NetworkManager' /etc/resolv.conf 2>/dev/null; then
  mkdir -p "$BAKDIR"; cp -a /etc/resolv.conf "$BAKDIR/resolv.conf" 2>/dev/null || true
  printf '# Ditulis ulang oleh NetworkManager saat koneksi aktif.\nnameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf
  ok "disegarkan: /etc/resolv.conf"
fi


# 5b) Validasi konfigurasi SEBELUM menyalakan ulang layanan. Lebih baik ketahuan
#     di sini daripada NetworkManager gagal start dan jaringan mati sama sekali.
if command -v NetworkManager >/dev/null 2>&1; then
  VOUT="$(NetworkManager --print-config 2>&1)"
  if printf '%s' "$VOUT" | grep -q 'Failed to read configuration'; then
    bad "konfigurasi masih tidak valid:"
    printf '%s\n' "$VOUT" | grep 'Failed to read' | sed 's/^/         /'
    echo "         Jalankan skrip ini sekali lagi -- berkas cacat akan dibuang." >&2
    exit 1
  fi
  ok "konfigurasi NetworkManager valid"
fi

# 6) muat ulang dan paksa semua perangkat menjadi managed
say "Menyalakan ulang NetworkManager"
systemctl restart NetworkManager 2>/dev/null && ok "NetworkManager dimulai ulang" \
  || warn "gagal restart NetworkManager (sistem tanpa systemd?)"

sleep 3
if command -v nmcli >/dev/null 2>&1; then
  nmcli general reload 2>/dev/null || true
  for dev in $(nmcli -t -f DEVICE,STATE device 2>/dev/null | awk -F: '$2=="unmanaged"{print $1}'); do
    [ "$dev" = "lo" ] && continue
    nmcli device set "$dev" managed yes 2>/dev/null && ok "diaktifkan: $dev"
  done
  # picu DHCP pada perangkat kabel yang masih terputus
  sleep 3
  for dev in $(nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null \
               | awk -F: '$2=="ethernet" && $3!="connected"{print $1}'); do
    nmcli device connect "$dev" >/dev/null 2>&1 && ok "tersambung: $dev" \
      || warn "$dev belum tersambung (periksa mode jaringan VM: NAT/Bridged)"
  done
fi

echo
report

echo
say "Uji koneksi"
if ping -c1 -W3 1.1.1.1 >/dev/null 2>&1; then
  ok "IP terjangkau (ping 1.1.1.1)"
  if getent hosts deb.debian.org >/dev/null 2>&1 || getent hosts archive.ubuntu.com >/dev/null 2>&1; then
    ok "DNS berfungsi -- internet sudah hidup"
  else
    bad "IP jalan tetapi DNS gagal. Coba: sudo nmcli connection modify \"\$(nmcli -t -f NAME connection show --active | head -1)\" ipv4.dns 1.1.1.1 && sudo nmcli connection up \"\$(nmcli -t -f NAME connection show --active | head -1)\""
  fi
else
  warn "belum ada balasan ping."
  echo "     Periksa pengaturan adaptor jaringan VM Anda:"
  echo "       VirtualBox : Settings > Network > Adapter 1 > Attached to: NAT (atau Bridged)"
  echo "       VMware     : VM Settings > Network Adapter > NAT"
  echo "       QEMU       : -netdev user,id=n0 -device e1000,netdev=n0"
fi

echo
say "Selesai."
echo "  Catatan: di dalam mesin virtual tidak ada perangkat Wi-Fi sama sekali --"
echo "  VM selalu mendapat kartu ETHERNET virtual, jadi menu Wi-Fi memang akan"
echo "  tetap kosong. Itu normal. Wi-Fi baru muncul di laptop/PC fisik."
echo
echo "  Sesi live bersifat sementara: setelah reboot perbaikan ini hilang."
echo "  Pada sistem yang sudah diinstal ke disk, perbaikan bersifat permanen."

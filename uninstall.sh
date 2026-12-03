#!/usr/bin/env bash
# =====================================================================
#  uninstall.sh — lepas semua pengaturan router dari sistem.
#  Folder /opt/router TIDAK dihapus.   Pemakaian: sudo ./uninstall.sh
# =====================================================================
set -u
ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=router.conf
source "$ROUTER_DIR/router.conf"
[[ $EUID -eq 0 ]] || { echo "Jalankan dengan sudo"; exit 1; }

echo "Ini akan mematikan router dan menghapus profil jaringan router-*."
read -r -p "Lanjut? (y/N) " ans
[[ $ans == y || $ans == Y ]] || exit 0

for u in router-hotspot router-failover router-dnsmasq router-firewall; do
  systemctl disable --now "$u" 2>/dev/null
  rm -f "/etc/systemd/system/$u.service"
done
systemctl daemon-reload

# Hapus route failover yang mungkin tertinggal
while ip -4 route del default metric 50 2>/dev/null; do :; done
while ip -6 route del unreachable default metric 50 2>/dev/null; do :; done

for c in router-lan-port router-lan router-wan2 router-wan1; do
  nmcli connection delete "$c" 2>/dev/null
done

if [[ -L /etc/NetworkManager/conf.d/99-router-unmanaged.conf ]]; then
  rm -f /etc/NetworkManager/conf.d/99-router-unmanaged.conf
  nmcli device set "$WIFI_IF" managed yes 2>/dev/null
fi

# ip_forward tidak dimatikan saat ini juga (Docker juga memakainya); hilang setelah reboot
rm -f /etc/sysctl.d/99-router.conf

echo "Selesai. Sambungkan lagi WiFi server ke ONT kalau perlu:  nmcli device wifi connect <SSID> --ask"

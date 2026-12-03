#!/usr/bin/env bash
# =====================================================================
#  uninstall.sh — remove all router settings from the system.
#  The /opt/router folder is NOT deleted.   Usage: sudo ./uninstall.sh
# =====================================================================
set -u
ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=router.conf
source "$ROUTER_DIR/router.conf"
[[ $EUID -eq 0 ]] || { echo "Run with sudo"; exit 1; }

echo "This will stop the router and remove all router-* network profiles."
read -r -p "Continue? (y/N) " ans
[[ $ans == y || $ans == Y ]] || exit 0

for u in router-hotspot router-failover router-dnsmasq router-firewall; do
  systemctl disable --now "$u" 2>/dev/null
  rm -f "/etc/systemd/system/$u.service"
done
systemctl daemon-reload

# Remove any leftover failover routes
while ip -4 route del default metric 50 2>/dev/null; do :; done
while ip -6 route del unreachable default metric 50 2>/dev/null; do :; done

for c in router-lan-port router-lan router-wan2 router-wan1; do
  nmcli connection delete "$c" 2>/dev/null
done

if [[ -L /etc/NetworkManager/conf.d/99-router-unmanaged.conf ]]; then
  rm -f /etc/NetworkManager/conf.d/99-router-unmanaged.conf
  nmcli device set "$WIFI_IF" managed yes 2>/dev/null
fi

# ip_forward is not disabled immediately (Docker uses it too); gone after reboot
rm -f /etc/sysctl.d/99-router.conf

echo "Done. Reconnect server WiFi to the modem if needed:  nmcli device wifi connect <SSID> --ask"

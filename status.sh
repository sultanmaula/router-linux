#!/usr/bin/env bash
# =====================================================================
#  status.sh — router status summary.   Usage: sudo ./status.sh
# =====================================================================
ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=router.conf
source "$ROUTER_DIR/router.conf"

h() { printf '\n\033[1m== %s ==\033[0m\n' "$*"; }

h "Interfaces"
for i in "$WAN1_IF" "$WAN2_IF" "$LAN_IF" "$LAN_BRIDGE"; do
  [[ -n $i ]] || continue
  ip -br addr show dev "$i" 2>/dev/null || echo "$i  (not found)"
done
if [[ $HOTSPOT_ENABLE == yes ]]; then
  echo "Hotspot: $HOTSPOT_SSID on $WIFI_IF (channel $HOTSPOT_CHANNEL)"
  command -v iw &>/dev/null && echo "Connected WiFi clients: $(iw dev "$WIFI_IF" station dump 2>/dev/null | grep -c '^Station')"
fi

h "Active internet path"
state=$(cat "$ROUTER_DIR/data/failover.state" 2>/dev/null || echo "?")
case $state in
  wan1) echo "IndiHome ($WAN1_IF)" ;;
  wan2) echo "MiFi ($WAN2_IF)  <- IndiHome is down" ;;
  *)    echo "unknown (failover service not running?)" ;;
esac
ip -4 route show default

h "Internet test per path"
for pair in "IndiHome:$WAN1_IF" "MiFi:$WAN2_IF"; do
  name=${pair%%:*}; ifc=${pair#*:}
  if ping -n -q -I "$ifc" -c 1 -W 2 1.1.1.1 &>/dev/null; then r="OK"; else r="FAIL"; fi
  printf '%-9s %-18s %s\n' "$name" "($ifc)" "$r"
done

h "Services"
for u in router-firewall router-dnsmasq router-failover router-hotspot; do
  printf '%-17s %s\n' "$u" "$(systemctl is-active "$u" 2>/dev/null)"
done

h "DHCP clients (home devices)"
LEASES="$ROUTER_DIR/data/dnsmasq.leases"
if [[ -s $LEASES ]]; then
  printf '%-16s %-18s %s\n' "IP" "MAC" "NAME"
  awk '{printf "%-16s %-18s %s\n", $3, $2, $4}' "$LEASES"
else
  echo "(none yet)"
fi

h "Recent failover log"
tail -n 5 "$ROUTER_DIR/logs/failover.log" 2>/dev/null || echo "(none yet)"

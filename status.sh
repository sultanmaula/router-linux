#!/usr/bin/env bash
# =====================================================================
#  status.sh — ringkasan kondisi router.   Pemakaian: sudo ./status.sh
# =====================================================================
ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=router.conf
source "$ROUTER_DIR/router.conf"

h() { printf '\n\033[1m== %s ==\033[0m\n' "$*"; }

h "Interface"
for i in "$WAN1_IF" "$WAN2_IF" "$LAN_IF" "$LAN_BRIDGE"; do
  [[ -n $i ]] || continue
  ip -br addr show dev "$i" 2>/dev/null || echo "$i  (tidak ditemukan)"
done
if [[ $HOTSPOT_ENABLE == yes ]]; then
  echo "Hotspot: $HOTSPOT_SSID di $WIFI_IF (channel $HOTSPOT_CHANNEL)"
  command -v iw &>/dev/null && echo "Klien WiFi tersambung: $(iw dev "$WIFI_IF" station dump 2>/dev/null | grep -c '^Station')"
fi

h "Jalur internet aktif"
state=$(cat "$ROUTER_DIR/data/failover.state" 2>/dev/null || echo "?")
case $state in
  wan1) echo "IndiHome ($WAN1_IF)" ;;
  wan2) echo "MiFi ($WAN2_IF)  <- IndiHome sedang bermasalah" ;;
  *)    echo "belum diketahui (service failover belum jalan?)" ;;
esac
ip -4 route show default

h "Tes internet per jalur"
for pair in "IndiHome:$WAN1_IF" "MiFi:$WAN2_IF"; do
  name=${pair%%:*}; ifc=${pair#*:}
  if ping -n -q -I "$ifc" -c 1 -W 2 1.1.1.1 &>/dev/null; then r="OK"; else r="GAGAL"; fi
  printf '%-9s %-18s %s\n' "$name" "($ifc)" "$r"
done

h "Service"
for u in router-firewall router-dnsmasq router-failover router-hotspot; do
  printf '%-17s %s\n' "$u" "$(systemctl is-active "$u" 2>/dev/null)"
done

h "Klien DHCP (perangkat rumah)"
LEASES="$ROUTER_DIR/data/dnsmasq.leases"
if [[ -s $LEASES ]]; then
  printf '%-16s %-18s %s\n' "IP" "MAC" "NAMA"
  awk '{printf "%-16s %-18s %s\n", $3, $2, $4}' "$LEASES"
else
  echo "(belum ada)"
fi

h "Catatan failover terakhir"
tail -n 5 "$ROUTER_DIR/logs/failover.log" 2>/dev/null || echo "(belum ada)"

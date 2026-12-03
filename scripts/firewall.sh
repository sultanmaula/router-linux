#!/usr/bin/env bash
# =====================================================================
#  firewall.sh — muat / lepas aturan NAT & firewall router
#  Dipanggil oleh service router-firewall.  Pemakaian: firewall.sh start|stop
# =====================================================================
set -euo pipefail

ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../router.conf
source "$ROUTER_DIR/router.conf"

# Docker mengatur FORWARD (iptables) ke DROP. Tanpa izin di DOCKER-USER,
# trafik dari perangkat rumah ikut terblokir. Fungsi ini hanya jalan
# kalau Docker memang terpasang.
docker_rules() {
  command -v iptables >/dev/null || return 0
  iptables -n -L DOCKER-USER >/dev/null 2>&1 || return 0
  local r1=(-i "$LAN_BRIDGE" -j ACCEPT)
  local r2=(-o "$LAN_BRIDGE" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT)
  if [[ $1 == add ]]; then
    iptables -C DOCKER-USER "${r2[@]}" 2>/dev/null || iptables -I DOCKER-USER "${r2[@]}"
    iptables -C DOCKER-USER "${r1[@]}" 2>/dev/null || iptables -I DOCKER-USER "${r1[@]}"
  else
    iptables -D DOCKER-USER "${r1[@]}" 2>/dev/null || true
    iptables -D DOCKER-USER "${r2[@]}" 2>/dev/null || true
  fi
}

case "${1:-start}" in
  start)
    nft -f "$ROUTER_DIR/generated/nftables.nft"
    docker_rules add
    echo "Firewall & NAT router aktif"
    ;;
  stop)
    nft delete table inet router 2>/dev/null || true
    docker_rules del
    echo "Firewall & NAT router dilepas"
    ;;
  *)
    echo "Pemakaian: $0 start|stop" >&2
    exit 1
    ;;
esac

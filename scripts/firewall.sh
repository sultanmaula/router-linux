#!/usr/bin/env bash
# =====================================================================
#  firewall.sh — load / unload NAT & firewall rules
#  Called by the router-firewall service.  Usage: firewall.sh start|stop
# =====================================================================
set -euo pipefail

ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../router.conf
source "$ROUTER_DIR/router.conf"

# Docker sets the FORWARD chain (iptables) to DROP. Without rules in
# DOCKER-USER, traffic from home devices is blocked too. This function
# only runs if Docker is actually installed.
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
    echo "Router firewall & NAT active"
    ;;
  stop)
    nft delete table inet router 2>/dev/null || true
    docker_rules del
    echo "Router firewall & NAT removed"
    ;;
  *)
    echo "Usage: $0 start|stop" >&2
    exit 1
    ;;
esac

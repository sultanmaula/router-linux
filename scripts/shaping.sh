#!/usr/bin/env bash
# =====================================================================
#  shaping.sh — per-client bandwidth limits via tc HTB
#  Called by the router-shaping service.  Usage: shaping.sh start|stop
# =====================================================================
set -euo pipefail

ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../router.conf
source "$ROUTER_DIR/router.conf"

# Shape on the physical LAN port, not the bridge master.
# tc qdiscs on a bridge interface are unreliable for routed traffic —
# the kernel applies them inconsistently depending on packet path.
PHY="${LAN_IF:?LAN_IF is not set in router.conf}"
IFB_DEV="ifb-router"

start() {
  if [[ ${#BANDWIDTH_LIMITS[@]} -eq 0 ]]; then
    echo "No bandwidth limits configured — shaping skipped."
    exit 0
  fi

  modprobe ifb 2>/dev/null || true
  ip link add "$IFB_DEV" type ifb 2>/dev/null || true
  ip link set "$IFB_DEV" up

  # Clean slate (physical port + any leftover bridge rules)
  tc qdisc del dev "$PHY"      root    2>/dev/null || true
  tc qdisc del dev "$PHY"      ingress 2>/dev/null || true
  tc qdisc del dev "$LAN_BRIDGE" root  2>/dev/null || true
  tc qdisc del dev "$LAN_BRIDGE" ingress 2>/dev/null || true
  tc qdisc del dev "$IFB_DEV"  root    2>/dev/null || true

  # Egress on physical port = download for LAN clients
  tc qdisc add dev "$PHY" root handle 1: htb default 999
  tc class add dev "$PHY" parent 1: classid 1:999 htb rate 1gbit burst 1500k cburst 1500k

  # Ingress on physical port = upload from LAN clients → redirect to IFB
  tc qdisc add dev "$PHY" handle ffff: ingress
  tc filter add dev "$PHY" parent ffff: protocol ip u32 match u32 0 0 \
    action mirred egress redirect dev "$IFB_DEV"

  tc qdisc add dev "$IFB_DEV" root handle 1: htb default 999
  tc class add dev "$IFB_DEV" parent 1: classid 1:999 htb rate 1gbit burst 1500k cburst 1500k

  local idx=1
  for entry in "${BANDWIDTH_LIMITS[@]}"; do
    IFS=',' read -r ip dl ul <<< "$entry"
    tc class  add dev "$PHY"     parent 1: classid "1:$idx" htb rate "$dl" ceil "$dl" burst 150k cburst 150k
    tc filter add dev "$PHY"     parent 1: protocol ip u32 match ip dst "$ip/32" flowid "1:$idx"
    tc class  add dev "$IFB_DEV" parent 1: classid "1:$idx" htb rate "$ul" ceil "$ul" burst 150k cburst 150k
    tc filter add dev "$IFB_DEV" parent 1: protocol ip u32 match ip src "$ip/32" flowid "1:$idx"
    echo "  limit $ip  down=${dl}  up=${ul}"
    ((idx++))
  done

  echo "Bandwidth shaping active (${#BANDWIDTH_LIMITS[@]} rule(s)) on $PHY"
}

stop() {
  tc qdisc del dev "$PHY"      root    2>/dev/null || true
  tc qdisc del dev "$PHY"      ingress 2>/dev/null || true
  tc qdisc del dev "$IFB_DEV"  root    2>/dev/null || true
  ip link del "$IFB_DEV"               2>/dev/null || true
  echo "Bandwidth shaping removed"
}

case "${1:-start}" in
  start) start ;;
  stop)  stop  ;;
  *)     echo "Usage: $0 start|stop" >&2; exit 1 ;;
esac

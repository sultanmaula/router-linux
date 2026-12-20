#!/usr/bin/env bash
# =====================================================================
#  failover.sh — monitor IndiHome (WAN1), switch to MiFi (WAN2) on failure
#  Runs continuously as the router-failover service.
#
#  How it works:
#   - Every CHECK_INTERVAL seconds, ping CHECK_TARGETS via WAN1 only.
#   - FAIL_THRESHOLD consecutive failures -> add a default route via
#     MiFi with metric 50 (higher priority than IndiHome).
#   - RECOVER_THRESHOLD consecutive successes -> remove metric-50 route,
#     traffic returns to IndiHome.
# =====================================================================
set -u

ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../router.conf
source "$ROUTER_DIR/router.conf"

STATE_FILE="$ROUTER_DIR/data/failover.state"
LOG_FILE="$ROUTER_DIR/logs/failover.log"
OVERRIDE_METRIC=50
mkdir -p "$ROUTER_DIR/data" "$ROUTER_DIR/logs"

log() {
  local msg
  msg="$(date '+%F %T') $*"
  echo "$msg"
  echo "$msg" >> "$LOG_FILE"
}

tg_alert() {
  [[ -z "${TELEGRAM_TOKEN:-}" || -z "${TELEGRAM_CHAT_ID:-}" ]] && return 0
  curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" \
    --data-urlencode "text=$1" \
    -d "chat_id=${TELEGRAM_CHAT_ID}" \
    -d "parse_mode=HTML" \
    >/dev/null 2>&1 &
}

# Is internet reachable via a specific interface?
wan_ok() {
  local ifc=$1 t
  ip link show "$ifc" &>/dev/null || return 1
  for t in $CHECK_TARGETS; do
    ping -n -q -I "$ifc" -c 1 -W 2 "$t" &>/dev/null && return 0
  done
  return 1
}

wan2_gateway() {
  ip -4 route show default dev "$WAN2_IF" 2>/dev/null | awk '/via/ {print $3; exit}'
}

override_active() {
  ip -4 route show default | grep -q "metric $OVERRIDE_METRIC"
}

flush_conntrack() {
  # Flush old connections so they reconnect immediately via the new path
  if command -v conntrack &>/dev/null; then conntrack -F &>/dev/null || true; fi
}

use_wan2() {
  local gw
  gw=$(wan2_gateway)
  if [[ -z $gw ]]; then
    log "MiFi ($WAN2_IF) has no gateway, aborting switch"
    return 1
  fi
  ip -4 route replace default via "$gw" dev "$WAN2_IF" metric "$OVERRIDE_METRIC"
  # Disable IPv6 temporarily so apps use IPv4 via MiFi right away
  ip -6 route replace unreachable default metric "$OVERRIDE_METRIC" 2>/dev/null || true
  flush_conntrack
  echo "wan2" > "$STATE_FILE"
}

use_wan1() {
  while ip -4 route del default metric "$OVERRIDE_METRIC" 2>/dev/null; do :; done
  while ip -6 route del unreachable default metric "$OVERRIDE_METRIC" 2>/dev/null; do :; done
  flush_conntrack
  echo "wan1" > "$STATE_FILE"
}

# ---- start: always begin on IndiHome ----
use_wan1
state="wan1"
fails=0
oks=0
log "Failover started. WAN1=$WAN1_IF (IndiHome), WAN2=$WAN2_IF (MiFi)"

while true; do
  if wan_ok "$WAN1_IF"; then
    oks=$((oks + 1)); fails=0
  else
    fails=$((fails + 1)); oks=0
  fi

  if [[ $state == wan1 ]] && ((fails >= FAIL_THRESHOLD)); then
    if wan_ok "$WAN2_IF"; then
      if use_wan2; then
        state="wan2"
        log "IndiHome DOWN -> switching to MiFi"
        tg_alert "$(printf '🔴 <b>Router Failover</b>\nIndiHome <b>DOWN</b> → pindah ke MiFi\n📅 %s' "$(date '+%F %T')")"
      fi
    elif ((fails == FAIL_THRESHOLD)); then
      log "IndiHome DOWN, MiFi also has no internet"
      tg_alert "$(printf '⚠️ <b>Router Alert</b>\nIndiHome DOWN, MiFi juga tidak ada internet\n📅 %s' "$(date '+%F %T')")"
    fi

  elif [[ $state == wan2 ]]; then
    if ((oks >= RECOVER_THRESHOLD)); then
      use_wan1
      state="wan1"
      log "IndiHome BACK -> returning from MiFi"
      tg_alert "$(printf '🟢 <b>Router Failover</b>\nIndiHome <b>PULIH</b> → kembali dari MiFi\n📅 %s' "$(date '+%F %T')")"
    elif ! override_active && wan_ok "$WAN2_IF"; then
      # Route lost (e.g. MiFi unplugged and re-plugged) -> restore it
      use_wan2 && log "MiFi route restored"
    fi
  fi

  sleep "$CHECK_INTERVAL"
done

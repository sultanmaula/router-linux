#!/usr/bin/env bash
# =====================================================================
#  failover.sh — pantau IndiHome (WAN1), pindah ke MiFi (WAN2) kalau putus
#  Dijalankan terus-menerus oleh service router-failover.
#
#  Cara kerja:
#   - Tiap CHECK_INTERVAL detik, ping CHECK_TARGETS lewat WAN1 saja.
#   - Gagal FAIL_THRESHOLD kali berturut-turut -> pasang default route
#     lewat MiFi dengan metric 50 (lebih prioritas dari IndiHome).
#   - Sukses RECOVER_THRESHOLD kali berturut-turut -> route metric 50
#     dihapus, trafik kembali lewat IndiHome.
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

# Internet lewat interface tertentu bisa dipakai?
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
  # Putus koneksi lama supaya langsung tersambung ulang lewat jalur baru
  if command -v conntrack &>/dev/null; then conntrack -F &>/dev/null || true; fi
}

use_wan2() {
  local gw
  gw=$(wan2_gateway)
  if [[ -z $gw ]]; then
    log "MiFi ($WAN2_IF) belum punya gateway, batal pindah"
    return 1
  fi
  ip -4 route replace default via "$gw" dev "$WAN2_IF" metric "$OVERRIDE_METRIC"
  # Matikan IPv6 sementara supaya aplikasi langsung pakai IPv4 lewat MiFi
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

# ---- mulai: selalu dari IndiHome ----
use_wan1
state="wan1"
fails=0
oks=0
log "Failover mulai. WAN1=$WAN1_IF (IndiHome), WAN2=$WAN2_IF (MiFi)"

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
        log "IndiHome PUTUS -> pindah ke MiFi"
      fi
    elif ((fails == FAIL_THRESHOLD)); then
      log "IndiHome PUTUS, MiFi juga tidak ada internet"
    fi

  elif [[ $state == wan2 ]]; then
    if ((oks >= RECOVER_THRESHOLD)); then
      use_wan1
      state="wan1"
      log "IndiHome NORMAL lagi -> kembali dari MiFi"
    elif ! override_active && wan_ok "$WAN2_IF"; then
      # Route hilang (mis. MiFi dicabut lalu dicolok lagi) -> pasang ulang
      use_wan2 && log "Route MiFi dipasang ulang"
    fi
  fi

  sleep "$CHECK_INTERVAL"
done

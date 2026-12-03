#!/usr/bin/env bash
# =====================================================================
#  apply.sh — terapkan semua pengaturan dari router.conf
#  Aman dijalankan berulang kali.   Pemakaian:  sudo ./apply.sh
# =====================================================================
set -euo pipefail

ROUTER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GEN="$ROUTER_DIR/generated"
UNITS="router-firewall router-dnsmasq router-failover router-hotspot"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Jalankan dengan sudo:  sudo $0"
# shellcheck source=router.conf
source "$ROUTER_DIR/router.conf"

LAN_ADDR="$LAN_NET.1"
LAN_SUBNET="$LAN_NET.0/24"

# ---------------------------------------------------------------------
info "1/7 Cek kebutuhan"
# ---------------------------------------------------------------------
missing=()
for c in nmcli nft ip ping dnsmasq; do command -v "$c" >/dev/null || missing+=("$c"); done
if [[ $HOTSPOT_ENABLE == yes ]]; then command -v hostapd >/dev/null || missing+=("hostapd"); fi
((${#missing[@]} == 0)) || die "Program belum terpasang: ${missing[*]}  (lihat Langkah 0 di panduan)"
systemctl is-active --quiet NetworkManager || die "NetworkManager tidak aktif. Lihat Langkah 0 di panduan."
command -v conntrack >/dev/null || warn "Paket 'conntrack' belum ada (opsional): koneksi lama tidak di-reset saat failover."
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  warn "UFW aktif. Forwarding bisa diblokir UFW. Lihat bagian Troubleshooting di panduan."
fi

for v in WAN1_IF WAN2_IF LAN_NET; do [[ -n ${!v} ]] || die "$v di router.conf masih kosong"; done
[[ $WAN1_IF != "$WAN2_IF" ]] || die "WAN1_IF dan WAN2_IF harus berbeda"
ip link show "$WAN1_IF" &>/dev/null || die "Interface $WAN1_IF (WAN1_IF) tidak ditemukan. Cek dengan: ip -br link"
if [[ -n $LAN_IF ]]; then
  [[ $LAN_IF != "$WAN1_IF" && $LAN_IF != "$WAN2_IF" ]] || die "LAN_IF harus berbeda dari WAN1_IF dan WAN2_IF"
  ip link show "$LAN_IF" &>/dev/null || die "Interface $LAN_IF (LAN_IF) tidak ditemukan. Kosongkan LAN_IF kalau belum punya USB-LAN."
elif [[ $HOTSPOT_ENABLE != yes ]]; then
  die "LAN_IF kosong dan hotspot mati: perangkat rumah tidak punya jalan masuk. Isi LAN_IF atau set HOTSPOT_ENABLE=\"yes\"."
fi
ip link show "$WAN2_IF" &>/dev/null || warn "Interface MiFi $WAN2_IF belum terdeteksi (belum dicolok?). Tetap dilanjutkan."
if [[ $HOTSPOT_ENABLE == yes ]]; then
  ip link show "$WIFI_IF" &>/dev/null || die "Interface WiFi $WIFI_IF tidak ditemukan"
  ((${#HOTSPOT_PASS} >= 8)) || die "HOTSPOT_PASS minimal 8 karakter"
fi

mkdir -p "$GEN/systemd" "$ROUTER_DIR/data" "$ROUTER_DIR/logs" "$ROUTER_DIR/custom"
touch "$ROUTER_DIR/custom/dnsmasq-extra.conf" "$ROUTER_DIR/custom/nftables-extra.nft"
chmod +x "$ROUTER_DIR"/*.sh "$ROUTER_DIR"/scripts/*.sh
chmod 600 "$ROUTER_DIR/router.conf"   # berisi password hotspot

# ---------------------------------------------------------------------
info "2/7 Membuat file konfigurasi di generated/"
# ---------------------------------------------------------------------
HEADER="# Dibuat otomatis oleh apply.sh dari router.conf — JANGAN diedit langsung"

# --- sysctl: izinkan forwarding ---
cat > "$GEN/sysctl.conf" <<EOF
$HEADER
net.ipv4.ip_forward = 1
EOF

# --- dnsmasq: DHCP + DNS untuk LAN ---
{
  echo "$HEADER"
  cat <<EOF
interface=$LAN_BRIDGE
bind-dynamic
domain-needed
bogus-priv
no-resolv
cache-size=1000
local=/$LAN_DOMAIN/
domain=$LAN_DOMAIN
expand-hosts
host-record=$SERVER_NAME.$LAN_DOMAIN,$SERVER_NAME,$LAN_ADDR
dhcp-authoritative
dhcp-range=$LAN_NET.$DHCP_START,$LAN_NET.$DHCP_END,255.255.255.0,$DHCP_LEASE
dhcp-option=option:router,$LAN_ADDR
dhcp-option=option:dns-server,$LAN_ADDR
dhcp-leasefile=$ROUTER_DIR/data/dnsmasq.leases
EOF
  for s in $DNS_UPSTREAM; do echo "server=$s"; done
  for l in "${STATIC_LEASES[@]}"; do echo "dhcp-host=$l"; done
  echo "conf-file=$ROUTER_DIR/custom/dnsmasq-extra.conf"
} > "$GEN/dnsmasq.conf"

# --- nftables: NAT + firewall (tabel sendiri, tidak mengganggu Docker) ---
WAN_SET="\"$WAN1_IF\", \"$WAN2_IF\""
WAN1_TCP_RULE=""
if [[ -n ${WAN1_ALLOW_TCP// /} ]]; then
  WAN1_TCP_RULE="iifname \"$WAN1_IF\" tcp dport { ${WAN1_ALLOW_TCP// /, } } accept"
fi
cat > "$GEN/nftables.nft" <<EOF
$HEADER
table inet router {}
delete table inet router

table inet router {
  chain input {
    type filter hook input priority filter; policy accept;
    ct state established,related accept
    ct state invalid drop
    iifname "lo" accept
    iifname "$LAN_BRIDGE" accept
    meta l4proto { icmp, ipv6-icmp } accept
    iifname { $WAN_SET } udp dport { 68, 546 } accept
    $WAN1_TCP_RULE
    iifname { $WAN_SET } drop
  }

  chain forward {
    type filter hook forward priority filter; policy accept;
    tcp flags syn tcp option maxseg size set rt mtu
    ct state established,related accept
    ct state invalid drop
    iifname "$LAN_BRIDGE" oifname { $WAN_SET } accept
    iifname { $WAN_SET } oifname "$LAN_BRIDGE" drop
  }

  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname { $WAN_SET } ip saddr $LAN_SUBNET masquerade
  }
}

include "$ROUTER_DIR/custom/nftables-extra.nft"
EOF

# --- hostapd: hotspot 2.4 GHz (opsional) ---
cat > "$GEN/hostapd.conf" <<EOF
$HEADER
interface=$WIFI_IF
bridge=$LAN_BRIDGE
driver=nl80211
country_code=$HOTSPOT_COUNTRY
ieee80211d=1
hw_mode=g
channel=$HOTSPOT_CHANNEL
ieee80211n=1
wmm_enabled=1
ssid=$HOTSPOT_SSID
auth_algs=1
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=$HOTSPOT_PASS
EOF
chmod 600 "$GEN/hostapd.conf"

# --- NetworkManager: lepaskan WiFi supaya bisa dipakai hostapd ---
cat > "$GEN/nm-unmanaged.conf" <<EOF
$HEADER
[keyfile]
unmanaged-devices=interface-name:$WIFI_IF
EOF

# --- systemd units ---
cat > "$GEN/systemd/router-firewall.service" <<EOF
$HEADER
[Unit]
Description=Router: firewall & NAT (nftables)
After=network-pre.target docker.service
Wants=network-pre.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$ROUTER_DIR/scripts/firewall.sh start
ExecStop=$ROUTER_DIR/scripts/firewall.sh stop

[Install]
WantedBy=multi-user.target
EOF

cat > "$GEN/systemd/router-dnsmasq.service" <<EOF
$HEADER
[Unit]
Description=Router: DHCP & DNS untuk LAN (dnsmasq)
After=network.target NetworkManager.service router-firewall.service

[Service]
ExecStart=$(command -v dnsmasq || echo /usr/sbin/dnsmasq) --keep-in-foreground --conf-file=$GEN/dnsmasq.conf --pid-file=$ROUTER_DIR/data/dnsmasq.pid
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

cat > "$GEN/systemd/router-failover.service" <<EOF
$HEADER
[Unit]
Description=Router: failover IndiHome -> MiFi
After=NetworkManager.service router-firewall.service

[Service]
ExecStart=$ROUTER_DIR/scripts/failover.sh
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

cat > "$GEN/systemd/router-hotspot.service" <<EOF
$HEADER
[Unit]
Description=Router: hotspot WiFi 2.4 GHz (hostapd)
After=NetworkManager.service router-dnsmasq.service

[Service]
ExecStartPre=-/usr/sbin/rfkill unblock wlan
ExecStart=$(command -v hostapd || echo /usr/sbin/hostapd) $GEN/hostapd.conf
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

nft -c -f "$GEN/nftables.nft" || die "Aturan nftables tidak valid (cek custom/nftables-extra.nft)"
dnsmasq --test --conf-file="$GEN/dnsmasq.conf" >/dev/null 2>&1 \
  || die "Config dnsmasq tidak valid (cek custom/dnsmasq-extra.conf atau STATIC_LEASES)"

# ---------------------------------------------------------------------
info "3/7 Menautkan ke sistem (symlink)"
# ---------------------------------------------------------------------
ln -sfn "$GEN/sysctl.conf" /etc/sysctl.d/99-router.conf
sysctl -q -p /etc/sysctl.d/99-router.conf
for u in $UNITS; do ln -sfn "$GEN/systemd/$u.service" "/etc/systemd/system/$u.service"; done
systemctl daemon-reload

# ---------------------------------------------------------------------
info "4/7 Profil NetworkManager"
# ---------------------------------------------------------------------
nm_upsert() {  # nama tipe [properti nilai]...
  local name=$1 type=$2; shift 2
  if nmcli -g NAME connection show | grep -Fxq "$name"; then
    nmcli connection modify "$name" "$@"
  else
    nmcli connection add type "$type" con-name "$name" "$@" >/dev/null
  fi
}
nm_up() { nmcli connection up "$1" >/dev/null 2>&1 || warn "Belum bisa mengaktifkan $1 (kabel/USB belum tersambung?)"; }

nm_upsert router-wan1 ethernet connection.interface-name "$WAN1_IF" \
  connection.autoconnect yes connection.autoconnect-priority 100 \
  ipv4.method auto ipv4.route-metric "$WAN1_METRIC" \
  ipv6.method auto ipv6.route-metric "$WAN1_METRIC"
nm_upsert router-wan2 ethernet connection.interface-name "$WAN2_IF" \
  connection.autoconnect yes connection.autoconnect-priority 100 \
  ipv4.method auto ipv4.route-metric "$WAN2_METRIC" \
  ipv6.method auto ipv6.route-metric "$WAN2_METRIC"
nm_upsert router-lan bridge connection.interface-name "$LAN_BRIDGE" \
  connection.autoconnect yes connection.autoconnect-priority 100 bridge.stp no \
  ipv4.method manual ipv4.addresses "$LAN_ADDR/24" ipv4.never-default yes \
  ipv6.method disabled
nm_up router-lan
if [[ -n $LAN_IF ]]; then
  nm_upsert router-lan-port ethernet connection.interface-name "$LAN_IF" \
    connection.autoconnect yes connection.autoconnect-priority 100 \
    connection.master "$LAN_BRIDGE" connection.slave-type bridge
  nm_up router-lan-port
else
  # Belum ada USB-LAN: perangkat rumah hanya lewat hotspot WiFi laptop
  nmcli connection delete router-lan-port &>/dev/null || true
fi
nm_up router-wan1
ip link show "$WAN2_IF" &>/dev/null && nm_up router-wan2

# ---------------------------------------------------------------------
info "5/7 Firewall & NAT"
# ---------------------------------------------------------------------
systemctl enable --quiet router-firewall
systemctl restart router-firewall

# ---------------------------------------------------------------------
info "6/7 DHCP/DNS dan failover"
# ---------------------------------------------------------------------
systemctl enable --quiet router-dnsmasq router-failover
systemctl restart router-dnsmasq router-failover

# ---------------------------------------------------------------------
info "7/7 Hotspot WiFi laptop: $HOTSPOT_ENABLE"
# ---------------------------------------------------------------------
NM_CONF=/etc/NetworkManager/conf.d/99-router-unmanaged.conf
if [[ $HOTSPOT_ENABLE == yes ]]; then
  ln -sfn "$GEN/nm-unmanaged.conf" "$NM_CONF"          # permanen (setelah reboot)
  nmcli device set "$WIFI_IF" managed no               # langsung berlaku sekarang
  systemctl enable --quiet router-hotspot
  systemctl restart router-hotspot
else
  systemctl disable --now --quiet router-hotspot 2>/dev/null || true
  if [[ -L $NM_CONF ]]; then
    rm -f "$NM_CONF"
    nmcli device set "$WIFI_IF" managed yes 2>/dev/null || true
  fi
fi

echo
info "Selesai. Ringkasan kondisi router:"
"$ROUTER_DIR/status.sh"

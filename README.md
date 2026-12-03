# Router rumah (dual-WAN IndiHome + MiFi)

## Cara pakai

1. Clone repo dan masuk ke direktori:
   ```bash
   git clone https://github.com/sultanmaula/router-linux.git
   cd router-linux
   ```
2. Buat file config dari template:
   ```bash
   cp router.conf.example router.conf
   ```
3. Edit `router.conf` — sesuaikan nama interface, IP LAN, SSID, dan password hotspot.
   Cek nama interface yang tersedia dengan: `ip -br link`
4. Terapkan config:
   ```bash
   sudo ./apply.sh
   ```
   Aman diulang setiap kali `router.conf` diubah.
5. Cek kondisi: `sudo ./status.sh`
6. Lepas semuanya: `sudo ./uninstall.sh`

Tambahan manual: `custom/dnsmasq-extra.conf` dan `custom/nftables-extra.nft`.
Folder `generated/` dibuat ulang oleh apply.sh — jangan diedit langsung.
Log failover: `logs/failover.log` atau `journalctl -u router-failover -f`.

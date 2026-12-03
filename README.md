# Router rumah (dual-WAN IndiHome + MiFi)

1. Edit `router.conf` (nama interface, IP LAN, hotspot).
2. Jalankan `sudo ./apply.sh` — aman diulang setiap kali config diubah.
3. Cek kondisi: `sudo ./status.sh`
4. Lepas semuanya: `sudo ./uninstall.sh`

Tambahan manual: `custom/dnsmasq-extra.conf` dan `custom/nftables-extra.nft`.
Folder `generated/` dibuat ulang oleh apply.sh — jangan diedit langsung.
Log failover: `logs/failover.log` atau `journalctl -u router-failover -f`.

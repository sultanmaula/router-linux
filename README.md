# Home Router (Dual-WAN IndiHome + MiFi)

## Usage

1. Clone the repo and enter the directory:
   ```bash
   git clone https://github.com/sultanmaula/router-linux.git
   cd router-linux
   ```
2. Create the config file from the template:
   ```bash
   cp router.conf.example router.conf
   ```
3. Edit `router.conf` — set your interface names, LAN IP, SSID, and hotspot password.
   Check available interfaces with: `ip -br link`
4. Apply the config:
   ```bash
   sudo ./apply.sh
   ```
   Safe to re-run whenever `router.conf` changes.
5. Check status: `sudo ./status.sh`
6. Remove everything: `sudo ./uninstall.sh`

Custom additions: `custom/dnsmasq-extra.conf` and `custom/nftables-extra.nft`.
The `generated/` folder is rebuilt by apply.sh — do not edit directly.
Failover log: `logs/failover.log` or `journalctl -u router-failover -f`.

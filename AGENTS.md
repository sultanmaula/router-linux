# Panduan: Laptop Server Linux jadi Router Dual-WAN

Dec 3, 2026 · @Sultan Maula Chamzah

## Gambaran & topologi

Laptop server jadi pusat jaringan rumah: internet masuk dari ONT IndiHome (kabel) dan MiFi E5577 (USB), lalu dibagikan lewat USB-to-LAN ke router bekas yang berfungsi sebagai Access Point. Kalau IndiHome putus, semua perangkat rumah dan aplikasi di server otomatis pindah ke MiFi.

&#91;embedded content: topologi jaringan · 2 WAN, 1 LAN\]

Jaringan rumah yang baru memakai `192.168.10.x`, terpisah dari jaringan ONT (`192.168.1.x`) dan MiFi (`192.168.8.x`).

## Mode sementara: hanya hotspot laptop

Selama belum punya USB-to-LAN adapter dan router bekas, semua perangkat rumah konek ke hotspot WiFi laptop (2.4 GHz). Failover tetap berjalan normal. `router.conf` di paket sudah diset untuk mode ini:

```bash
LAN_IF=""                 # kosong = belum ada USB-LAN
HOTSPOT_ENABLE="yes"
WIFI_IF="wlp3s0"          # sesuaikan dengan ip -br link
HOTSPOT_SSID="Rumah-Server"
HOTSPOT_PASS="ganti-password-ini"
HOTSPOT_CHANNEL="6"
```

Yang berbeda dari panduan lengkap:

- **Butuh kabel LAN dari ONT ke port LAN laptop.** WiFi laptop sekarang dipakai untuk memancar, jadi tidak bisa lagi dipakai untuk menerima WiFi dari ONT.
- **Lewati Langkah 5** (router bekas). Setelah `apply.sh`, sambungkan HP, TV, CCTV, dan **MacBook** ke WiFi `Rumah-Server`.
- **MacBook pindah ke WiFi**, jangan dicolok kabel ke ONT. Kalau tetap di ONT, MacBook tidak ikut failover dan tidak bisa SSH ke server setelah `WAN1_ALLOW_TCP` dikosongkan.
- **Matikan WiFi ONT** setelah semua perangkat pindah, supaya tidak ada yang tersambung di luar jalur failover.

Nanti kalau USB-to-LAN dan router bekas sudah ada, cukup isi `LAN_IF`, lalu jalankan lagi `sudo ./apply.sh`. Hotspot boleh tetap nyala bersamaan, karena keduanya satu jaringan `192.168.10.x`.

## Nanti: upgrade ke dongle + Access Point

Script-nya tidak perlu diganti. Cukup ubah dua nilai di `router.conf`, lalu jalankan `apply.sh` lagi. Router bekas akan memancarkan WiFi lebih kuat (bisa 5 GHz), dan MacBook bisa kembali pakai kabel.

|  | Sekarang (hotspot) | Nanti (dongle + AP) |
| --- | --- | --- |
| `LAN_IF` | `""` | `"enx..."` (nama dongle) |
| `HOTSPOT_ENABLE` | `"yes"` | `"no"` (disarankan) atau tetap `"yes"` |
| WiFi rumah | Laptop, 2.4 GHz, ±20–50 Mbps | Router bekas, 2.4 + 5 GHz (kalau didukung) |
| MacBook | WiFi ke hotspot | Kabel ke port LAN router bekas |
| Jaringan | `192.168.10.x` | Tetap `192.168.10.x`, IP perangkat biasanya tetap sama |

Langkah upgrade:

1. **Atur router bekas** dulu di luar jaringan: reset, lalu ubah ke mode Access Point (atau matikan DHCP server-nya). Beri WiFi-nya **nama dan password yang sama** dengan hotspot (`Rumah-Server`), supaya HP, TV, dan CCTV pindah sendiri tanpa disetting ulang.
2. **Colok dongle USB-A to LAN** ke laptop, lalu cari namanya: `ip -br link` (muncul interface baru `enx...`).
3. **Sambungkan kabel** dari dongle ke **port LAN** router bekas (bukan port WAN).
4. **Edit router.conf:**

```bash
LAN_IF="enx..."            # nama dongle dari langkah 2
HOTSPOT_ENABLE="no"
```

5. **Terapkan:** `cd /opt/router && sudo ./apply.sh`. Hotspot laptop mati, dan perangkat yang tadinya di hotspot otomatis pindah ke WiFi router bekas karena nama dan password-nya sama.
6. **Pindahkan MacBook ke kabel:** colok dongle USB-C to LAN ke port LAN router bekas.
7. **Cek:** `sudo ./status.sh`. Interface dongle harus `UP`, dan daftar "Klien DHCP" berisi perangkat rumah.

Kalau mau hotspot laptop tetap menyala sebagai WiFi kedua, biarkan `HOTSPOT_ENABLE="yes"`, tapi beri nama berbeda dan pakai channel yang berjauhan (misalnya hotspot channel 1, router bekas channel 11). Untuk rumah kecil, satu AP biasanya sudah cukup.

Kalau ada masalah, kembali ke mode hotspot dengan membalik dua nilai tadi (`LAN_IF=""`, `HOTSPOT_ENABLE="yes"`), lalu `sudo ./apply.sh`.

## Struktur folder /opt/router

Semua pengaturan router ada di satu folder. Sehari-hari kamu cukup mengedit `router.conf`, lalu menjalankan `sudo ./apply.sh`. File di `/etc` hanya berupa symlink yang menunjuk ke folder ini, jadi tidak ada config yang tercecer.

```
/opt/router/
├── router.conf          ← SATU-SATUNYA file yang biasanya diedit
├── apply.sh             ← terapkan semua pengaturan (aman dijalankan berulang)
├── status.sh            ← cek kondisi router dengan cepat
├── uninstall.sh         ← kembalikan server seperti semula
├── scripts/
│   ├── firewall.sh      ← muat aturan NAT/firewall (+ perbaikan untuk Docker)
│   └── failover.sh      ← pantau IndiHome, pindah ke MiFi kalau putus
├── custom/
│   ├── dnsmasq-extra.conf   ← tambahan DHCP/DNS manual (tidak ditimpa apply.sh)
│   └── nftables-extra.nft   ← tambahan aturan firewall manual
├── generated/           ← hasil buatan apply.sh, JANGAN diedit manual
│   ├── nftables.nft, dnsmasq.conf, sysctl.conf, hostapd.conf
│   └── systemd/router-*.service
├── data/                ← daftar klien DHCP & status failover
└── logs/failover.log    ← catatan kapan pindah IndiHome ↔ MiFi
```

| Komponen | Dipakai untuk | Service |
| --- | --- | --- |
| NetworkManager | Koneksi WAN1, WAN2, dan bridge LAN `br-lan` | bawaan sistem (profil `router-*`) |
| nftables | NAT (berbagi internet) + firewall | `router-firewall` |
| dnsmasq | DHCP + DNS untuk perangkat rumah | `router-dnsmasq` |
| failover.sh | Pindah otomatis IndiHome ↔ MiFi | `router-failover` |
| hostapd (opsional) | Hotspot 2.4 GHz dari WiFi laptop | `router-hotspot` |

## Persiapan (Langkah 0)

Yang perlu dibeli cuma USB-to-LAN adapter. Router bekas dibutuhkan kalau WiFi rumah tidak mau mengandalkan hotspot laptop.

| Barang | Wajib? | Catatan |
| --- | --- | --- |
| USB-to-LAN adapter (USB 3.0, Gigabit) | Ya | Jalur keluar ke jaringan rumah |
| Router bekas (mode Access Point) | Disarankan | Sekaligus jadi switch untuk MacBook, CCTV, TV |
| Kabel LAN × 2 | Ya | ONT → laptop, laptop (USB-LAN) → router bekas |
| USB hub berdaya | Opsional | Kalau port USB laptop kurang |
| Paket `conntrack` | Opsional | Koneksi lama langsung tersambung ulang saat failover |

Jalankan pengecekan ini di laptop server **sebelum** memasang apa pun:

```bash
# 1. NetworkManager harus aktif (harus muncul: active)
systemctl is-active NetworkManager

# 2. Program yang dibutuhkan
sudo apt update
sudo apt install -y nftables dnsmasq-base conntrack
# hanya kalau mau hotspot dari WiFi laptop:
sudo apt install -y hostapd

# 3. Cek UFW (sebaiknya: inactive)
sudo ufw status

# 4. Cek Docker (kalau ada, apply.sh otomatis menyesuaikan)
docker ps 2>/dev/null && echo "Docker terpasang"
```

Catatan hasil pengecekan:

- **NetworkManager tidak aktif** (biasanya di Ubuntu Server murni): pasang dulu dengan `sudo apt install network-manager`, lalu ubah `renderer: NetworkManager` di file `/etc/netplan/*.yaml` dan jalankan `sudo netplan apply`. Lakukan langsung di depan laptop, bukan lewat SSH.
- **Paket `dnsmasq` (bukan `dnsmasq-base`) sudah terpasang**: matikan service bawaannya dengan `sudo systemctl disable --now dnsmasq`, karena kita memakai service sendiri.
- **UFW aktif**: UFW memblokir forwarding secara default. Lihat bagian Troubleshooting.

## Langkah 1–4: Pasang dan jalankan

### Langkah 1: Salin folder ke server

Download `router.tar.gz` dari chat ke MacBook, lalu kirim ke server dan ekstrak ke `/opt`:

```bash
# di MacBook
scp ~/Downloads/router.tar.gz sultan@<ip-server>:~

# di server
sudo tar xzf ~/router.tar.gz -C /opt
ls /opt/router
```

### Langkah 2: Kenali nama interface

Colok satu per satu, lalu lihat interface baru yang muncul:

```bash
ip -br link            # sebelum mencolok apa pun
# colok MiFi E5577 via USB  -> ip -br link  -> catat yang baru (enx...)
# colok USB-to-LAN adapter -> ip -br link  -> catat yang baru (enx...)
```

| Di router.conf | Perangkat | Bentuk nama |
| --- | --- | --- |
| `WAN1_IF` | Port LAN bawaan laptop (kabel dari ONT) | `enp1s0`, `enp2s0`, atau mirip |
| `WAN2_IF` | MiFi E5577 via USB | `enx` + 12 karakter (dari MAC) |
| `LAN_IF` | USB-to-LAN adapter | `enx` + 12 karakter |
| `WIFI_IF` | WiFi card QCA9377 (untuk hotspot) | `wlp3s0` atau mirip |

MiFi yang dicolok USB akan memberi IP `192.168.8.x` ke laptop. Cek dengan `ip -br addr`.

### Langkah 3: Isi router.conf

```bash
sudo nano /opt/router/router.conf
```

Minimal ganti tiga nilai ini sesuai hasil Langkah 2: `WAN1_IF`, `WAN2_IF`, `LAN_IF`. Nilai lain bisa dibiarkan default:

- Jaringan rumah baru: `192.168.10.x`, server di `192.168.10.1` (`server.lan`)
- Failover: pindah ke MiFi setelah \~30 detik IndiHome putus, kembali setelah \~1 menit IndiHome normal
- `WAN1_ALLOW_TCP="22"`: SSH dari sisi ONT tetap terbuka selama masa pindahan
- Hotspot laptop: mati (`HOTSPOT_ENABLE="no"`)

### Langkah 4: Jalankan apply.sh

Lakukan **langsung di depan laptop** (keyboard + layar), jangan lewat SSH, karena koneksi jaringan server akan berpindah dari WiFi ke kabel.

1. Colok kabel dari port LAN ONT ke port LAN laptop.
2. Colok MiFi dan USB-to-LAN adapter.
3. Jalankan:

```bash
cd /opt/router
sudo ./apply.sh
```

apply.sh mengecek semua kebutuhan dulu, lalu membuat config di `generated/`, memasang symlink, membuat profil NetworkManager `router-*`, dan menyalakan service. Di akhir, `status.sh` otomatis tampil. Yang diharapkan: IndiHome `OK`, MiFi `OK`, dan semua service `active` (kecuali `router-hotspot`).

Setelah koneksi kabel jalan, matikan WiFi server yang dulu tersambung ke ONT, supaya server tidak punya jalur ketiga:

```bash
nmcli connection show            # cari nama profil WiFi ONT
sudo nmcli connection modify "<nama-wifi-ont>" connection.autoconnect no
sudo nmcli connection down "<nama-wifi-ont>"
```

## Langkah 5–6: Sambungkan AP dan tes failover

### Langkah 5: Sambungkan router bekas sebagai AP, lalu pindahkan perangkat

1. Reset router bekas, buka halaman adminnya, lalu ubah ke **mode Access Point**. Kalau tidak ada mode AP, cukup **matikan DHCP server**-nya.
2. Colok kabel dari USB-to-LAN adapter laptop ke **port LAN** router bekas (bukan port WAN/Internet).
3. Beri WiFi router bekas nama dan password baru.
4. Pindahkan perangkat rumah:
   - **MacBook**: pindahkan kabel dongle USB-C to LAN dari ONT ke port LAN router bekas.
   - **HP, TV, CCTV V380**: sambungkan ke WiFi router bekas.
5. **Matikan WiFi bawaan ONT** IndiHome (atau ganti nama dan jangan dipakai). Perangkat di WiFi ONT tidak lewat laptop, jadi tidak ikut failover.
6. Cek di MacBook: IP harus `192.168.10.x` dan gateway `192.168.10.1`.

```bash
# di MacBook
ipconfig getifaddr en7     # nama interface dongle bisa beda: cek di System Settings > Network
ping -c 3 server.lan

# di server: perangkat yang sudah dapat IP
sudo /opt/router/status.sh
```

Setelah semua pindah, kosongkan `WAN1_ALLOW_TCP=""` di router.conf lalu `sudo ./apply.sh`, supaya server tidak bisa diakses dari sisi ONT lagi.

Perangkat yang perlu IP tetap (misalnya CCTV untuk NVR) bisa ditambahkan di `STATIC_LEASES` di router.conf, dengan MAC-nya dilihat dari `status.sh`.

### Langkah 6: Tes failover

Buka dua terminal di server:

```bash
# terminal 1: pantau log
journalctl -u router-failover -f

# terminal 2: pantau jalur
watch -n 2 "ip -4 route show default"
```

1. **Cabut kabel dari ONT** (atau matikan ONT). Dalam \~30 detik log menulis `IndiHome PUTUS -> pindah ke MiFi`, dan muncul route `metric 50` lewat MiFi.
2. Dari MacBook, buka situs apa saja. Internet harus tetap jalan, lewat MiFi.
3. Cek juga dari server: `curl -s ifconfig.me`. IP publiknya sekarang milik operator MiFi.
4. **Colok lagi kabel ONT.** Sekitar 1 menit kemudian, log menulis `IndiHome NORMAL lagi`, dan route `metric 50` hilang.

Cabut kabel menguji kasus "link mati". Kasus yang lebih sering terjadi di IndiHome adalah ONT menyala tapi internet mati (lampu LOS merah). Kasus ini juga tertangani, karena failover.sh mengecek dengan ping ke internet, bukan hanya status kabel.

## Opsional: Hotspot dari WiFi laptop

Hotspot laptop hanya bisa di 2.4 GHz, karena WiFi card QCA9377 mengunci 5 GHz (`country 99`, `PASSIVE-SCAN`). Kecepatan realistisnya 20–50 Mbps, cukup untuk HP atau CCTV di dekat laptop. Hotspot ini satu jaringan dengan router bekas (`192.168.10.x`) dan ikut failover.

1. Pastikan server sudah memakai kabel ke ONT (Langkah 4). Begitu hotspot aktif, WiFi laptop tidak bisa lagi dipakai untuk konek ke WiFi lain.
2. Pilih channel yang sepi: `nmcli dev wifi list`, lalu pilih 1, 6, atau 11.
3. Edit router.conf:

```bash
HOTSPOT_ENABLE="yes"
WIFI_IF="wlp3s0"            # sesuai hasil ip -br link
HOTSPOT_SSID="Rumah-Server"
HOTSPOT_PASS="password-kuat-minimal-8"
HOTSPOT_CHANNEL="6"
```

4. Terapkan dan cek:

```bash
sudo ./apply.sh
systemctl status router-hotspot
journalctl -u router-hotspot -f     # muncul "AP-ENABLED" kalau berhasil
```

Kalau hotspot sering putus (driver ath10k kadang kurang stabil di mode AP), kembalikan ke `HOTSPOT_ENABLE="no"`, jalankan `sudo ./apply.sh`, dan pakai router bekas saja.

## Perawatan sehari-hari & troubleshooting

Semua perubahan polanya sama: edit, lalu `sudo ./apply.sh`.

| Mau apa | Perintah / file |
| --- | --- |
| Lihat kondisi router | `sudo /opt/router/status.sh` |
| Ubah pengaturan | `sudo nano /opt/router/router.conf` lalu `sudo ./apply.sh` |
| Lihat riwayat failover | `cat /opt/router/logs/failover.log` |
| Pantau failover langsung | `journalctl -u router-failover -f` |
| Tambah nama lokal / blokir domain | `custom/dnsmasq-extra.conf` |
| Tambah aturan firewall | `custom/nftables-extra.nft` |
| Restart satu bagian | `sudo systemctl restart router-dnsmasq` (atau `router-failover`, `router-firewall`) |
| Lepas semua pengaturan router | `sudo ./uninstall.sh` (folder tetap ada) |
| Backup config | `sudo tar czf router-backup.tar.gz -C /opt router/router.conf router/custom` |

### Troubleshooting

| Gejala | Penyebab umum | Solusi |
| --- | --- | --- |
| Perangkat rumah tidak dapat IP | `router-dnsmasq` mati, atau kabel ke port WAN router bekas | `systemctl status router-dnsmasq`; pindah kabel ke port LAN, matikan DHCP router bekas |
| Dapat IP tapi tidak bisa internet | UFW atau Docker memblokir forwarding | Docker sudah ditangani `firewall.sh`. Untuk UFW: `sudo ufw disable`, atau ubah `DEFAULT_FORWARD_POLICY="ACCEPT"` di `/etc/default/ufw` lalu `sudo ufw reload` |
| Internet hilang setelah `apt upgrade` atau restart Docker | Aturan Docker tersusun ulang | `sudo systemctl restart router-firewall` |
| MiFi tidak muncul sebagai `enx...` | Kabel USB hanya untuk charge, atau MiFi belum masuk mode jaringan | Coba kabel data lain, cek `lsusb` dan `dmesg \| tail` |
| Failover tidak pindah | `WAN2_IF` salah, atau kuota/sinyal MiFi habis | `sudo ./status.sh`, cek baris "Tes internet per jalur" |
| SSH dari MacBook terkunci | Masih konek dari sisi ONT dan `WAN1_ALLOW_TCP` kosong | SSH dari jaringan baru (`ssh sultan@server.lan`), atau isi lagi `WAN1_ALLOW_TCP="22"` |
| Aturan firewall hilang setelah install paket `nftables` | Service bawaan `nftables` menjalankan `flush ruleset` | Jangan aktifkan service itu: `sudo systemctl disable --now nftables`, lalu `sudo systemctl restart router-firewall` |
| Ingin kembali ke kondisi awal | — | `sudo ./uninstall.sh`, colok kabel MacBook lagi ke ONT, nyalakan lagi WiFi ONT |

Saat failover ke MiFi, IP publik berubah. Aplikasi yang login ke situs luar (misalnya automation-subsiditepat) bisa diminta login ulang, dan Cloudflare Tunnel akan reconnect sendiri dalam beberapa detik.

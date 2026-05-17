# pi-wireguard-bootstrap

Turn a freshly-flashed Raspberry Pi into a WireGuard VPN server in one go.
Designed to be idempotent — clone, configure, run, done. Re-runs are safe.

Tested on:
- Raspberry Pi Zero W (ARMv6) running Raspberry Pi OS Lite (Trixie, 32-bit)
- Raspberry Pi 4 / 5 (ARMv8)

Uses [PiVPN](https://www.pivpn.io/) under the hood.

---

## Prerequisites

1. **Flash Raspberry Pi OS Lite** onto the SD card using Raspberry Pi Imager.
   Use the "advanced options" (gear icon) to pre-configure:
   - Hostname (e.g. `pivpn`)
   - Username + password
   - WiFi SSID + password
   - SSH enabled, with your public key
2. **Boot the Pi** and confirm you can SSH in over the LAN.
3. **A public IPv4** at home — not CGNAT. Check with:
   ```bash
   ssh pi@<pi-ip> 'curl -s ifconfig.me'
   ```
   If it starts with `100.64.x`–`100.127.x`, you're on CGNAT and port forwarding
   won't work. Call your ISP for a public IP, or use Tailscale instead.

---

## Usage

### 1. Clone the repo onto the Pi

```bash
ssh pi@<pi-ip>
git clone https://github.com/<you>/pi-wireguard-bootstrap.git
cd pi-wireguard-bootstrap
```

### 2. Configure

```bash
cp .env.example .env
nano .env
```

Edit values for your network — see comments in `.env.example`.

### 3. Run the steps in order

```bash
./01-update.sh        # apt update + full-upgrade (slow on Pi Zero)
./02-static-ip.sh     # sets static IP; REBOOTS at the end
# SSH back in at the new static IP, cd back into the repo
./03-pivpn-install.sh # unattended PiVPN install with WireGuard
./04-add-client.sh phone   # creates first client, prints QR code
```

Each script is idempotent — safe to re-run if something goes wrong partway.

---

## What you have to do on your router (not automated)

1. **Port forward**: `UDP <WG_PORT>` (default `51820`) → `<STATIC_IP>` (default `192.168.2.5`)
2. **DHCP**: ensure the static IP you picked is **outside** the router's DHCP pool,
   OR reserve it for the Pi's MAC. Otherwise DHCP could hand the same IP to
   another device.

Get the Pi's WiFi MAC:
```bash
ip link show wlan0 | awk '/ether/ {print $2}'
```

---

## Adding more clients later

```bash
./04-add-client.sh laptop
./04-add-client.sh ipad
pivpn list                  # see all clients
pivpn remove laptop         # revoke
```

---

## If your public IP changes

Residential IPs sometimes change. To re-point existing clients, either:
- Edit `pivpnHOST` in `/etc/pivpn/wireguard/setupVars.conf`, regenerate
  client `.conf` files with `pivpn -bk` and `pivpn add`, or
- Use a DDNS provider (DuckDNS, No-IP) and put the hostname in `PUBLIC_ENDPOINT`
  instead of a raw IP. See `lib/duckdns-setup.sh` (TODO).

---

## Uninstall

```bash
pivpn -u
```

That removes WireGuard, PiVPN scripts, and all client configs.

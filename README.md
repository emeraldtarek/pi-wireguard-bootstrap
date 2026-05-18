# pi-wireguard-bootstrap

Set up your own WireGuard VPN with **a Raspberry Pi at home as the exit gateway** and
**a cheap VPS as the public-facing hub**. Designed to work even when your home ISP
uses CGNAT (Carrier-Grade NAT), which makes traditional "port-forward at home" setups
impossible.

Tested on:
- Raspberry Pi Zero W (ARMv6) / Pi 4 / Pi 5 running Raspberry Pi OS Lite (Bookworm or Trixie)
- Any cheap Linux VPS (Ubuntu 22.04+, Debian 12+) — DigitalOcean, Hetzner, Vultr, Oracle Free, etc.

## What you get

```
Phone / Laptop (anywhere) ──UDP──> VPS (public IP) ──UDP──> Pi at home
                                                                │
                                                                ▼ MASQUERADE
                                                         Home internet
                                                       (exits with home IP)
```

- **VPS is the meeting point.** Both phone and Pi dial outbound to it; nothing
  needs to be reachable at home from the public internet. This bypasses CGNAT.
- **Phone traffic exits via your home IP.** Useful for geo-locked services that
  whitelist your home address, or to look like you're at home when you're not.
- **Home IP can change freely.** The Pi just re-dials the VPS from its new IP.
- **Works from countries with VPN restrictions** — the
  hub uses a non-default UDP port. If DPI gets aggressive one day, you can wrap
  WireGuard in `wstunnel`/`udp2raw`/`v2ray` (not automated here yet).

## Prerequisites

1. **A small VPS** with a public IPv4 (~$4–6/mo plans work fine). Anywhere outside
   the country you'll be travelling to. Europe is a good default.
2. **A Raspberry Pi at home** flashed with Raspberry Pi OS Lite (latest). Use
   Raspberry Pi Imager's "advanced options" to pre-set hostname, user/password,
   WiFi, and SSH public key.
3. **SSH access** to both, by key.
4. **CGNAT is fine.** Public IPv4 at home is fine. This works either way.

## Repo layout

```
.
├── README.md            ← you are here
├── .env.example         ← copy to .env on the Pi, edit values
├── lib/common.sh
├── vps/                 ← run these ONCE on the VPS
│   ├── 01-install.sh    ← installs WG, generates keys, writes hub config, prints Pi creds
│   ├── 02-harden.sh     ← key-only SSH, sudo passwords, ufw — run after 01
│   ├── wg-add           ← add a client (phone, laptop, ...) — generates QR + config
│   ├── wg-rm            ← revoke a client
│   ├── wg-list          ← list clients with handshake / transfer stats
│   └── wg-show          ← re-print an existing client's config + QR code
├── pi/                  ← run these on the Pi
│   ├── 01-update.sh     ← apt update + full-upgrade (slow on Pi Zero)
│   ├── 02-static-ip.sh  ← static LAN IP via nmcli, reboots
│   └── 03-pi-as-exit.sh ← installs WG, writes client config with NAT, starts the tunnel
└── legacy-pivpn/        ← OLD: classic PiVPN install (only works if you DON'T have CGNAT)
    ├── 03-pivpn-install.sh
    └── 04-add-client.sh
```

## End-to-end setup

### 1. On the VPS — set up the hub

```bash
ssh root@vps
git clone https://github.com/<you>/pi-wireguard-bootstrap.git
cd pi-wireguard-bootstrap/vps
sudo ./01-install.sh
```

At the end it prints a block of 5 values (VPS IP, port, pubkey, Pi private key, Pi VPN IP).
**Copy these — you'll paste them into the Pi's `.env`.**

Then harden the host (key-only SSH, no NOPASSWD sudo, ufw):

```bash
sudo ./02-harden.sh
```

Make sure your SSH public key is in `/root/.ssh/authorized_keys` BEFORE running
this — afterwards, password SSH is disabled.

### 2. On the Pi — apt update, static IP, become exit gateway

```bash
ssh pi@<pi-ip>
git clone https://github.com/<you>/pi-wireguard-bootstrap.git
cd pi-wireguard-bootstrap
cp .env.example .env
nano .env                      # paste the 5 VPS-side values + edit LAN settings
./pi/01-update.sh              # slow on Pi Zero W (~10–20 min)
./pi/02-static-ip.sh           # reboots; reconnect at the new static IP
cd pi-wireguard-bootstrap
./pi/03-pi-as-exit.sh
```

When `pi/03` finishes, the Pi pings the VPS over the tunnel to confirm.

### 3. Back on the VPS — add devices

```bash
sudo wg-add phone        # generates keys, allocates next free 10.10.0.x IP, prints QR + config
sudo wg-add laptop
sudo wg-add ipad
```

- **Mobile:** scan the QR code from the terminal output with the WireGuard app.
- **Desktop:** copy `/etc/wireguard/<name>.conf` from the VPS, import into the WireGuard app.

### 4. Manage clients

```bash
sudo wg-list             # show all clients, handshake age, bytes transferred
sudo wg-show phone       # re-print an existing client's config + QR (e.g. to re-add the device)
sudo wg-rm laptop        # revoke a device (immediate; removes peer from live WG)
```

## Troubleshooting

- **Pi can't reach the VPS**: check VPS firewall (`sudo ufw status` / `sudo iptables -L INPUT`)
  and confirm UDP `WG_PORT` (default `41194`) is open inbound.
- **Phone shows VPN ON but no internet**: most often the Pi tunnel is down. Check `ssh pi
  sudo wg show` — look for a recent handshake with the VPS. PersistentKeepalive=25 should
  keep it alive; if not, the Pi may have lost WiFi.
- **Phone exits with VPS's IP instead of home IP** (or no internet at all): VPS policy
  routing isn't sending forwarded client traffic to the Pi. Check `ssh vps "sudo ip rule"`
  — there should be a `from all iif wg0 lookup 100` line. That rule is installed by
  `01-install.sh` via the `[Interface]` `PostUp` and applies to every client automatically.
  If missing, restart `wg-quick@wg0`.
- **Slow throughput**: Pi Zero W maxes out around 20–40 Mbps due to ARMv6 + WiFi. Use a
  Pi 4 / 5 with ethernet if you need more.

## When to use `legacy-pivpn/` instead

If your home ISP gives you a **real public IPv4** (no CGNAT) and you don't want to pay
for a VPS, the original PiVPN flow is simpler:

1. Run `pi/01-update.sh` and `pi/02-static-ip.sh` as above.
2. Run `legacy-pivpn/03-pivpn-install.sh`.
3. Port-forward UDP `WG_PORT` on your router to the Pi.
4. Run `legacy-pivpn/04-add-client.sh phone`.

To check whether you're on CGNAT, look at your router's WAN IP page:
- IPv4 starting with `100.64.x.x` – `100.127.x.x` → CGNAT
- IPv4 starting with `10.x.x.x`, `172.16-31.x.x`, `192.168.x.x` → CGNAT (or double-NAT)
- Public-looking IPv4 (e.g., `50.x.x.x`, `99.x.x.x`) → probably fine, but verify by
  testing port forwarding from an external network. **Some ISPs (e.g., Virgin Plus
  Canada, post-2025) assign a private WAN IP even though `ifconfig.me` returns a
  public-looking IP. Check the modem's WAN page, not just `ifconfig.me`.**

## Security notes

- The `.env` file contains the Pi's WireGuard private key. Keep it readable only by
  the user who runs the scripts. `.gitignore` is set to never commit it.
- `wg-add` writes client configs to `/etc/wireguard/<name>.conf` on the VPS. These
  contain client private keys. Anyone with root on the VPS sees them — which is
  acceptable since they already control the WG hub.
- Use SSH key auth, disable password SSH on both VPS and Pi.
- Updates: the VPS install enables `unattended-upgrades` is NOT done by these
  scripts. If you want it: `sudo apt install unattended-upgrades; sudo dpkg-reconfigure -plow unattended-upgrades`.

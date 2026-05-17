# legacy-pivpn

Original PiVPN install flow. **Only works if your home ISP gives you a real public IPv4**
(no CGNAT, no double-NAT). Most Canadian residential ISPs as of 2026 are on CGNAT now,
in which case this flow is dead — see the parent README for the VPS-relay setup.

## Quick check before you waste an hour

```bash
# On any device on your home LAN:
curl ifconfig.me
```

That gives an IP. Now log into your router admin UI and find the "WAN IP" or "Modem WAN"
page. Compare:

- **Same IP** → you have a real public IPv4. This flow will work for you.
- **Router WAN starts with `10.x.x.x`, `100.64.x.x`–`100.127.x.x`** → CGNAT. This flow
  **will not work** no matter what port-forward you add. Use the VPS-relay setup.

## How to use

```bash
ssh pi@<pi-ip>
git clone https://github.com/<you>/pi-wireguard-bootstrap.git
cd pi-wireguard-bootstrap
cp .env.example .env
nano .env                         # set STATIC_IP, LAN_GATEWAY, NET_IFACE, etc.

./pi/01-update.sh                  # apt update + upgrade (slow on Pi Zero W)
./pi/02-static-ip.sh               # nmcli static IP, reboots — reconnect after
./legacy-pivpn/03-pivpn-install.sh # unattended PiVPN install with WireGuard
./legacy-pivpn/04-add-client.sh phone   # creates first client, prints QR
```

**Router-side step:** Port-forward `UDP <WG_PORT>` (default `51820`) to the Pi's
`STATIC_IP`. Most routers have a Port Forwarding section in their admin UI. Make sure
the rule uses the **manual IP entry**, not the device-name dropdown — the dropdown can
bind to a stale DHCP-assigned IP and silently break.

## Why "legacy"

PiVPN itself was sunset as an actively-maintained project in April 2024
([announcement](https://dietpi.com/forum/t/pivpn-release-v4-6-0-the-end/19828)).
The installer still works on current Raspberry Pi OS, but the project is in
maintenance-only mode. More importantly, the home-server architecture it assumes is
broken on most residential broadband in 2026 due to CGNAT rollout.

For new setups, the VPS-relay flow in the parent directory is strongly recommended.

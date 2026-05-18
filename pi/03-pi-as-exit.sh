#!/usr/bin/env bash
# 03-pi-as-exit.sh — make this Pi the exit gateway for the VPN.
#
# After this runs, the Pi maintains an outbound WireGuard tunnel to the VPS.
# Phone/laptop clients connect to the VPS, which routes their traffic through
# this tunnel and out the Pi's wlan0 (or eth0) — so client traffic exits with
# the home network's public IP.
#
# Required .env vars:
#   VPS_PUBLIC_IP, WG_PORT, VPS_PUB_KEY, PI_PRIV_KEY, PI_PSK, PI_VPN_IP, NET_IFACE
#
# All but NET_IFACE are printed by the VPS-side 01-install.sh.

. "$(dirname "$0")/../lib/common.sh"
require_not_root
load_env

for v in VPS_PUBLIC_IP WG_PORT VPS_PUB_KEY PI_PRIV_KEY PI_PSK PI_VPN_IP NET_IFACE; do
  [ -n "${!v:-}" ] || fail "Missing required .env variable: $v"
done

info "Installing wireguard-tools + qrencode..."
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq wireguard wireguard-tools qrencode

CONF=/etc/wireguard/wg0.conf

if [ -f "$CONF" ]; then
  warn "$CONF already exists. Backing up to $CONF.bak and rewriting."
  sudo cp "$CONF" "$CONF.bak"
fi

info "Writing $CONF (PostUp/Down do NAT on $NET_IFACE)..."
sudo tee "$CONF" > /dev/null <<EOF
[Interface]
PrivateKey = ${PI_PRIV_KEY}
Address = ${PI_VPN_IP}/24

# Enable forwarding + NAT outbound on $NET_IFACE so client traffic exits with home IP.
PostUp = sysctl -w net.ipv4.ip_forward=1
# Block VPN clients from reaching anything on RFC1918 home/LAN ranges through
# the Pi. Order matters: REJECTs must come before the wg0 -> $NET_IFACE ACCEPT.
PostUp = iptables -A FORWARD -i wg0 -d 192.168.0.0/16 -j REJECT
PostUp = iptables -A FORWARD -i wg0 -d 172.16.0.0/12 -j REJECT
PostUp = iptables -A FORWARD -i wg0 -d 10.0.0.0/8 -j REJECT
PostUp = iptables -A FORWARD -i wg0 -o ${NET_IFACE} -j ACCEPT
PostUp = iptables -A FORWARD -i ${NET_IFACE} -o wg0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
PostUp = iptables -t nat -A POSTROUTING -o ${NET_IFACE} -j MASQUERADE

PostDown = iptables -t nat -D POSTROUTING -o ${NET_IFACE} -j MASQUERADE
PostDown = iptables -D FORWARD -i ${NET_IFACE} -o wg0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
PostDown = iptables -D FORWARD -i wg0 -o ${NET_IFACE} -j ACCEPT
PostDown = iptables -D FORWARD -i wg0 -d 10.0.0.0/8 -j REJECT
PostDown = iptables -D FORWARD -i wg0 -d 172.16.0.0/12 -j REJECT
PostDown = iptables -D FORWARD -i wg0 -d 192.168.0.0/16 -j REJECT

[Peer]
PublicKey = ${VPS_PUB_KEY}
PresharedKey = ${PI_PSK}
Endpoint = ${VPS_PUBLIC_IP}:${WG_PORT}
# Tunnel only carries 10.10.0.0/24 — the Pi's normal internet still uses $NET_IFACE.
AllowedIPs = 10.10.0.0/24
# Required because Pi is behind CGNAT/NAT — keeps the outbound pinhole open.
PersistentKeepalive = 25
EOF
sudo chmod 600 "$CONF"

info "Enabling wg-quick@wg0..."
sudo systemctl enable --now wg-quick@wg0
sleep 3

echo
info "Verifying handshake with VPS..."
sudo wg show
echo
if ping -c 2 -W 3 10.10.0.1 >/dev/null 2>&1; then
  ok "Pi can ping VPS over the tunnel. Setup is working."
else
  warn "Could not ping VPS over tunnel. Check VPS-side firewall and ${WG_PORT}/UDP reachability."
fi

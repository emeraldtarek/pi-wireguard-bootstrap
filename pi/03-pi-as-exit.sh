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

info "Installing wireguard-tools + qrencode + dnsmasq..."
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq wireguard wireguard-tools qrencode dnsmasq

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
# Pin the tunnel MTU so the inner path is uniform end-to-end (client wg0 is also
# 1380). Keeps the advertised TCP MSS stable across the phone->VPS->Pi double hop
# instead of varying with whatever wg-quick auto-derives.
MTU = 1380

# Enable forwarding + NAT outbound on $NET_IFACE so client traffic exits with home IP.
PostUp = sysctl -w net.ipv4.ip_forward=1
# Clamp TCP MSS to the tunnel path MTU in both directions. Without this, a peer
# that advertises a full-size MSS (1460) can have its large segments black-holed
# across the double hop when ICMP "frag needed" is filtered — the connection
# stalls and retransmits. That broken-PMTU behavior is both a usability bug and a
# behavioral tell that anti-fraud systems can flag, so we normalize it here.
PostUp = iptables -t mangle -A FORWARD -i wg0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
PostUp = iptables -t mangle -A FORWARD -o wg0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
# Let VPN clients reach the Pi's own resolver (dnsmasq, listening on wg0) so DNS
# egresses the home network like any local device. INPUT, not FORWARD — the query
# terminates on the Pi, it is not routed to the LAN, so the RFC1918 REJECTs below
# don't apply to it.
PostUp = iptables -A INPUT -i wg0 -p udp --dport 53 -j ACCEPT
PostUp = iptables -A INPUT -i wg0 -p tcp --dport 53 -j ACCEPT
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
PostDown = iptables -D INPUT -i wg0 -p tcp --dport 53 -j ACCEPT
PostDown = iptables -D INPUT -i wg0 -p udp --dport 53 -j ACCEPT
PostDown = iptables -t mangle -D FORWARD -o wg0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
PostDown = iptables -t mangle -D FORWARD -i wg0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu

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

# --- DNS resolver for VPN clients ---------------------------------------------
# Clients point their DNS at the Pi's tunnel IP (set in vps/wg-add). dnsmasq
# answers only on wg0 and forwards upstream to the home router/ISP, so client
# lookups egress the home network exactly like any other device here — no
# public-resolver fingerprint, and CDNs geo-steer to the home location (which
# matches the exit IP). Override the upstream with CLIENT_DNS_UPSTREAM in .env;
# otherwise fall back to the home router (LAN_GATEWAY).
DNS_UPSTREAM="${CLIENT_DNS_UPSTREAM:-${LAN_GATEWAY:-}}"
info "Configuring dnsmasq for VPN clients (upstream: ${DNS_UPSTREAM:-system resolv.conf})..."
sudo tee /etc/dnsmasq.d/wg-clients.conf > /dev/null <<EOF
# Managed by pi/03-pi-as-exit.sh — serves DNS to WireGuard clients only.
# Listen solely on wg0; bind-dynamic tolerates wg0 appearing after dnsmasq
# starts (wg-quick brings the interface up later).
interface=wg0
bind-dynamic
no-dhcp-interface=wg0
# Don't read /etc/hosts entries for other interfaces into client answers.
no-hosts
EOF
if [ -n "$DNS_UPSTREAM" ]; then
  sudo tee -a /etc/dnsmasq.d/wg-clients.conf > /dev/null <<EOF
no-resolv
# Try the home upstream first (residential ISP resolver via the router); fall
# back to a public resolver only if it fails. strict-order keeps the router
# first so client DNS normally looks like a local device, not a public resolver.
strict-order
server=${DNS_UPSTREAM}
server=1.1.1.1
EOF
else
  warn "No CLIENT_DNS_UPSTREAM or LAN_GATEWAY set — dnsmasq will use the Pi's /etc/resolv.conf upstream."
fi

info "Enabling wg-quick@wg0..."
sudo systemctl enable --now wg-quick@wg0
sleep 3

# Restart dnsmasq now that wg0 exists so it binds the tunnel address.
info "Starting dnsmasq..."
sudo systemctl enable dnsmasq >/dev/null 2>&1 || true
sudo systemctl restart dnsmasq

echo
info "Verifying handshake with VPS..."
sudo wg show
echo
if ping -c 2 -W 3 10.10.0.1 >/dev/null 2>&1; then
  ok "Pi can ping VPS over the tunnel. Setup is working."
else
  warn "Could not ping VPS over tunnel. Check VPS-side firewall and ${WG_PORT}/UDP reachability."
fi

echo
if systemctl is-active --quiet dnsmasq && sudo ss -lunp 2>/dev/null | grep -q "${PI_VPN_IP}:53"; then
  ok "dnsmasq is serving DNS to clients on ${PI_VPN_IP}:53."
else
  warn "dnsmasq isn't listening on ${PI_VPN_IP}:53. Check 'systemctl status dnsmasq' and"
  warn "'journalctl -u dnsmasq' — clients set DNS=${PI_VPN_IP} will have no name resolution until it's up."
fi

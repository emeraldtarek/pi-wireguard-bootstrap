#!/usr/bin/env bash
# 01-install.sh (VPS side) — install WireGuard hub, generate keys, install wg-* helpers.
# Idempotent: safe to re-run; will not overwrite an existing wg0.conf.
#
# Run as root on the VPS.

set -euo pipefail

[ "$EUID" -eq 0 ] || { echo "Run with sudo." >&2; exit 1; }

# ----- config (override via environment) -----
WG_PORT="${WG_PORT:-41194}"           # UDP port for the hub. Non-default to dodge casual DPI.
WG_SUBNET="${WG_SUBNET:-10.10.0.0/24}"
VPS_VPN_IP="${VPS_VPN_IP:-10.10.0.1}"
PI_VPN_IP="${PI_VPN_IP:-10.10.0.2}"

WG_DIR=/etc/wireguard
CONF=$WG_DIR/wg0.conf

echo "==> Installing WireGuard + qrencode..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq wireguard wireguard-tools qrencode

mkdir -p "$WG_DIR/clients"
chmod 700 "$WG_DIR"

# Install the wg-* client helpers, the policy-route guard script, and its
# systemd unit. Idempotent and independent of hub generation, so it also runs
# on re-runs against an existing hub (below) to pick up new/updated tooling.
install_helpers_and_units() {
  local script_dir
  script_dir="$(cd "$(dirname "$0")" && pwd)"

  for tool in wg-add wg-rm wg-list wg-show; do
    if [ -f "$script_dir/$tool" ]; then
      install -m 755 "$script_dir/$tool" "/usr/local/bin/$tool"
      echo "==> Installed /usr/local/bin/$tool"
    fi
  done

  # Re-adds the `iif wg0 table 100` rule after any systemd-networkd restart
  # (which silently flushes it). Without this the tunnel keeps handshaking but
  # clients lose internet until the next reboot re-runs wg-quick's PostUp.
  if [ -f "$script_dir/wg-hub-policy-route" ]; then
    install -m 755 "$script_dir/wg-hub-policy-route" /usr/local/sbin/wg-hub-policy-route
    echo "==> Installed /usr/local/sbin/wg-hub-policy-route"
  fi
  if [ -f "$script_dir/wg-hub-policy-route.service" ]; then
    install -m 644 "$script_dir/wg-hub-policy-route.service" \
      /etc/systemd/system/wg-hub-policy-route.service
    systemctl daemon-reload
    systemctl enable --now wg-hub-policy-route.service
    echo "==> Enabled wg-hub-policy-route.service"
  fi
}

if [ -f "$CONF" ]; then
  echo "==> $CONF already exists — skipping hub generation. Re-run wg-add for new clients."
  install_helpers_and_units
  exit 0
fi

echo "==> Generating VPS + Pi keypairs + PSK..."
umask 077
wg genkey | tee "$WG_DIR/vps_priv.key" | wg pubkey > "$WG_DIR/vps_pub.key"
wg genkey | tee "$WG_DIR/clients/pi_priv.key" | wg pubkey > "$WG_DIR/clients/pi_pub.key"
wg genpsk > "$WG_DIR/clients/pi_psk.key"

VPS_PRIV=$(cat "$WG_DIR/vps_priv.key")
VPS_PUB=$(cat "$WG_DIR/vps_pub.key")
PI_PRIV=$(cat "$WG_DIR/clients/pi_priv.key")
PI_PUB=$(cat "$WG_DIR/clients/pi_pub.key")
PI_PSK=$(cat "$WG_DIR/clients/pi_psk.key")

echo "==> Writing $CONF..."
cat > "$CONF" <<EOF
[Interface]
PrivateKey = ${VPS_PRIV}
Address = ${VPS_VPN_IP}/24
ListenPort = ${WG_PORT}
# Match the client and Pi tunnel MTU (1380) so the inner path is uniform across
# the phone->VPS->Pi double hop and the MSS clamp below resolves to one value.
MTU = 1380

# We manage our own routes so VPS's own internet keeps working normally.
Table = off

PostUp = ip route add default dev %i table 100
# Send everything arriving on wg0 (decapsulated client traffic) to table 100,
# whose default route is wg0 — cryptokey-routes it to the pi peer (0.0.0.0/0).
# Without this, forwarded client packets fall through to the main table and
# leak out eth0 with their VPN source IP.
PostUp = ip rule add iif %i table 100
PostUp = sysctl -w net.ipv4.ip_forward=1
PostUp = iptables -A FORWARD -i %i -j ACCEPT
PostUp = iptables -A FORWARD -o %i -j ACCEPT
# Client and Pi peers both live on wg0, so the hairpinned TCP SYN/SYN-ACK
# egress %i in both directions — one clamp on the outbound side covers both.
# Keeps the negotiated MSS matched to the 1380 tunnel MTU instead of letting a
# 1460 advertisement black-hole large segments across the double hop.
PostUp = iptables -t mangle -A FORWARD -o %i -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu

PostDown = iptables -t mangle -D FORWARD -o %i -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu
PostDown = iptables -D FORWARD -o %i -j ACCEPT
PostDown = iptables -D FORWARD -i %i -j ACCEPT
PostDown = ip rule del iif %i table 100
PostDown = ip route del default dev %i table 100

# Pi-at-home (exit gateway). 0.0.0.0/0 in AllowedIPs makes Pi the
# cryptokey-route target for everything sent via wg0.
[Peer]
# name=pi
PublicKey = ${PI_PUB}
PresharedKey = ${PI_PSK}
AllowedIPs = ${PI_VPN_IP}/32, 0.0.0.0/0
EOF
chmod 600 "$CONF"

echo "==> Enabling and starting wg-quick@wg0..."
systemctl enable --now wg-quick@wg0

install_helpers_and_units

PUBLIC_IP=$(curl -4 -s ifconfig.me || echo "<find-me>")

cat <<EOF

==============================================================================
 VPS WireGuard hub is up.
==============================================================================
  Public endpoint : ${PUBLIC_IP}:${WG_PORT} (UDP)
  VPN subnet      : ${WG_SUBNET}
  VPS pubkey      : ${VPS_PUB}
  Pi pubkey       : ${PI_PUB}

  --- Paste these into your Pi's .env when running pi/03-pi-as-exit.sh ---
  VPS_PUBLIC_IP="${PUBLIC_IP}"
  WG_PORT="${WG_PORT}"
  VPS_PUB_KEY="${VPS_PUB}"
  PI_PRIV_KEY="${PI_PRIV}"
  PI_PSK="${PI_PSK}"
  PI_VPN_IP="${PI_VPN_IP}"

  Next steps:
    1. Copy those 6 lines to the Pi's .env.
    2. On the Pi: run pi/01-update.sh, pi/02-static-ip.sh, pi/03-pi-as-exit.sh.
    3. Back here, run: sudo wg-add <devicename>   (e.g. wg-add phone)
==============================================================================
EOF

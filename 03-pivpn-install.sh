#!/usr/bin/env bash
# 03-pivpn-install.sh — unattended install of PiVPN with WireGuard.
# Idempotent: skips install if pivpn is already present.
#
# Before running, you should have:
#   - run 01-update.sh
#   - run 02-static-ip.sh and reconnected on the new IP
#   - set up a UDP <WG_PORT> port forward on your router

. "$(dirname "$0")/lib/common.sh"
require_not_root
load_env

if command -v pivpn >/dev/null 2>&1; then
  ok "PiVPN already installed. Skipping install."
  pivpn version 2>/dev/null || true
  exit 0
fi

# PiVPN's unattended install reads from a "setupVars" file we provide.
# Reference: https://github.com/pivpn/pivpn/blob/master/auto_install/install.sh
SETUP_VARS=$(mktemp)
trap 'rm -f "$SETUP_VARS"' EXIT

# Parse DNS list into pivpnDNS1 / pivpnDNS2.
read -r DNS1 DNS2 _rest <<<"$VPN_DNS"

# Decide pivpnHOST type. PiVPN expects either an IPv4 or a DNS name.
if [[ "$PUBLIC_ENDPOINT" =~ ^[0-9.]+$ ]]; then
  HOST_TYPE_LINE="USE_PUBLIC_IP=1"
else
  HOST_TYPE_LINE="USE_PUBLIC_IP=0"
fi

cat >"$SETUP_VARS" <<EOF
PLAT=Raspbian
UNATTUPG=1
USING_UFW=0
IPv4dev=${NET_IFACE}
IPv4addr=${STATIC_IP}/${LAN_PREFIX}
IPv4gw=${LAN_GATEWAY}
install_user=${PI_USER}
install_home=/home/${PI_USER}
VPN=wireguard
pivpnPORT=${WG_PORT}
pivpnDNS1=${DNS1}
pivpnDNS2=${DNS2:-}
pivpnHOST=${PUBLIC_ENDPOINT}
${HOST_TYPE_LINE}
pivpnPERSISTENTKEEPALIVE=25
ALLOWED_IPS="${ALLOWED_IPS}"
INPUT_CHAIN_EDITED=0
FORWARD_CHAIN_EDITED=0
INPUT_CHAIN_EDITED_IPv6=0
FORWARD_CHAIN_EDITED_IPv6=0
pivpnenableipv6=0
pivpnNET=10.6.0.0
subnetClass=24
pivpnMTU=1420
pivpnDEV=wg0
pivpnSEARCHDOMAIN=
EOF

info "Installing PiVPN unattended with these settings:"
sed 's/^/    /' "$SETUP_VARS"

# Stage the file where PiVPN expects it.
sudo mkdir -p /etc/pivpn/wireguard
sudo cp "$SETUP_VARS" /etc/pivpn/wireguard/setupVars.conf
sudo chown root:root /etc/pivpn/wireguard/setupVars.conf
sudo chmod 644 /etc/pivpn/wireguard/setupVars.conf

info "Downloading and running the PiVPN installer..."
curl -sSL https://install.pivpn.io | sudo bash /dev/stdin --unattended /etc/pivpn/wireguard/setupVars.conf

ok "PiVPN installed."
warn "Reboot recommended before adding clients:  sudo reboot"

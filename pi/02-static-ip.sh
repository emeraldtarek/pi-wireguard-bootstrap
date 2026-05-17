#!/usr/bin/env bash
# 02-static-ip.sh — switch the Pi to a static LAN IP.
# Uses NetworkManager (default on Raspberry Pi OS Bookworm/Trixie).
# Safe to re-run: edits the existing active connection in place.
#
# WARNING: this changes the Pi's IP. After reboot, SSH using $STATIC_IP.

. "$(dirname "$0")/lib/common.sh"
require_not_root
load_env

# Sanity-check we're talking to the right network stack.
if ! command -v nmcli >/dev/null 2>&1; then
  fail "nmcli not found. This script assumes NetworkManager (Bookworm/Trixie). Adapt for your OS."
fi

# Find the active connection on the requested interface.
CONN_NAME="$(nmcli -t -f NAME,DEVICE con show --active | awk -F: -v dev="$NET_IFACE" '$2 == dev {print $1; exit}')"
[ -n "$CONN_NAME" ] || fail "No active NetworkManager connection on $NET_IFACE. Connect WiFi/ethernet first."

info "Active connection on $NET_IFACE: $CONN_NAME"
info "Will set: $STATIC_IP/$LAN_PREFIX  gw=$LAN_GATEWAY  dns='$DNS_SERVERS'"

# Show current state so the user can see what's changing.
echo
echo "--- BEFORE ---"
nmcli -t -f ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns con show "$CONN_NAME" || true
echo

confirm "Apply this change and REBOOT the Pi?"

info "Writing new IPv4 config to $CONN_NAME..."
sudo nmcli con mod "$CONN_NAME" \
  ipv4.method manual \
  ipv4.addresses "${STATIC_IP}/${LAN_PREFIX}" \
  ipv4.gateway "$LAN_GATEWAY" \
  ipv4.dns "$DNS_SERVERS" \
  ipv4.may-fail no

echo "--- AFTER ---"
sudo nmcli -t -f ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns con show "$CONN_NAME"
echo

# Safety net: schedule a fallback-to-DHCP at(1) job in case the new IP
# isn't reachable. User cancels it after confirming SSH works on the new IP.
if command -v at >/dev/null 2>&1; then
  info "Scheduling 10-minute fallback to DHCP (in case you can't reconnect)."
  ROLLBACK_CMD="nmcli con mod '$CONN_NAME' ipv4.method auto ipv4.addresses '' ipv4.gateway '' ipv4.dns '' && nmcli con up '$CONN_NAME'"
  echo "$ROLLBACK_CMD" | sudo at now + 10 minutes 2>/tmp/at.err || warn "Couldn't schedule fallback: $(cat /tmp/at.err)"
  warn "If SSH on $STATIC_IP works after reboot, cancel the rollback with:"
  warn "    sudo atq    # find the job ID"
  warn "    sudo atrm <id>"
else
  warn "'at' isn't installed; no automatic DHCP rollback. Install with: sudo apt install at"
fi

ok "Rebooting in 5 seconds..."
sleep 5
sudo reboot

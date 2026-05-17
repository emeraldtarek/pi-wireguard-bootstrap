#!/usr/bin/env bash
# 04-add-client.sh — create a WireGuard client and print its QR code.
# Usage:  ./04-add-client.sh <client-name>
# Example: ./04-add-client.sh phone

. "$(dirname "$0")/lib/common.sh"
require_not_root

CLIENT_NAME="${1:-}"
[ -n "$CLIENT_NAME" ] || fail "Usage: $0 <client-name>"

command -v pivpn >/dev/null 2>&1 || fail "pivpn not installed. Run 03-pivpn-install.sh first."

# pivpn add prompts for the name interactively; pipe it in to avoid that.
echo "$CLIENT_NAME" | pivpn add

info "Client config saved to ~/configs/${CLIENT_NAME}.conf"
echo
info "QR code (scan with WireGuard mobile app):"
pivpn -qr "$CLIENT_NAME"
echo
ok "Done. To remove this client later:  pivpn remove $CLIENT_NAME"

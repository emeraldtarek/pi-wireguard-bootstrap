#!/usr/bin/env bash
# 01-update.sh — bring the Pi fully up to date.
# Idempotent. Slow on Pi Zero W (~10–20 min).

. "$(dirname "$0")/lib/common.sh"
require_not_root

info "Updating apt indexes..."
sudo apt-get update

info "Running full-upgrade (this can take a while on a Pi Zero W)..."
sudo DEBIAN_FRONTEND=noninteractive apt-get full-upgrade -y

info "Removing obsolete packages..."
sudo apt-get autoremove -y --purge

ok "System is up to date."

# Reboot needed if kernel/firmware were updated.
if [ -f /var/run/reboot-required ]; then
  warn "A reboot is required to finish applying updates."
  warn "Either reboot now, or let 02-static-ip.sh reboot for you."
fi

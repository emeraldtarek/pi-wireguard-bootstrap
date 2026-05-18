#!/usr/bin/env bash
# 02-harden.sh (VPS side) — minimal host hardening for the WireGuard hub.
#
# Idempotent. Safe to re-run. Run as root.
#
# What it does:
#   1. Drops a sshd_config.d snippet that forces key-only SSH and disables
#      password auth. Named 00- so it wins sshd's first-match-wins ordering
#      over distro defaults like 50-cloud-init.conf.
#   2. Requires a password for any sudo entry that was set to NOPASSWD by
#      cloud-init (the default ubuntu user). Set a password on that account
#      first with `passwd ubuntu` or you'll lock yourself out of sudo.
#   3. Enables ufw with: SSH, WG_PORT/udp, 80/tcp, 443/tcp inbound; everything
#      else denied. Existing connections survive `ufw enable`.
#   4. Installs fail2ban with an sshd jail (5 fails / 10 min -> 1 h ban) so
#      brute-force probes auto-ban themselves.

set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Run with sudo." >&2; exit 1; }

WG_PORT="${WG_PORT:-41194}"

echo "==> 1/4  Installing SSH hardening snippet..."
cat > /etc/ssh/sshd_config.d/00-harden.conf <<'EOF'
# Installed by 02-harden.sh — overrides cloud-init defaults that would
# otherwise re-enable password auth. Filename starts with 00- so sshd's
# first-match-wins picks these values before any 50-cloud-init.conf entry.
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
chmod 644 /etc/ssh/sshd_config.d/00-harden.conf
sshd -t
systemctl reload ssh
echo "    sshd reloaded. Effective values:"
sshd -T | grep -iE '^(permitrootlogin|passwordauth|kbdinteractive)' | sed 's/^/      /'

echo "==> 2/4  Tightening cloud-init NOPASSWD sudo (if present)..."
CI_SUDO=/etc/sudoers.d/90-cloud-init-users
if [ -f "$CI_SUDO" ] && grep -q 'NOPASSWD' "$CI_SUDO"; then
  TMP=$(mktemp)
  sed 's| NOPASSWD:| |g' "$CI_SUDO" > "$TMP"
  visudo -cf "$TMP" >/dev/null
  install -m 440 -o root -g root "$TMP" "$CI_SUDO"
  rm "$TMP"
  echo "    Stripped NOPASSWD from $CI_SUDO."
else
  echo "    Nothing to do."
fi

echo "==> 3/4  Enabling ufw..."
DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y -qq ufw >/dev/null
ufw allow 22/tcp        comment "ssh"        >/dev/null
ufw allow "$WG_PORT"/udp comment "wireguard" >/dev/null
ufw allow 80/tcp        comment "http"       >/dev/null
ufw allow 443/tcp       comment "https"      >/dev/null
ufw default deny incoming  >/dev/null
ufw default allow outgoing >/dev/null
ufw --force enable >/dev/null
ufw status verbose | sed 's/^/    /'

echo "==> 4/4  Installing fail2ban with sshd jail..."
DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y -qq fail2ban >/dev/null
cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[sshd]
enabled = true
backend = systemd
maxretry = 5
findtime = 10m
bantime = 1h
EOF
systemctl enable --now fail2ban >/dev/null
sleep 2
fail2ban-client status sshd 2>/dev/null | sed 's/^/    /'

cat <<EOF

==============================================================================
 Hardening applied.
==============================================================================
 Next steps:
   - If the cloud-init "ubuntu" user is meant to be reachable, set its password
     now:  sudo passwd ubuntu
     (Without one, "sudo" from that account will fail since NOPASSWD is gone.)
   - If you don't use the ubuntu account at all, delete it:  sudo userdel -r ubuntu
==============================================================================
EOF

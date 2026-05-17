# Shared helpers. Source this from each step script.
# shellcheck disable=SC2034

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

info()  { echo -e "${BLUE}==>${NC} $*"; }
ok()    { echo -e "${GREEN}✓${NC} $*"; }
warn()  { echo -e "${YELLOW}!${NC} $*"; }
fail()  { echo -e "${RED}✗${NC} $*" >&2; exit 1; }

require_root() {
  if [ "$EUID" -ne 0 ]; then
    fail "This script needs root. Run with: sudo $0"
  fi
}

require_not_root() {
  if [ "$EUID" -eq 0 ]; then
    fail "Don't run this as root — run as the regular user. It will sudo when needed."
  fi
}

load_env() {
  if [ ! -f "${SCRIPT_DIR}/.env" ]; then
    fail "Missing ${SCRIPT_DIR}/.env — copy .env.example to .env and edit it."
  fi
  # shellcheck disable=SC1091
  set -a; . "${SCRIPT_DIR}/.env"; set +a
}

confirm() {
  local prompt="${1:-Continue?} [y/N] "
  read -r -p "$prompt" reply
  [[ "$reply" =~ ^[Yy]$ ]] || fail "Aborted."
}

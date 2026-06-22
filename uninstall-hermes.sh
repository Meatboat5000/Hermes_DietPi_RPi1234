#!/usr/bin/env bash
# ===========================================================================
# uninstall-hermes.sh — remove Hermes Agent installed by install-hermes.sh
#   sudo ./uninstall-hermes.sh [--purge] [--user NAME] [--home DIR] [--yes]
#
#   --purge   also delete the service account's home (~/.hermes config, data).
# ===========================================================================
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

HERMES_USER="${HERMES_USER:-hermes}"
HERMES_HOME="${HERMES_HOME:-/home/hermes}"
PURGE=0; ASSUME_YES="${ASSUME_YES:-0}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --purge) PURGE=1 ;;
    --user)  HERMES_USER="$2"; shift ;;
    --home)  HERMES_HOME="$2"; shift ;;
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) echo "Usage: sudo $0 [--purge] [--user NAME] [--home DIR] [--yes]"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

require_root
log_step "Uninstalling Hermes Agent"

confirm "Stop and remove Hermes systemd services?" Y && {
  for svc in hermes-dashboard hermes-gateway; do
    if systemctl list-unit-files | grep -q "^${svc}.service"; then
      systemctl disable --now "${svc}.service" 2>/dev/null || true
      rm -f "/etc/systemd/system/${svc}.service"
      log_ok "Removed ${svc}.service"
    fi
  done
  systemctl daemon-reload
}

# Docker stack, if present.
if id "$HERMES_USER" >/dev/null 2>&1 && [[ -d "${HERMES_HOME}/hermes-agent" ]]; then
  if confirm "Tear down the docker compose stack in ${HERMES_HOME}/hermes-agent?" Y; then
    as_user "$HERMES_USER" "cd '${HERMES_HOME}/hermes-agent' && docker compose down 2>/dev/null || true"
    log_ok "Docker stack down"
  fi
fi

if [[ "$PURGE" == "1" ]]; then
  if confirm "PURGE: permanently delete user '${HERMES_USER}' and ${HERMES_HOME} (all config/data)?" N; then
    userdel -r "$HERMES_USER" 2>/dev/null || { userdel "$HERMES_USER" 2>/dev/null || true; rm -rf "$HERMES_HOME"; }
    log_ok "Removed user and home directory"
  fi
else
  log_info "Kept service account and ${HERMES_HOME}/.hermes (re-run with --purge to delete)."
fi

rm -f /var/log/hermes-install.log 2>/dev/null || true
log_step "Hermes Agent removed."
echo "Note: system packages (git, ffmpeg, ripgrep, python3, docker) were left installed."

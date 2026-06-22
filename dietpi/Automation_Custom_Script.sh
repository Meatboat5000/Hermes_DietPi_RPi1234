#!/bin/bash
# ===========================================================================
# DietPi first-boot automation for Hermes Agent
# ---------------------------------------------------------------------------
# DietPi runs this script automatically, as root, at the END of the first-boot
# install — AFTER networking, the global password, timezone, and any
# AUTO_SETUP_INSTALL_SOFTWARE_ID / AUTO_SETUP_APT_INSTALLS packages are in place.
#
# INSTALL:
#   1. Flash the DietPi image for Raspberry Pi 4 (64-bit recommended).
#   2. Copy this file to the FAT boot partition as:  /boot/Automation_Custom_Script.sh
#   3. Copy the matching  dietpi.txt  (and optionally dietpi-wifi.txt) too.
#   4. EDIT the values in the "USER SETTINGS" block below.
#   5. Boot the Pi. Everything installs unattended.
#
# Log: /var/tmp/dietpi/logs/dietpi-automation_custom_script.log
# Docs: https://dietpi.com/docs/usage/#how-to-do-an-automatic-base-installation-at-first-boot-dietpi-automation
# ===========================================================================
set -euo pipefail
exec > >(tee -a /var/log/hermes-firstboot.log) 2>&1
echo "[hermes-firstboot] $(date -u +%FT%TZ) starting"

# ============================ USER SETTINGS ================================ #
# Where to fetch the installer kit from (this repository).
HERMES_PI_REPO="https://github.com/Meatboat5000/Hermes_DietPi_RPi1234"
HERMES_PI_BRANCH="main"
HERMES_PI_SUBDIR=""        # files live at the repository root

# --- Unattended install answers (mirror of hermes.conf) --------------------
INSTALL_METHOD="native"                 # native | docker
HERMES_PROVIDER_KEY_NAME="OPENROUTER_API_KEY"
HERMES_PROVIDER_KEY_VALUE=""            # <-- paste your API key here
HERMES_MODEL=""                         # e.g. anthropic/claude-opus-4.6 (blank = default)

ENABLE_DASHBOARD="1"
DASHBOARD_HOST="0.0.0.0"                # 0.0.0.0 = reachable on your LAN (needs creds below)
DASHBOARD_PORT="9119"
DASHBOARD_USERNAME="admin"
DASHBOARD_PASSWORD=""                   # <-- REQUIRED when DASHBOARD_HOST=0.0.0.0

ENABLE_GATEWAY="0"                      # 1 to run the messaging gateway service
EXTRA_ENV=""                            # extra KEY=value lines for ~/.hermes/.env
SWAP_MIB="2048"
# ========================== END USER SETTINGS ============================== #

WORKDIR="/opt/hermes-pi-src"

# Make sure git/curl exist even if not requested via AUTO_SETUP_INSTALL_SOFTWARE_ID.
if ! command -v git >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends git curl ca-certificates
fi

# Fetch the installer kit (retry for first-boot network warm-up).
for attempt in 1 2 3 4 5; do
  rm -rf "$WORKDIR"
  if git clone --depth 1 --branch "$HERMES_PI_BRANCH" "$HERMES_PI_REPO" "$WORKDIR"; then
    break
  fi
  echo "[hermes-firstboot] clone attempt ${attempt} failed; sleeping $((attempt*5))s"
  sleep $((attempt * 5))
done
KIT="$WORKDIR${HERMES_PI_SUBDIR:+/$HERMES_PI_SUBDIR}"
[ -f "$KIT/install-hermes.sh" ] || { echo "[hermes-firstboot] ERROR: kit not found after clone"; exit 1; }

# Render an answer file from the settings above.
cat >"$KIT/hermes.conf" <<EOF
INSTALL_METHOD=${INSTALL_METHOD}
HERMES_PROVIDER_KEY_NAME=${HERMES_PROVIDER_KEY_NAME}
HERMES_PROVIDER_KEY_VALUE=${HERMES_PROVIDER_KEY_VALUE}
HERMES_MODEL=${HERMES_MODEL}
ENABLE_DASHBOARD=${ENABLE_DASHBOARD}
DASHBOARD_HOST=${DASHBOARD_HOST}
DASHBOARD_PORT=${DASHBOARD_PORT}
DASHBOARD_USERNAME=${DASHBOARD_USERNAME}
DASHBOARD_PASSWORD=${DASHBOARD_PASSWORD}
ENABLE_GATEWAY=${ENABLE_GATEWAY}
SWAP_MIB=${SWAP_MIB}
EXTRA_ENV="${EXTRA_ENV}"
EOF

chmod +x "$KIT/install-hermes.sh"
echo "[hermes-firstboot] launching install-hermes.sh --unattended"
bash "$KIT/install-hermes.sh" --unattended --config "$KIT/hermes.conf"

echo "[hermes-firstboot] $(date -u +%FT%TZ) finished"

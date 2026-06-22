#!/usr/bin/env bash
# ===========================================================================
# install-hermes.sh — Ultimate Hermes Agent installer for Raspberry Pi 4 / DietPi
# ---------------------------------------------------------------------------
#   Interactive : sudo ./install-hermes.sh
#   Unattended  : sudo ./install-hermes.sh --unattended [--config hermes.conf]
#
# Installs Hermes Agent (https://hermes-agent.nousresearch.com/docs/) as a
# dedicated service user with systemd-managed gateway + web dashboard.
# ===========================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

# --- Defaults (overridable by hermes.conf, env, or flags) -------------------
INSTALL_METHOD="${INSTALL_METHOD:-native}"
HERMES_USER="${HERMES_USER:-hermes}"
HERMES_HOME="${HERMES_HOME:-/home/hermes}"
HERMES_PROVIDER_KEY_NAME="${HERMES_PROVIDER_KEY_NAME:-OPENROUTER_API_KEY}"
HERMES_PROVIDER_KEY_VALUE="${HERMES_PROVIDER_KEY_VALUE:-}"
HERMES_MODEL="${HERMES_MODEL:-}"
ENABLE_DASHBOARD="${ENABLE_DASHBOARD:-1}"
DASHBOARD_HOST="${DASHBOARD_HOST:-127.0.0.1}"
DASHBOARD_PORT="${DASHBOARD_PORT:-9119}"
DASHBOARD_USERNAME="${DASHBOARD_USERNAME:-admin}"
DASHBOARD_PASSWORD="${DASHBOARD_PASSWORD:-}"
DASHBOARD_SECRET="${DASHBOARD_SECRET:-}"
ENABLE_GATEWAY="${ENABLE_GATEWAY:-0}"
EXTRA_ENV="${EXTRA_ENV:-}"
SWAP_MIB="${SWAP_MIB:-2048}"
ASSUME_YES="${ASSUME_YES:-0}"
CONFIG_FILE=""
HERMES_REPO="${HERMES_REPO:-https://github.com/NousResearch/hermes-agent}"
HERMES_INSTALL_URL="${HERMES_INSTALL_URL:-https://hermes-agent.nousresearch.com/install.sh}"

export HERMES_LOG="${HERMES_LOG:-/var/log/hermes-install.log}"

usage() {
  cat <<EOF
${C_BOLD}Hermes Agent installer for Raspberry Pi 4 / DietPi${C_RESET}

Usage: sudo $0 [options]

Modes:
  (default)              Interactive — prompts for the important choices.
  -u, --unattended       No prompts. Uses hermes.conf / env / flag values.

Options:
  -c, --config FILE      Answer file to source (default: ./hermes.conf if present).
  -m, --method native|docker   Install method (default: ${INSTALL_METHOD}).
      --user NAME        Service account (default: ${HERMES_USER}).
      --home DIR         Service account home (default: ${HERMES_HOME}).
      --model ID         Default model id (e.g. anthropic/claude-opus-4.6).
      --provider-key NAME=VALUE   Seed one provider key (e.g. OPENROUTER_API_KEY=sk-...).
      --dashboard 0|1    Install web dashboard service (default: ${ENABLE_DASHBOARD}).
      --dashboard-host H Bind address: 127.0.0.1 (local) or 0.0.0.0 (LAN).
      --dashboard-port P Port (default: ${DASHBOARD_PORT}).
      --dashboard-user U LAN auth username.
      --dashboard-pass P LAN auth password.
      --gateway 0|1      Install messaging gateway service (default: ${ENABLE_GATEWAY}).
      --swap MIB         Swap file size in MiB, 0 to skip (default: ${SWAP_MIB}).
  -y, --yes              Assume "yes" to confirmations (implied by --unattended).
  -h, --help             Show this help.

Docs: https://hermes-agent.nousresearch.com/docs/
EOF
}

# --- Argument parsing -------------------------------------------------------
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -u|--unattended) ASSUME_YES=1 ;;
      -y|--yes)        ASSUME_YES=1 ;;
      -c|--config)     CONFIG_FILE="$2"; shift ;;
      -m|--method)     INSTALL_METHOD="$2"; shift ;;
      --user)          HERMES_USER="$2"; shift ;;
      --home)          HERMES_HOME="$2"; shift ;;
      --model)         HERMES_MODEL="$2"; shift ;;
      --provider-key)  HERMES_PROVIDER_KEY_NAME="${2%%=*}"; HERMES_PROVIDER_KEY_VALUE="${2#*=}"; shift ;;
      --dashboard)     ENABLE_DASHBOARD="$2"; shift ;;
      --dashboard-host)DASHBOARD_HOST="$2"; shift ;;
      --dashboard-port)DASHBOARD_PORT="$2"; shift ;;
      --dashboard-user)DASHBOARD_USERNAME="$2"; shift ;;
      --dashboard-pass)DASHBOARD_PASSWORD="$2"; shift ;;
      --gateway)       ENABLE_GATEWAY="$2"; shift ;;
      --swap)          SWAP_MIB="$2"; shift ;;
      -h|--help)       usage; exit 0 ;;
      *) die "Unknown option: $1 (use --help)" ;;
    esac
    shift
  done
}

# Load answer file (explicit, or ./hermes.conf next to the script) BEFORE flags
# so that command-line flags win. We pre-scan argv only for --config/-c.
preload_config() {
  local i
  for ((i=1; i<=$#; i++)); do
    if [[ "${!i}" == "-c" || "${!i}" == "--config" ]]; then
      local j=$((i+1)); CONFIG_FILE="${!j:-}"
    fi
  done
  if [[ -z "$CONFIG_FILE" && -f "${SCRIPT_DIR}/hermes.conf" ]]; then
    CONFIG_FILE="${SCRIPT_DIR}/hermes.conf"
  fi
  if [[ -n "$CONFIG_FILE" ]]; then
    [[ -f "$CONFIG_FILE" ]] || die "Config file not found: $CONFIG_FILE"
    log_info "Loading answer file: $CONFIG_FILE"
    # shellcheck disable=SC1090
    set -a; source "$CONFIG_FILE"; set +a
  fi
}

# --- Pre-flight -------------------------------------------------------------
preflight() {
  require_root
  : >"$HERMES_LOG" 2>/dev/null || true

  log_step "Pre-flight checks"
  local arch; arch="$(detect_arch)"
  log_info "Architecture : $arch"
  log_info "Hostname     : $(hostname)"

  if is_raspberry_pi; then log_ok "Raspberry Pi detected"; else log_warn "Not a Raspberry Pi — continuing anyway"; fi
  if is_dietpi;       then log_ok "DietPi detected";       else log_warn "Not DietPi — generic Debian path will be used"; fi

  if [[ "$arch" == "armhf" ]]; then
    log_warn "32-bit OS detected. Hermes runs best on 64-bit (arm64). Consider the 64-bit DietPi image for the Pi 4."
  elif [[ "$arch" != "arm64" && "$arch" != "amd64" ]]; then
    log_warn "Unusual architecture '$arch'; the upstream installer may not provide prebuilt deps."
  fi

  if ! retry 4 bash -c 'curl -fsS --max-time 10 https://hermes-agent.nousresearch.com >/dev/null 2>&1 || ping -c1 -W3 1.1.1.1 >/dev/null 2>&1'; then
    die "No internet connectivity. The installer needs network access to fetch Hermes and its dependencies."
  fi
  log_ok "Network reachable"
}

# --- Interactive wizard (skipped when ASSUME_YES=1) -------------------------
wizard() {
  [[ "$ASSUME_YES" == "1" ]] && return 0

  log_step "Interactive setup"
  echo "Press Enter to accept the [default] shown for each question."
  echo

  prompt_default INSTALL_METHOD "Install method (native/docker)" "$INSTALL_METHOD"

  echo
  echo "${C_BOLD}Model provider${C_RESET} — Hermes auto-detects from the API key you give it."
  echo "Common keys: OPENROUTER_API_KEY (easiest), ANTHROPIC_API_KEY, OPENAI_API_KEY, GEMINI_API_KEY."
  prompt_default HERMES_PROVIDER_KEY_NAME "Provider key variable name" "$HERMES_PROVIDER_KEY_NAME"
  prompt_secret  HERMES_PROVIDER_KEY_VALUE "Paste the API key value (blank to set later)"
  prompt_default HERMES_MODEL "Default model id (blank = Hermes default)" "$HERMES_MODEL"

  echo
  if confirm "Install the web dashboard?" Y; then
    ENABLE_DASHBOARD=1
    if confirm "Make the dashboard reachable from other devices on your LAN?" N; then
      DASHBOARD_HOST="0.0.0.0"
      echo "${C_YELLOW}LAN access requires login credentials.${C_RESET}"
      prompt_default DASHBOARD_USERNAME "Dashboard username" "$DASHBOARD_USERNAME"
      while [[ -z "$DASHBOARD_PASSWORD" ]]; do
        prompt_secret DASHBOARD_PASSWORD "Dashboard password (required for LAN access)"
        [[ -z "$DASHBOARD_PASSWORD" ]] && log_warn "A password is required when binding to 0.0.0.0."
      done
    else
      DASHBOARD_HOST="127.0.0.1"
    fi
    prompt_default DASHBOARD_PORT "Dashboard port" "$DASHBOARD_PORT"
  else
    ENABLE_DASHBOARD=0
  fi

  echo
  if confirm "Run the messaging gateway (Telegram/Discord/Slack/...) as a service?" N; then
    ENABLE_GATEWAY=1
    echo "${C_DIM}You'll add platform tokens to ${HERMES_HOME}/.hermes/.env after install, then: systemctl restart hermes-gateway${C_RESET}"
  else
    ENABLE_GATEWAY=0
  fi

  echo
  prompt_default SWAP_MIB "Swap file size in MiB (0 to skip)" "$SWAP_MIB"
}

validate_settings() {
  case "$INSTALL_METHOD" in native|docker) ;; *) die "Invalid --method '$INSTALL_METHOD' (native|docker)";; esac
  if [[ "$ENABLE_DASHBOARD" == "1" && "$DASHBOARD_HOST" != "127.0.0.1" && "$DASHBOARD_HOST" != "localhost" ]]; then
    [[ -n "$DASHBOARD_PASSWORD" ]] || die "Dashboard bound to '$DASHBOARD_HOST' but no password set. Set DASHBOARD_PASSWORD or bind to 127.0.0.1."
  fi
}

summary() {
  log_step "Configuration summary"
  cat <<EOF
  Install method : ${INSTALL_METHOD}
  Service user   : ${HERMES_USER}  (home: ${HERMES_HOME})
  Provider key   : ${HERMES_PROVIDER_KEY_NAME}$( [[ -n "$HERMES_PROVIDER_KEY_VALUE" ]] && echo " = (set)" || echo " = (empty — add later)" )
  Default model  : ${HERMES_MODEL:-<hermes default>}
  Dashboard      : $( [[ "$ENABLE_DASHBOARD" == 1 ]] && echo "yes  ->  http://${DASHBOARD_HOST}:${DASHBOARD_PORT}" || echo "no" )
  Gateway        : $( [[ "$ENABLE_GATEWAY" == 1 ]] && echo "yes" || echo "no" )
  Swap           : $( [[ "$SWAP_MIB" -gt 0 ]] 2>/dev/null && echo "${SWAP_MIB} MiB" || echo "untouched" )
EOF
  confirm "Proceed with installation?" Y || die "Aborted by user."
}

# --- System preparation -----------------------------------------------------
apt_install() {
  log_step "Installing system dependencies (apt)"
  export DEBIAN_FRONTEND=noninteractive
  retry 4 apt-get update
  # ripgrep + ffmpeg + git + python + build tooling are Hermes' core deps.
  retry 4 apt-get install -y --no-install-recommends \
    ca-certificates curl git jq ripgrep ffmpeg \
    python3 python3-venv python3-dev python3-pip \
    build-essential pkg-config
  log_ok "Base packages installed"
}

ensure_swap() {
  [[ "${SWAP_MIB:-0}" -gt 0 ]] 2>/dev/null || { log_info "Swap step skipped"; return 0; }
  log_step "Configuring swap (${SWAP_MIB} MiB)"
  if is_dietpi && have /boot/dietpi/func/dietpi-set_swapfile; then
    /boot/dietpi/func/dietpi-set_swapfile "$SWAP_MIB" /var/swap || log_warn "dietpi swap helper failed; continuing"
  else
    local sf=/var/swap
    if ! swapon --show=NAME --noheadings | grep -q "$sf"; then
      fallocate -l "${SWAP_MIB}M" "$sf" 2>/dev/null || dd if=/dev/zero of="$sf" bs=1M count="$SWAP_MIB" status=none
      chmod 600 "$sf"; mkswap "$sf" >/dev/null; swapon "$sf"
      grep -q "^$sf " /etc/fstab || echo "$sf none swap sw 0 0" >>/etc/fstab
    fi
  fi
  log_ok "Swap ready: $(swapon --show=NAME,SIZE --noheadings | tr '\n' ' ')"
}

create_user() {
  log_step "Service account: ${HERMES_USER}"
  if id "$HERMES_USER" >/dev/null 2>&1; then
    log_info "User '${HERMES_USER}' already exists"
  else
    useradd --create-home --home-dir "$HERMES_HOME" --shell /bin/bash "$HERMES_USER"
    log_ok "Created user '${HERMES_USER}'"
  fi
  install -d -o "$HERMES_USER" -g "$HERMES_USER" -m 700 "${HERMES_HOME}/.hermes"
}

# --- Hermes install: native -------------------------------------------------
install_hermes_native() {
  log_step "Installing Hermes Agent (native)"
  # Run the official installer as the service user. It bundles uv and pulls
  # Python 3.11 + node tooling into the user's environment, then exposes the
  # `hermes` shim on PATH (via ~/.bashrc / ~/.local/bin).
  local tmp="${HERMES_HOME}/.cache/hermes-install.sh"
  install -d -o "$HERMES_USER" -g "$HERMES_USER" "${HERMES_HOME}/.cache"
  retry 4 curl -fsSL "$HERMES_INSTALL_URL" -o "$tmp"
  chown "$HERMES_USER:$HERMES_USER" "$tmp"
  log_info "Running upstream installer as '${HERMES_USER}' (this can take several minutes on a Pi)…"
  as_user "$HERMES_USER" "bash '$tmp'" 2>&1 | tee -a "$HERMES_LOG"

  # Resolve the hermes binary inside the user's login environment.
  HERMES_BIN="$(as_user "$HERMES_USER" 'command -v hermes || true' | tr -d '\r')"
  if [[ -z "$HERMES_BIN" ]]; then
    for cand in "${HERMES_HOME}/.local/bin/hermes" "${HERMES_HOME}/.hermes/bin/hermes"; do
      [[ -x "$cand" ]] && HERMES_BIN="$cand" && break
    done
  fi
  [[ -n "$HERMES_BIN" ]] || die "Hermes installed but the 'hermes' binary was not found on the service account's PATH."
  log_ok "hermes binary: $HERMES_BIN"

  # Optional dashboard extras (FastAPI/uvicorn + pty terminal).
  [[ "$ENABLE_DASHBOARD" == "1" ]] && ensure_dashboard_extras
}

# Make sure the web/pty extras are present for the dashboard. Hermes' bundled
# uv environment usually already includes them; this is a belt-and-braces step
# that is robust on Debian 13 (Trixie), where system pip is PEP 668
# "externally managed" and refuses plain installs.
ensure_dashboard_extras() {
  as_user "$HERMES_USER" "$HERMES_BIN --help >/dev/null 2>&1 || true"

  # If uvicorn already imports inside Hermes' own runtime, nothing to do.
  if as_user "$HERMES_USER" "$HERMES_BIN exec python -c 'import uvicorn, fastapi' >/dev/null 2>&1"; then
    log_ok "Dashboard web extras already available in Hermes' environment"
    return 0
  fi

  log_info "Ensuring dashboard web extras (hermes-agent[web,pty])…"
  # 1) Preferred: install into Hermes' own uv-managed environment.
  if as_user "$HERMES_USER" "command -v uv >/dev/null 2>&1"; then
    if as_user "$HERMES_USER" "uv pip install --quiet 'hermes-agent[web,pty]' >/dev/null 2>&1"; then
      log_ok "Installed web extras via uv"
      return 0
    fi
  fi
  # 2) Fallback: user-site pip, tolerating PEP 668 on Trixie.
  if as_user "$HERMES_USER" "pip install --user --quiet 'hermes-agent[web,pty]' >/dev/null 2>&1" \
     || as_user "$HERMES_USER" "pip install --user --break-system-packages --quiet 'hermes-agent[web,pty]' >/dev/null 2>&1"; then
    log_ok "Installed web extras via pip (user site)"
    return 0
  fi
  log_warn "Could not pre-install dashboard web extras. If the dashboard fails to start, run:"
  log_warn "  sudo -u ${HERMES_USER} -H ${HERMES_BIN} dashboard   # surfaces the missing-dependency hint"
}

# --- Hermes install: docker -------------------------------------------------
install_hermes_docker() {
  log_step "Installing Hermes Agent (docker)"
  if ! have docker; then
    log_info "Installing Docker via get.docker.com…"
    retry 4 bash -c 'curl -fsSL https://get.docker.com | sh'
  fi
  systemctl enable --now docker
  usermod -aG docker "$HERMES_USER" || true

  local src="${HERMES_HOME}/hermes-agent"
  if [[ -d "$src/.git" ]]; then
    as_user "$HERMES_USER" "cd '$src' && git pull --ff-only" || true
  else
    as_user "$HERMES_USER" "git clone --depth 1 '$HERMES_REPO' '$src'"
  fi
  # .env for compose lives in ~/.hermes/.env (mounted as /opt/data) and in the
  # compose project dir for build args.
  write_env_file
  ln -sf "${HERMES_HOME}/.hermes/.env" "${src}/.env" 2>/dev/null || \
    as_user "$HERMES_USER" "cp '${HERMES_HOME}/.hermes/.env' '${src}/.env'"

  log_info "Starting docker compose stack…"
  as_user "$HERMES_USER" "cd '$src' && HERMES_UID=\$(id -u) HERMES_GID=\$(id -g) docker compose up -d --build"
  log_ok "Docker stack up. Manage with: cd $src && docker compose ps|logs|down"
}

# --- Config files -----------------------------------------------------------
write_env_file() {
  log_step "Writing ~/.hermes/.env"
  local env_path="${HERMES_HOME}/.hermes/.env"
  if [[ -z "$DASHBOARD_SECRET" && "$ENABLE_DASHBOARD" == "1" && "$DASHBOARD_HOST" != "127.0.0.1" && "$DASHBOARD_HOST" != "localhost" ]]; then
    DASHBOARD_SECRET="$(openssl rand -base64 32 2>/dev/null || head -c32 /dev/urandom | base64)"
  fi

  # Start from the shipped template, then append/override the chosen values.
  install -m 600 -o "$HERMES_USER" -g "$HERMES_USER" "${SCRIPT_DIR}/config/env.example" "$env_path"
  {
    echo ""
    echo "# ---- values written by install-hermes.sh on $(date -u +%FT%TZ) ----"
    if [[ -n "$HERMES_PROVIDER_KEY_NAME" && -n "$HERMES_PROVIDER_KEY_VALUE" ]]; then
      echo "${HERMES_PROVIDER_KEY_NAME}=${HERMES_PROVIDER_KEY_VALUE}"
    fi
    echo "TERMINAL_ENV=local"
    if [[ "$ENABLE_DASHBOARD" == "1" && "$DASHBOARD_HOST" != "127.0.0.1" && "$DASHBOARD_HOST" != "localhost" ]]; then
      echo "HERMES_DASHBOARD_BASIC_AUTH_USERNAME=${DASHBOARD_USERNAME}"
      echo "HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=${DASHBOARD_PASSWORD}"
      echo "HERMES_DASHBOARD_BASIC_AUTH_SECRET=${DASHBOARD_SECRET}"
    fi
    if [[ -n "$EXTRA_ENV" ]]; then
      echo "# ---- EXTRA_ENV ----"
      printf '%s\n' "$EXTRA_ENV"
    fi
  } >>"$env_path"
  chown "$HERMES_USER:$HERMES_USER" "$env_path"; chmod 600 "$env_path"
  log_ok "Wrote $env_path (permissions 600)"
}

apply_model_choice() {
  [[ "$INSTALL_METHOD" == "native" && -n "$HERMES_MODEL" ]] || return 0
  log_info "Setting default model: $HERMES_MODEL"
  as_user "$HERMES_USER" "$HERMES_BIN config set model '$HERMES_MODEL' >/dev/null 2>&1" \
    || log_warn "Could not set model via 'hermes config set'; set it later with 'hermes model'."
}

# --- systemd services (native only) -----------------------------------------
install_services() {
  [[ "$INSTALL_METHOD" == "native" ]] || { log_info "systemd services skipped (docker manages its own lifecycle)"; return 0; }
  log_step "Installing systemd services"

  render_unit() {
    sed -e "s#__HERMES_USER__#${HERMES_USER}#g" \
        -e "s#__HERMES_HOME__#${HERMES_HOME}#g" \
        -e "s#__HERMES_BIN__#${HERMES_BIN}#g" \
        -e "s#__DASH_HOST__#${DASHBOARD_HOST}#g" \
        -e "s#__DASH_PORT__#${DASHBOARD_PORT}#g" \
        "$1"
  }

  if [[ "$ENABLE_DASHBOARD" == "1" ]]; then
    render_unit "${SCRIPT_DIR}/systemd/hermes-dashboard.service" >/etc/systemd/system/hermes-dashboard.service
    log_ok "Installed hermes-dashboard.service"
  fi
  if [[ "$ENABLE_GATEWAY" == "1" ]]; then
    render_unit "${SCRIPT_DIR}/systemd/hermes-gateway.service" >/etc/systemd/system/hermes-gateway.service
    log_ok "Installed hermes-gateway.service"
  fi

  systemctl daemon-reload
  if [[ "$ENABLE_DASHBOARD" == "1" ]]; then systemctl enable --now hermes-dashboard.service; fi
  if [[ "$ENABLE_GATEWAY"  == "1" ]]; then systemctl enable --now hermes-gateway.service; fi
}

# --- Health checks ----------------------------------------------------------
health_check() {
  log_step "Health checks"
  if [[ "$INSTALL_METHOD" == "native" ]]; then
    as_user "$HERMES_USER" "$HERMES_BIN --version 2>/dev/null || $HERMES_BIN --help >/dev/null 2>&1" \
      && log_ok "hermes CLI responds" || log_warn "hermes CLI did not respond cleanly — check $HERMES_LOG"

    if [[ "$ENABLE_DASHBOARD" == "1" ]]; then
      sleep 4
      if systemctl is-active --quiet hermes-dashboard.service; then
        log_ok "hermes-dashboard.service is active"
        curl -fsS --max-time 5 "http://127.0.0.1:${DASHBOARD_PORT}/api/status" >/dev/null 2>&1 \
          && log_ok "Dashboard answering on port ${DASHBOARD_PORT}" \
          || log_warn "Dashboard service active but port ${DASHBOARD_PORT} not answering yet (it may still be warming up)."
      else
        log_warn "hermes-dashboard.service not active. Inspect: journalctl -u hermes-dashboard -e"
      fi
    fi
    if [[ "$ENABLE_GATEWAY" == "1" ]]; then
      systemctl is-active --quiet hermes-gateway.service \
        && log_ok "hermes-gateway.service is active" \
        || log_warn "hermes-gateway.service not active (it needs platform tokens in .env). Inspect: journalctl -u hermes-gateway -e"
    fi
  else
    have docker && docker ps --filter "name=hermes" --format '  {{.Names}}: {{.Status}}' | tee -a "$HERMES_LOG"
  fi
}

final_report() {
  local ip; ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  log_step "Done 🎉  Hermes Agent is installed"
  cat <<EOF

  ${C_BOLD}Service account${C_RESET} : ${HERMES_USER}  (config in ${HERMES_HOME}/.hermes)
  ${C_BOLD}Env file${C_RESET}        : ${HERMES_HOME}/.hermes/.env   (chmod 600)
  ${C_BOLD}Install log${C_RESET}     : ${HERMES_LOG}

EOF
  if [[ "$ENABLE_DASHBOARD" == "1" ]]; then
    if [[ "$DASHBOARD_HOST" == "0.0.0.0" ]]; then
      echo "  ${C_BOLD}Web dashboard${C_RESET}   : http://${ip:-<pi-ip>}:${DASHBOARD_PORT}   (login: ${DASHBOARD_USERNAME})"
    else
      echo "  ${C_BOLD}Web dashboard${C_RESET}   : http://127.0.0.1:${DASHBOARD_PORT}   (local only)"
      echo "                    From another device, SSH-tunnel:"
      echo "                    ${C_DIM}ssh -L ${DASHBOARD_PORT}:127.0.0.1:${DASHBOARD_PORT} ${HERMES_USER}@${ip:-<pi-ip>}${C_RESET}"
    fi
  fi
  cat <<EOF

  ${C_BOLD}Next steps${C_RESET}
    • Finish provider/model setup:   sudo -u ${HERMES_USER} -H ${HERMES_BIN:-hermes} setup
    • Chat from the terminal:        sudo -u ${HERMES_USER} -H ${HERMES_BIN:-hermes}
    • Add messaging tokens:          edit ${HERMES_HOME}/.hermes/.env  then  systemctl restart hermes-gateway
EOF
  if [[ "$INSTALL_METHOD" == "native" ]]; then
    cat <<EOF
    • Service control:               systemctl {status|restart|stop} hermes-dashboard hermes-gateway
    • Logs:                          journalctl -u hermes-dashboard -f
EOF
  fi
  echo
  echo "  ${C_DIM}Docs: https://hermes-agent.nousresearch.com/docs/${C_RESET}"
  echo
}

# --- Main -------------------------------------------------------------------
main() {
  preload_config "$@"
  parse_args "$@"
  preflight
  wizard
  validate_settings
  summary

  apt_install
  ensure_swap
  create_user

  if [[ "$INSTALL_METHOD" == "native" ]]; then
    install_hermes_native
    write_env_file
    apply_model_choice
    install_services
  else
    install_hermes_docker
  fi

  health_check
  final_report
}

main "$@"

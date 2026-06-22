# shellcheck shell=bash
# ---------------------------------------------------------------------------
# hermes-pi/lib/common.sh
# Shared helpers for the Hermes Agent DietPi installer kit.
# Sourced by install-hermes.sh, uninstall-hermes.sh and the DietPi
# Automation_Custom_Script.sh. Designed to be safe under `set -euo pipefail`.
# ---------------------------------------------------------------------------

# --- Colours (auto-disabled when not a TTY or NO_COLOR is set) --------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RESET=$'\033[0m'; C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m'; C_CYAN=$'\033[36m'
else
  C_RESET=''; C_DIM=''; C_BOLD=''; C_RED=''; C_GREEN=''
  C_YELLOW=''; C_BLUE=''; C_CYAN=''
fi

# --- Logging ----------------------------------------------------------------
# A log file may be set by the caller via $HERMES_LOG; otherwise stderr only.
_log() {
  local line="$1"
  printf '%s\n' "$line"
  if [[ -n "${HERMES_LOG:-}" ]]; then
    printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$line" >>"$HERMES_LOG" 2>/dev/null || true
  fi
}
log_info()  { _log "${C_CYAN}[*]${C_RESET} $*"; }
log_ok()    { _log "${C_GREEN}[✓]${C_RESET} $*"; }
log_warn()  { _log "${C_YELLOW}[!]${C_RESET} $*"; }
log_err()   { _log "${C_RED}[✗]${C_RESET} $*" >&2; }
log_step()  { _log ""; _log "${C_BOLD}${C_BLUE}==>${C_RESET} ${C_BOLD}$*${C_RESET}"; }
die()       { log_err "$*"; exit 1; }

# --- Privilege / environment checks -----------------------------------------
require_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    die "This script must be run as root. Try: sudo $0 $*"
  fi
}

# Is this a Raspberry Pi? (best effort, non-fatal)
is_raspberry_pi() {
  grep -qiE 'raspberry pi' /proc/device-tree/model 2>/dev/null \
    || grep -qiE 'raspberry pi' /sys/firmware/devicetree/base/model 2>/dev/null \
    || grep -qiE '^Model\s*:\s*Raspberry Pi' /proc/cpuinfo 2>/dev/null
}

# Is this DietPi?
is_dietpi() { [[ -f /boot/dietpi/.version || -f /boot/dietpi.txt || -d /DietPi ]]; }

# Normalised architecture: arm64 | armhf | amd64 | <raw>
detect_arch() {
  case "$(uname -m)" in
    aarch64|arm64)        echo "arm64" ;;
    armv7l|armv6l|armhf)  echo "armhf" ;;
    x86_64|amd64)         echo "amd64" ;;
    *)                    uname -m ;;
  esac
}

# --- Network retry wrapper (exponential backoff: 2,4,8,16s) -----------------
retry() {
  local max="${1:-4}"; shift
  local n=1 delay=2
  until "$@"; do
    if (( n >= max )); then
      log_err "Command failed after ${max} attempts: $*"
      return 1
    fi
    log_warn "Attempt ${n}/${max} failed; retrying in ${delay}s ..."
    sleep "$delay"
    delay=$(( delay * 2 )); n=$(( n + 1 ))
  done
}

# --- Interactive prompts (no-ops in unattended mode) ------------------------
# These honour ASSUME_YES=1 for fully unattended runs.

# prompt_default <var_name> <question> <default>
prompt_default() {
  local __var="$1" question="$2" default="${3:-}" reply
  if [[ "${ASSUME_YES:-0}" == "1" ]]; then
    printf -v "$__var" '%s' "$default"; return 0
  fi
  read -r -p "$(printf '%s%s%s [%s]: ' "$C_BOLD" "$question" "$C_RESET" "${default:-}")" reply || true
  printf -v "$__var" '%s' "${reply:-$default}"
}

# prompt_secret <var_name> <question>
prompt_secret() {
  local __var="$1" question="$2" reply
  if [[ "${ASSUME_YES:-0}" == "1" ]]; then
    printf -v "$__var" '%s' "${!__var:-}"; return 0
  fi
  read -r -s -p "$(printf '%s%s%s: ' "$C_BOLD" "$question" "$C_RESET")" reply || true
  echo
  printf -v "$__var" '%s' "$reply"
}

# confirm <question> [default:Y/N]  -> returns 0 for yes
confirm() {
  local question="$1" default="${2:-Y}" reply prompt
  if [[ "${ASSUME_YES:-0}" == "1" ]]; then
    [[ "${default^^}" == "Y" ]]
    return
  fi
  if [[ "${default^^}" == "Y" ]]; then prompt="[Y/n]"; else prompt="[y/N]"; fi
  read -r -p "$(printf '%s%s%s %s ' "$C_BOLD" "$question" "$C_RESET" "$prompt")" reply || true
  reply="${reply:-$default}"
  [[ "${reply,,}" == y* ]]
}

# --- Misc -------------------------------------------------------------------
have() { command -v "$1" >/dev/null 2>&1; }

# Run a command as the hermes service user with a login shell so PATH/uv work.
as_user() {
  local user="$1"; shift
  sudo -u "$user" -H bash -lc "$*"
}

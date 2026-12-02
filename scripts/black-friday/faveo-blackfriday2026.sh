#!/usr/bin/env bash
#
# *** STRICTLY FOR INTERNAL USE ONLY - do not share outside Faveo ***
#
# Faveo Helpdesk - Black Friday 2026 Offer Banner + System Update
# Shows a Faveo-blue Black Friday banner, then updates the system packages.
# Supports: Ubuntu, Debian (apt) | RHEL, Rocky, AlmaLinux, CentOS, Fedora (dnf/yum)
#
# Usage:
#   Must be run as root or with sudo.
#   sudo ./faveo-blackfriday.sh          # asks before updating / hardening
#   sudo ./faveo-blackfriday.sh -y       # non-interactive (auto-yes)
#   ./faveo-blackfriday.sh --banner-only # banner only, no updates
#   ./faveo-blackfriday.sh --help        # show help
#

set -euo pipefail

# Where this script lives - the SUMMARY file is saved here.
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || true)"
if [[ -n "$SCRIPT_PATH" && -f "$SCRIPT_PATH" ]]; then
  SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"
else
  SCRIPT_PATH=""          # e.g. run as "curl ... | bash" - no file on disk
  SCRIPT_DIR="$(pwd)"
fi

# ---------- Colours ----------
# Faveo blue. Truecolor only when talking to the terminal directly: GNU
# screen (4.x) and tmux don't understand truecolor codes and show the wrong
# colour (red), so inside them the 256-colour Faveo blue is used instead.
FAVEO_BLUE_RGB="0;114;188"   # #0072BC - change here if your brand hex differs
if [[ -z "${STY:-}" && -z "${TMUX:-}" && -z "${FAVEO_IN_SCREEN:-}" && "${TERM:-}" != screen* && "${TERM:-}" != tmux* ]] \
   && [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
  FG_BLUE="\e[38;2;${FAVEO_BLUE_RGB}m"
else
  FG_BLUE="\e[38;5;25m"     # 256-colour blue (#005FAF), works in screen/tmux
fi
YELLOW="\e[93m"
GREEN="\e[92m"
BOLD="\e[1m"
RESET="\e[0m"

# ---------- Server spec requirements ----------
MIN_VCPU=4          # minimum vCPU
REC_VCPU=8          # recommended vCPU
MIN_RAM_GB=8        # minimum RAM (GB)
REC_RAM_GB=16       # recommended RAM (GB)
RAM_USAGE_LIMIT=80  # warn when RAM usage is above this %
DISK_USAGE_LIMIT=50 # warn when storage usage is above this %
# Storage locations to check (root, Faveo web files, database). Paths that
# don't exist or are on the same disk as one already checked are skipped.
DISK_PATHS=(/ /var/www /var/lib/mysql)

usage() {
  cat <<EOF
Faveo Helpdesk - Black Friday 2026 offer banner + system update

*** STRICTLY FOR INTERNAL USE ONLY - do not share outside Faveo ***

Usage: sudo $(basename "$0") [OPTIONS]    (must be run as root or with sudo)

Shows the Faveo Black Friday banner, checks the OS version, asks once
"Do you want to execute the system update now? [y/N]", then updates packages.
Works on: Ubuntu, Debian, RHEL, Rocky Linux, AlmaLinux, CentOS, Fedora
(uses apt-get, dnf or yum automatically).

Recommended OS versions (older versions get a yellow warning):
  Ubuntu 24.04 only (22.04 works but reaches end of life soon)
  Debian 12 / 13
  RHEL, Rocky Linux, AlmaLinux 9 / 10

After the update it always runs autoclean (safe - only deletes cached
downloads). Unused packages (autoremove) are listed first and only removed
if you answer yes; with -y they are never removed, only listed.

Then it runs a performance check:
  vCPU : minimum ${MIN_VCPU}, recommended ${REC_VCPU}
  RAM  : minimum ${MIN_RAM_GB} GB, recommended ${REC_RAM_GB} GB
  RAM usage above ${RAM_USAGE_LIMIT}% gives a warning to plan a spec upgrade.
  Storage usage above ${DISK_USAGE_LIMIT}% gives a warning to increase storage.

Then (step 3) it hardens the running web server as in the Faveo docs by
editing ONLY the Faveo site config (Apache: faveo-ssl.conf, nginx: faveo.conf).
Only the Faveo site is hardened - other sites on the server are not touched.
The detected Faveo config file is shown and you confirm it first; if it is
wrong or not found, you are asked for the right file (or its folder).
The changes are listed and confirmed first, the file is backed up next to
itself (<file>.bak-<date-time>), tested before restart, and restored if
anything fails.

Then (step 4) it runs the Faveo health check (all checks of the Faveo basic
troubleshooting script): SSL, system info, services, Faveo app info, cron,
supervisor, SSH users, billing connection, root-owned files, ports, firewall,
disk I/O, top processes, network, Faveo size, PHP config, PHP extensions and
timeouts. It asks for the Faveo folder, domain, extra ports, disk-test folder
and MySQL folder (with -y the defaults are used). It may install the small
tools ioping, bc and openssl if they are missing. Read-only otherwise.

At the end the SUMMARY (with the health check problems) is shown and saved
next to this script, together with the full health check log, and you are
asked whether to remove this script.

The script runs inside a screen session named "faveoblackfridayoffer"
(screen is installed if missing), so it keeps running if SSH disconnects.
Reconnect with: sudo screen -r faveoblackfridayoffer

Options:
  -y, --yes          Don't ask - run the update and apply hardening straight away
                     (unused packages are still only listed, never removed)
  -b, --banner-only  Banner, OS and performance check only; skip the system
                     update, hardening and health check
  -h, --help         Show this help and exit

Examples:
  sudo $(basename "$0")              # banner + asks once before updating
  sudo $(basename "$0") -y           # banner + unattended upgrade
  sudo $(basename "$0") --banner-only     # just show the banner
EOF
}

SCRIPT_ARGS=("$@")
AUTO_YES=""
YES_FLAG=0
BANNER_ONLY=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--yes)          AUTO_YES="-y"; YES_FLAG=1 ;;
    -b|--banner-only)  BANNER_ONLY=1 ;;
    -h|--help)         usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; echo >&2; usage >&2; exit 1 ;;
  esac
  shift
done

# ---------- Must run as root (or with sudo) ----------
if [[ $EUID -ne 0 ]]; then
  echo -e "\e[91m\e[1m[ERROR] This script must be run as root or with sudo.\e[0m" >&2
  echo "Run it like this:" >&2
  echo "  sudo bash $(basename "$0")" >&2
  echo "or log in as root and run:" >&2
  echo "  bash $(basename "$0")" >&2
  exit 1
fi

WIDTH=72

# Print one line of the banner, centred, in Faveo blue text.
banner_line() {
  local text="$1" color="${2:-$FG_BLUE}"
  local len=${#text}
  local pad_left=$(( (WIDTH - len) / 2 ))
  local pad_right=$(( WIDTH - len - pad_left ))
  printf "${color}${BOLD}%*s%s%*s${RESET}\n" "$pad_left" "" "$text" "$pad_right" ""
}

# Print a block of ASCII art (read from stdin) centred inside the banner.
banner_art() {
  local color="${1:-$FG_BLUE}" line
  while IFS= read -r line; do
    banner_line "$line" "$color"
  done
}

show_banner() {
  clear 2>/dev/null || true
  echo
  banner_line ""
  banner_line "========================================================"
  banner_line ""
  banner_art <<'ART'
 _____ ___     _______ ___  
|  ___/ \ \   / / ____/ _ \ 
| |_ / _ \ \ / /|  _|| | | |
|  _/ ___ \ V / | |__| |_| |
|_|/_/   \_\_/  |_____\___/ 
                            
ART
  banner_art <<'ART'
 _   _ _____ _     ____  ____  _____ ____  _  __
| | | | ____| |   |  _ \|  _ \| ____/ ___|| |/ /
| |_| |  _| | |   | |_) | | | |  _| \___ \| ' / 
|  _  | |___| |___|  __/| |_| | |___ ___) | . \ 
|_| |_|_____|_____|_|   |____/|_____|____/|_|\_\
                                                
ART
  banner_line "--------------------------------------------------------"
  banner_line ""
  banner_art <<'ART'
 ____  _            _      _____     _     _             
| __ )| | __ _  ___| | __ |  ___| __(_) __| | __ _ _   _ 
|  _ \| |/ _` |/ __| |/ / | |_ | '__| |/ _` |/ _` | | | |
| |_) | | (_| | (__|   <  |  _|| |  | | (_| | (_| | |_| |
|____/|_|\__,_|\___|_|\_\ |_|  |_|  |_|\__,_|\__,_|\__, |
                                                   |___/ 
ART
  banner_art <<'ART'
 ____   ___ ____   __      ___  _____ _____ _____ ____  
|___ \ / _ \___ \ / /_    / _ \|  ___|  ___| ____|  _ \ 
  __) | | | |__) | '_ \  | | | | |_  | |_  |  _| | |_) |
 / __/| |_| / __/| (_) | | |_| |  _| |  _| | |___|  _ < 
|_____|\___/_____|\___/   \___/|_|   |_|   |_____|_| \_\
                                                        
ART
  banner_line "Biggest discount of the year on all Faveo plans!"
  banner_line ""
  banner_line "Visit: https://www.faveohelpdesk.com"
  banner_line ""
  banner_line "========================================================"
  banner_line ""
  echo
  echo -e "${YELLOW}${BOLD}*** STRICTLY FOR INTERNAL USE ONLY - do not share outside Faveo ***${RESET}"
  echo
}

step() {
  echo -e "${FG_BLUE}${BOLD}==> $1${RESET}"
}

# Detect the distro name, ID and version from /etc/os-release.
detect_os() {
  OS_NAME="Unknown Linux"
  OS_ID="unknown"
  OS_VERSION=""
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    OS_NAME="$(. /etc/os-release && echo "${PRETTY_NAME:-${NAME:-Unknown Linux}}")"
    # shellcheck disable=SC1091
    OS_ID="$(. /etc/os-release && echo "${ID:-unknown}")"
    # shellcheck disable=SC1091
    OS_VERSION="$(. /etc/os-release && echo "${VERSION_ID:-}")"
  elif [[ -r /etc/redhat-release ]]; then
    OS_NAME="$(cat /etc/redhat-release)"
    OS_ID="rhel"
    OS_VERSION="$(grep -oE '[0-9]+(\.[0-9]+)?' /etc/redhat-release | head -1)"
  fi
  OS_MAJOR="${OS_VERSION%%.*}"
  [[ "$OS_MAJOR" =~ ^[0-9]+$ ]] || OS_MAJOR=0
}

# Check the OS version against the recommended versions.
# Sets OS_STATUS (ok | warning) and OS_MESSAGE.
check_os_version() {
  OS_STATUS="ok"
  OS_MESSAGE="${OS_NAME} is a recommended version."

  case "$OS_ID" in
    ubuntu)
      if (( OS_MAJOR == 24 )); then
        :
      elif (( OS_MAJOR > 24 )); then
        OS_STATUS="warning"
        OS_MESSAGE="Ubuntu ${OS_VERSION} is not supported yet. The recommended version is Ubuntu 24.04 LTS."
      elif (( OS_MAJOR == 22 )); then
        OS_STATUS="warning"
        OS_MESSAGE="Ubuntu ${OS_VERSION} will reach end of life soon. Please upgrade to Ubuntu 24.04 LTS."
      else
        OS_STATUS="warning"
        OS_MESSAGE="Ubuntu ${OS_VERSION} has reached end of life (EOL). Please upgrade to Ubuntu 24.04 LTS."
      fi
      ;;
    debian)
      if [[ -z "$OS_VERSION" ]]; then
        OS_STATUS="warning"
        OS_MESSAGE="${OS_NAME} (testing/unstable) is not a recommended version. Please use Debian 12 or 13."
      elif (( OS_MAJOR < 12 )); then
        OS_STATUS="warning"
        OS_MESSAGE="Debian ${OS_VERSION} has reached end of life (EOL). Please upgrade to Debian 12 or 13."
      fi
      ;;
    rhel|rocky|almalinux)
      local label
      case "$OS_ID" in
        rhel)      label="RHEL" ;;
        rocky)     label="Rocky Linux" ;;
        almalinux) label="AlmaLinux" ;;
      esac
      if (( OS_MAJOR >= 9 )); then
        :
      elif (( OS_MAJOR == 8 )); then
        OS_STATUS="warning"
        OS_MESSAGE="${label} ${OS_VERSION} is an older version. Please upgrade to ${label} 9 or 10."
      else
        OS_STATUS="warning"
        OS_MESSAGE="${label} ${OS_VERSION} has reached end of life (EOL). Please upgrade to ${label} 9 or 10."
      fi
      ;;
    *)
      OS_STATUS="warning"
      OS_MESSAGE="${OS_NAME} is not in the recommended list (Ubuntu 24/22, Debian 12/13, RHEL/Rocky/AlmaLinux 9/10)."
      ;;
  esac
}

# Print the OS check result: green when fine, yellow warning otherwise.
print_os_status() {
  if [[ "$OS_STATUS" == "ok" ]]; then
    echo -e "${GREEN}${BOLD}[OK] ${OS_MESSAGE}${RESET}"
  else
    echo -e "${YELLOW}${BOLD}[WARNING] ${OS_MESSAGE}${RESET}"
  fi
}

# Pick the package manager:
#   apt-get -> Ubuntu, Debian
#   dnf     -> RHEL 8+, Rocky, AlmaLinux, CentOS Stream, Fedora, Oracle Linux 8+
#   yum     -> RHEL 7, CentOS 7, Oracle Linux 7
detect_pkg_manager() {
  for pm in apt-get dnf yum; do
    if command -v "$pm" >/dev/null 2>&1; then
      PKG_MANAGER="$pm"
      return 0
    fi
  done
  echo "No supported package manager found (apt-get, dnf, yum)." >&2
  exit 1
}

# Returns non-zero if the update fails - the script then carries on with
# steps 2 and 3 and shows "Update : FAILED" in the summary.
run_updates() {
  detect_pkg_manager

  SUDO=""
  if [[ $EUID -ne 0 ]]; then
    if command -v sudo >/dev/null 2>&1; then
      SUDO="sudo"
    else
      echo "Please run this script as root (sudo is not installed)." >&2
      return 1
    fi
  fi

  step "Package manager: ${PKG_MANAGER}"
  echo

  case "$PKG_MANAGER" in
    apt-get)
      # Wait up to 5 minutes if another apt/unattended-upgrades holds the lock.
      # NEEDRESTART_MODE=l : Ubuntu's needrestart only lists services, no menu.
      local APT_OPTS=(-o DPkg::Lock::Timeout=300)
      step "Running: apt update"
      $SUDO env NEEDRESTART_MODE=l apt-get "${APT_OPTS[@]}" update || return 1
      echo
      step "Running: apt upgrade ${AUTO_YES}"
      $SUDO env NEEDRESTART_MODE=l apt-get "${APT_OPTS[@]}" upgrade $AUTO_YES || return 1
      # Packages "kept back" by apt-get upgrade (need new dependencies).
      HELD_BACK="$(apt list --upgradable 2>/dev/null | awk -F/ 'NR>1 && NF>1 {print $1}' || true)"
      ;;
    dnf|yum)
      # check-update exits 100 when updates are available - that is not an error.
      step "Running: ${PKG_MANAGER} check-update"
      local rc=0
      $SUDO "$PKG_MANAGER" check-update || rc=$?
      if [[ $rc -ne 0 && $rc -ne 100 ]]; then
        echo "${PKG_MANAGER} check-update failed (exit code $rc)." >&2
        return 1
      fi
      echo
      step "Running: ${PKG_MANAGER} upgrade ${AUTO_YES}"
      $SUDO "$PKG_MANAGER" upgrade $AUTO_YES || return 1
      ;;
  esac
}

# Is a reboot needed after the update (e.g. new kernel)?
check_reboot() {
  REBOOT_STATUS="not required"
  REBOOT_REASON=""
  if [[ -f /var/run/reboot-required ]]; then
    REBOOT_STATUS="REQUIRED"
    REBOOT_REASON="$(sort -u /var/run/reboot-required.pkgs 2>/dev/null | tr '\n' ' ' || true)"
  elif command -v dnf >/dev/null 2>&1; then
    local rc=0
    dnf -q needs-restarting -r >/dev/null 2>&1 || rc=$?
    case $rc in
      0) ;;
      1) REBOOT_STATUS="REQUIRED" ;;
      *) REBOOT_STATUS="unknown (dnf needs-restarting not available)" ;;
    esac
  elif command -v needs-restarting >/dev/null 2>&1; then
    needs-restarting -r >/dev/null 2>&1 || REBOOT_STATUS="REQUIRED"
  fi
}

# Ask a yes/no question on the terminal. Returns 0 for yes.
ask_yes_no() {
  local answer=""
  echo -ne "${FG_BLUE}${BOLD}$1 [y/N]: ${RESET}" >&2
  read -r answer </dev/tty || answer=""
  [[ "$answer" =~ ^([yY]|[yY][eE][sS])$ ]]
}

has_tty() {
  [[ -r /dev/tty ]] && { true </dev/tty; } 2>/dev/null
}

# After the update:
#   1. autoclean - always (only deletes cached download files, safe)
#   2. autoremove - list unused packages first; remove only on "yes".
#      With -y (or without a terminal) nothing is removed - the list is
#      shown in the summary so you can review it.
run_cleanup() {
  echo
  case "$PKG_MANAGER" in
    apt-get)
      step "Running: apt autoclean"
      $SUDO apt-get -o DPkg::Lock::Timeout=300 autoclean || CLEAN_STATUS="failed"
      ;;
    dnf|yum)
      step "Running: ${PKG_MANAGER} clean all"
      $SUDO "$PKG_MANAGER" clean all || CLEAN_STATUS="failed"
      ;;
  esac
  [[ "$CLEAN_STATUS" == "failed" ]] || CLEAN_STATUS="done"

  echo
  step "Checking for unused packages (autoremove)..."
  AUTOREMOVE_LIST=""
  case "$PKG_MANAGER" in
    apt-get)
      AUTOREMOVE_LIST="$($SUDO apt-get --dry-run autoremove 2>/dev/null | awk '/^Remv /{print $2}' || true)"
      AUTOREMOVE_CMD="sudo apt-get autoremove"
      ;;
    dnf)
      AUTOREMOVE_LIST="$($SUDO dnf -q repoquery --unneeded --qf '%{name}\n' 2>/dev/null | sed '/^$/d' || true)"
      AUTOREMOVE_CMD="sudo dnf autoremove"
      ;;
    *)
      AUTOREMOVE_STATUS="not checked on ${PKG_MANAGER} - review manually"
      return 0
      ;;
  esac

  local count
  count=$(printf '%s\n' "$AUTOREMOVE_LIST" | sed '/^$/d' | wc -l)
  if (( count == 0 )); then
    step "No unused packages found."
    AUTOREMOVE_STATUS="nothing to remove"
    return 0
  fi

  echo -e "${YELLOW}${BOLD}The following ${count} package(s) are no longer needed:${RESET}"
  printf '%s\n' "$AUTOREMOVE_LIST" | sed '/^$/d; s/^/    - /'
  echo

  if (( YES_FLAG == 1 )) || ! has_tty; then
    echo -e "${YELLOW}${BOLD}Not removing them automatically. Review the list, then run: ${AUTOREMOVE_CMD}${RESET}"
    AUTOREMOVE_STATUS="skipped - ${count} unused package(s) to review"
    AUTOREMOVE_PENDING=1
  elif ask_yes_no "Do you want to remove these ${count} unused package(s)?"; then
    echo
    step "Running: ${AUTOREMOVE_CMD#sudo } -y"
    if $SUDO env NEEDRESTART_MODE=l $PKG_MANAGER autoremove -y; then
      AUTOREMOVE_STATUS="removed ${count} unused package(s)"
    else
      AUTOREMOVE_STATUS="FAILED - see the output above"
    fi
  else
    AUTOREMOVE_STATUS="skipped - you answered no (${count} package(s) kept)"
    AUTOREMOVE_PENDING=1
  fi
}

# ---------- Step 2: performance check ----------
# Results are stored in PERF_STATUS / PERF_MSG (one entry per check).
PERF_STATUS=()
PERF_MSG=()

add_perf() {
  PERF_STATUS+=("$1")
  PERF_MSG+=("$2")
}

check_performance() {
  PERF_STATUS=()
  PERF_MSG=()

  # vCPU count
  local vcpu
  vcpu="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 0)"
  if (( vcpu < MIN_VCPU )); then
    add_perf warning "vCPU: ${vcpu} - below the minimum ${MIN_VCPU} vCPU (recommended ${REC_VCPU} vCPU). Please upgrade the server."
  elif (( vcpu < REC_VCPU )); then
    add_perf warning "vCPU: ${vcpu} - meets the minimum ${MIN_VCPU} vCPU, but ${REC_VCPU} vCPU is recommended."
  else
    add_perf ok "vCPU: ${vcpu} - meets the recommended ${REC_VCPU} vCPU."
  fi

  # RAM size (from /proc/meminfo, in kB)
  local total_kb avail_kb
  total_kb="$(awk '/^MemTotal:/{print $2}' /proc/meminfo)"
  avail_kb="$(awk '/^MemAvailable:/{print $2}' /proc/meminfo)"
  if [[ -z "$avail_kb" ]]; then
    # very old kernels have no MemAvailable
    avail_kb="$(awk '/^(MemFree|Buffers|Cached):/{s+=$2} END{print s}' /proc/meminfo)"
  fi
  local used_kb=$(( total_kb - avail_kb ))
  local total_gb used_gb used_pct
  total_gb="$(awk -v k="$total_kb" 'BEGIN{printf "%.1f", k/1048576}')"
  used_gb="$(awk -v k="$used_kb" 'BEGIN{printf "%.1f", k/1048576}')"
  used_pct=$(( used_kb * 100 / total_kb ))

  # An "8 GB" server shows about 7.6 GB to Linux (kernel reserves some),
  # so allow 10% tolerance when comparing.
  local min_kb=$(( MIN_RAM_GB * 1048576 * 90 / 100 ))
  local rec_kb=$(( REC_RAM_GB * 1048576 * 90 / 100 ))
  if (( total_kb < min_kb )); then
    add_perf warning "RAM: ${total_gb} GB - below the minimum ${MIN_RAM_GB} GB (recommended ${REC_RAM_GB} GB). Please upgrade the server."
  elif (( total_kb < rec_kb )); then
    add_perf warning "RAM: ${total_gb} GB - meets the minimum ${MIN_RAM_GB} GB, but ${REC_RAM_GB} GB is recommended."
  else
    add_perf ok "RAM: ${total_gb} GB - meets the recommended ${REC_RAM_GB} GB."
  fi

  # RAM usage right now
  if (( used_pct > RAM_USAGE_LIMIT )); then
    add_perf warning "RAM usage: ${used_pct}% (${used_gb} GB of ${total_gb} GB used) - above ${RAM_USAGE_LIMIT}%. You will need to upgrade the server spec (RAM) in future."
  else
    add_perf ok "RAM usage: ${used_pct}% (${used_gb} GB of ${total_gb} GB used)."
  fi

  # Storage usage for each disk in DISK_PATHS (each disk checked once)
  local path seen=" " dev size_kb usedk_kb pct mnt size_gb dused_gb
  for path in "${DISK_PATHS[@]}"; do
    [[ -e "$path" ]] || continue
    read -r dev size_kb usedk_kb pct mnt < <(df -Pk "$path" 2>/dev/null | awk 'NR==2{print $1, $2, $3, $5, $6}') || continue
    [[ -n "${size_kb:-}" ]] || continue
    [[ "$seen" == *" $dev "* ]] && continue
    seen+="$dev "
    pct="${pct%\%}"
    size_gb="$(awk -v k="$size_kb" 'BEGIN{printf "%.1f", k/1048576}')"
    dused_gb="$(awk -v k="$usedk_kb" 'BEGIN{printf "%.1f", k/1048576}')"
    if (( pct > DISK_USAGE_LIMIT )); then
      add_perf warning "Storage (${mnt}): ${pct}% used (${dused_gb} GB of ${size_gb} GB) - above ${DISK_USAGE_LIMIT}%. Please increase the server storage."
    else
      add_perf ok "Storage (${mnt}): ${pct}% used (${dused_gb} GB of ${size_gb} GB)."
    fi
  done
}

print_performance() {
  local i
  for i in "${!PERF_MSG[@]}"; do
    if [[ "${PERF_STATUS[$i]}" == "ok" ]]; then
      echo -e "${GREEN}${BOLD}[OK] ${PERF_MSG[$i]}${RESET}"
    else
      echo -e "${YELLOW}${BOLD}[WARNING] ${PERF_MSG[$i]}${RESET}"
    fi
  done
}

# ---------- Step 3: server hardening ----------
# Follows the Faveo docs "virtual host configuration for security hardening":
#   https://docs.faveohelpdesk.com/docs/helpers/server-hardening/apache-hardening
#   https://docs.faveohelpdesk.com/docs/helpers/server-hardening/nginx-hardening
# ONLY the Faveo site config is edited, and only the Faveo site is affected
# (settings go inside its <VirtualHost> / server { } blocks). If the file is
# not found automatically, you are asked for its path:
#   Apache: /etc/apache2/sites-available/faveo-ssl.conf  (RHEL: /etc/httpd/conf.d/faveo-ssl.conf)
#   nginx : /etc/nginx/sites-available/faveo.conf
# Apart from a backup copy next to it (<file>.bak-<date-time>), no other
# system file is created or changed. The file is backed up first,
# the config is tested before restart, and restored automatically on failure.
# The added lines sit between "# BEGIN faveo-hardening" / "# END faveo-hardening"
# so a re-run replaces them instead of adding them twice.
BACKUP_STAMP="$(date +%Y%m%d-%H%M%S)"
MARK_BEGIN="# BEGIN faveo-hardening"
MARK_END="# END faveo-hardening"

HARDEN_STATUS="skipped"
PRECHECK_FAILED=""
WEB_SERVERS=()
PHP_MODE=""
PHP_VERSION=""
PHP_SERVICE=""
APACHE_SERVICE=""
APACHE_SITE_FILE=""
NGINX_SITE_FILE=""
APACHE_NEW=""
NGINX_NEW=""
HARDEN_NOTES=()
EDITED_FILES=()
PRECHECK_MODULES=()           # Apache modules enabled to fix the EXISTING config (kept)
APACHE_STOPPED=0              # 1 = Apache is installed/enabled but not running
NGINX_STOPPED=0               # 1 = nginx is installed/enabled but not running
ENABLE_HEADERS=0              # 1 = mod_headers is off and will be enabled (a2enmod headers)
HEADERS_ENABLED_BY_SCRIPT=0   # 1 = this run enabled it (undone on rollback)

cleanup_tmp() { rm -f "${APACHE_NEW:-}" "${NGINX_NEW:-}" "${HC_LOG:-}" "${HC_ISSUES:-}"; }
trap cleanup_tmp EXIT

has_systemd() { [[ -d /run/systemd/system ]]; }

service_restart() {
  step "Restarting ${1}"
  if has_systemd; then systemctl restart "$1"; else service "$1" restart; fi
}

service_running() {
  if has_systemd; then systemctl is-active --quiet "$1"; else service "$1" status >/dev/null 2>&1; fi
}

detect_web_server() {
  WEB_SERVERS=()
  pgrep -x nginx >/dev/null 2>&1 && WEB_SERVERS+=(nginx)
  if pgrep -x apache2 >/dev/null 2>&1; then
    WEB_SERVERS+=(apache); APACHE_SERVICE="apache2"
  elif pgrep -x httpd >/dev/null 2>&1; then
    WEB_SERVERS+=(apache); APACHE_SERVICE="httpd"
  fi
  # Nothing running? The web server may be down because its config is broken
  # (e.g. a failed restart). Pick it up if its service is enabled or failed.
  (( ${#WEB_SERVERS[@]} == 0 )) && has_systemd && detect_stopped_web_server
  return 0
}

svc_known()  { systemctl is-enabled --quiet "$1" 2>/dev/null || systemctl is-failed --quiet "$1" 2>/dev/null; }
svc_failed() { systemctl is-failed --quiet "$1" 2>/dev/null; }

# No web server running: look for a stopped Apache / nginx (service enabled
# or failed). If both are found: use the one whose service FAILED (it was
# meant to run); otherwise ask which one Faveo uses (with -y / no terminal:
# skip, because guessing could harden and start the wrong one).
detect_stopped_web_server() {
  local svc apache_svc="" nginx_svc="" pick="" answer=""
  for svc in apache2 httpd; do
    if svc_known "$svc"; then apache_svc="$svc"; break; fi
  done
  svc_known nginx && nginx_svc="nginx"

  if [[ -n "$apache_svc" && -n "$nginx_svc" ]]; then
    if svc_failed "$apache_svc" && ! svc_failed nginx; then
      pick=apache
    elif svc_failed nginx && ! svc_failed "$apache_svc"; then
      pick=nginx
    elif (( YES_FLAG != 1 )) && has_tty; then
      echo -e "${YELLOW}${BOLD}[WARNING] No web server is running. Both Apache (${apache_svc}) and nginx are installed and stopped.${RESET}"
      echo -ne "${FG_BLUE}${BOLD}Which web server does Faveo use? 1) Apache  2) nginx  (Enter = skip hardening): ${RESET}" >&2
      read -r answer </dev/tty || answer=""
      case "$answer" in 1) pick=apache ;; 2) pick=nginx ;; esac
    else
      HARDEN_NOTES+=("No web server is running, and both Apache and nginx are installed and stopped - hardening skipped (run without -y to choose one).")
    fi
  elif [[ -n "$apache_svc" ]]; then
    pick=apache
  elif [[ -n "$nginx_svc" ]]; then
    pick=nginx
  fi

  case "$pick" in
    apache) WEB_SERVERS+=(apache); APACHE_SERVICE="$apache_svc"; APACHE_STOPPED=1 ;;
    nginx)  WEB_SERVERS+=(nginx); NGINX_STOPPED=1 ;;
  esac
  return 0
}

# Running PHP: PHP-FPM first, then Apache mod_php.
detect_php() {
  local master
  master="$(pgrep -a -f 'php-fpm: master process' 2>/dev/null | head -1 || true)"
  if [[ -n "$master" ]]; then
    PHP_MODE="php-fpm"
    if [[ "$master" =~ /etc/php/([0-9]+\.[0-9]+)/fpm ]]; then
      PHP_SERVICE="php${BASH_REMATCH[1]}-fpm"          # Ubuntu / Debian
      PHP_VERSION="$("php-fpm${BASH_REMATCH[1]}" -v 2>/dev/null | awk 'NR==1{print $2}' || true)"
    else
      PHP_SERVICE="php-fpm"                            # RHEL / Rocky / AlmaLinux
      PHP_VERSION="$(php-fpm -v 2>/dev/null | awk 'NR==1{print $2}' || true)"
    fi
  elif [[ -n "$APACHE_SERVICE" ]] && apache_ctl -M 2>/dev/null | grep 'php[0-9]*_module' >/dev/null; then
    PHP_MODE="mod_php"
  fi
  if [[ -n "$PHP_MODE" && -z "$PHP_VERSION" ]]; then
    PHP_VERSION="$(php -r 'echo PHP_VERSION;' 2>/dev/null || echo unknown)"
  fi
  return 0
}

# RHEL's "apachectl" does not pass options like -M / -D DUMP_INCLUDES to
# Apache, so call apache2ctl (Debian/Ubuntu) or httpd (RHEL) directly.
apache_ctl() {
  if command -v apache2ctl >/dev/null 2>&1; then
    apache2ctl "$@"
  elif command -v httpd >/dev/null 2>&1; then
    httpd "$@"
  else
    apachectl "$@"
  fi
}

# Config files the running web server loads.
apache_loaded_files() { apache_ctl -t -D DUMP_INCLUDES 2>/dev/null | awk '/\.conf/{print $NF}' || true; }
nginx_loaded_files()  { nginx -T 2>/dev/null | awk '/^# configuration file /{f=$4; sub(/:$/,"",f); print f}' || true; }

# Pick the Faveo site config from the loaded files (prefer the SSL one) and
# return the real file behind the sites-enabled symlink.
find_site_file() {
  local list="$1" kind="$2" f=""
  f="$(grep -E '/faveo[^/]*ssl[^/]*\.conf$' <<<"$list" | head -1 || true)"
  [[ -n "$f" ]] || f="$(grep -E '/faveo[^/]*\.conf$' <<<"$list" | head -1 || true)"
  if [[ -z "$f" ]]; then
    # fallback: the file whose document root is /var/www/faveo
    local c
    while IFS= read -r c; do
      [[ -f "$c" ]] || continue
      if [[ "$kind" == apache ]] && grep -Eq '^[[:space:]]*DocumentRoot[[:space:]]+"?/var/www/faveo' "$c"; then f="$c"; break; fi
      if [[ "$kind" == nginx  ]] && grep -Eq '^[[:space:]]*root[[:space:]]+/var/www/faveo' "$c"; then f="$c"; break; fi
    done <<<"$list"
  fi
  [[ -n "$f" ]] && readlink -f "$f"
  return 0
}

# Ask for the Faveo config when it is not found automatically.
# Accepts a file, or a folder (e.g. /etc/apache2/sites-available) to choose from.
# Prints the chosen file on stdout; prompts go to the terminal.
ask_site_file() {
  local label="$1" example="$2" reason="${3:-notfound}" p tries=0
  (( YES_FLAG == 1 )) && return 0
  has_tty || return 0
  if [[ "$reason" == "notfound" ]]; then
    echo -e "${YELLOW}${BOLD}[NOTE] The Faveo ${label} config (faveo-ssl.conf / faveo.conf) was not found automatically.${RESET}" >&2
  fi
  while (( tries < 3 )); do
    tries=$(( tries + 1 ))
    echo -ne "${FG_BLUE}${BOLD}Enter the Faveo ${label} config file or its sites-available folder (e.g. ${example}), or press Enter to skip: ${RESET}" >&2
    read -r p </dev/tty || p=""
    [[ -n "$p" ]] || return 0
    if [[ -d "$p" ]]; then
      local files=() i choice
      for i in "$p"/*.conf; do [[ -f "$i" ]] && files+=("$i"); done
      if (( ${#files[@]} == 0 )); then
        echo -e "${YELLOW}${BOLD}No .conf files in ${p}.${RESET}" >&2
        continue
      fi
      echo "Config files in ${p}:" >&2
      for i in "${!files[@]}"; do echo "  $(( i + 1 ))) ${files[$i]}" >&2; done
      echo -ne "${FG_BLUE}${BOLD}Which one is used for Faveo? Enter the number: ${RESET}" >&2
      read -r choice </dev/tty || choice=""
      if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#files[@]} )); then
        readlink -f "${files[$(( choice - 1 ))]}"
        return 0
      fi
      echo -e "${YELLOW}${BOLD}Invalid choice.${RESET}" >&2
    elif [[ -f "$p" ]]; then
      readlink -f "$p"
      return 0
    else
      echo -e "${YELLOW}${BOLD}Not found: ${p}${RESET}" >&2
    fi
  done
  return 0
}

# Confirm the auto-detected Faveo config before using it. On "no" the user
# enters the right file/folder. With -y (or no terminal) the detected file is used.
confirm_site_file() {
  local label="$1" file="$2" example="$3"
  if (( YES_FLAG == 1 )) || ! has_tty; then
    echo "$file"
    return 0
  fi
  echo -e "${FG_BLUE}${BOLD}==> Detected Faveo ${label} config: ${file}${RESET}" >&2
  if ask_yes_no "Is this the Faveo ${label} config file to harden?"; then
    echo "$file"
  else
    ask_site_file "$label" "$example" other
  fi
  return 0
}

strip_old_block() { sed "/${MARK_BEGIN}/,/${MARK_END}/d" "$1"; }

# Remove "Indexes" from Options lines (directory listing off). Keeps -Indexes.
OPTIONS_SED='/^[[:space:]]*Options[[:space:]]/{s/(^|[[:space:]])\+?Indexes([[:space:]]|$)/\1\2/g;s/([^[:space:]])[[:space:]]{2,}/\1 /g;s/[[:space:]]+$//;s/^([[:space:]]*Options)$/\1 None/}'

# ----- Apache (faveo-ssl.conf) -----
# The settings go INSIDE each <VirtualHost> of the Faveo config, so only the
# Faveo site is affected - other sites on the server are not touched.
# (ServerTokens is left out: Apache only allows it server-wide.)
apache_vhost_block() {
  cat <<'EOF'
    # BEGIN faveo-hardening
    FileETag None
    ServerSignature Off
    TraceEnable Off
    Protocols h2 http/1.1
    <IfModule mod_headers.c>
        Header set X-Frame-Options "SAMEORIGIN"
        Header set X-XSS-Protection "1; mode=block"
        Header always set Referrer-Policy "strict-origin"
        Header always set Permissions-Policy "geolocation=(), midi=(), sync-xhr=(), microphone=(), camera=(), magnetometer=(), gyroscope=(), fullscreen=(self), payment=()"
        <If "%{HTTPS} == 'on'">
            Header always set Strict-Transport-Security "max-age=31536000; includeSubdomains"
        </If>
    </IfModule>
    # END faveo-hardening
EOF
}

plan_apache() {
  local example="/etc/apache2/sites-available/faveo-ssl.conf"
  [[ -d /etc/httpd ]] && example="/etc/httpd/conf.d/faveo-ssl.conf"
  if (( DETAILS_CONFIRMED == 1 )); then
    APACHE_SITE_FILE="$APACHE_PICK"      # confirmed at the start (empty = none given -> skipped)
    [[ -n "$APACHE_SITE_FILE" ]] && step "Faveo Apache config (confirmed at the start): ${APACHE_SITE_FILE}"
  elif APACHE_SITE_FILE="$(find_site_file "$(apache_loaded_files)" apache)"; [[ -n "$APACHE_SITE_FILE" ]]; then
    APACHE_SITE_FILE="$(confirm_site_file Apache "$APACHE_SITE_FILE" "$example")"
  else
    APACHE_SITE_FILE="$(ask_site_file Apache "$example")"
  fi
  if [[ -z "$APACHE_SITE_FILE" || ! -f "$APACHE_SITE_FILE" ]]; then
    HARDEN_NOTES+=("Apache: Faveo site config not found - Apache hardening skipped.")
    APACHE_SITE_FILE=""
    return 0
  fi
  if ! grep -Eq '^[[:space:]]*</VirtualHost>' "$APACHE_SITE_FILE"; then
    HARDEN_NOTES+=("Apache: no <VirtualHost> found in ${APACHE_SITE_FILE} - Apache hardening skipped.")
    APACHE_SITE_FILE=""
    return 0
  fi
  # The security headers need mod_headers. Check it, and enable it if it is off.
  if apache_ctl -M 2>/dev/null | grep 'headers_module' >/dev/null; then
    step "Apache mod_headers: already enabled"
  elif command -v a2enmod >/dev/null 2>&1; then
    step "Apache mod_headers: NOT enabled - it will be enabled (a2enmod headers)"
    ENABLE_HEADERS=1
  else
    HARDEN_NOTES+=("Apache: mod_headers is not loaded, so the security headers will not be sent. On RHEL/Rocky/Alma enable the line 'LoadModule headers_module modules/mod_headers.so' in /etc/httpd/conf.modules.d/00-base.conf, then restart httpd.")
  fi
  HARDEN_NOTES+=("Apache: ServerTokens is not changed - Apache only allows it server-wide, and only the Faveo site is hardened.")
  APACHE_NEW="$(mktemp)"
  # Remove any earlier faveo-hardening block (also the old top-of-file one),
  # turn off directory listing, and add the block before each </VirtualHost>.
  strip_old_block "$APACHE_SITE_FILE" | sed -E "$OPTIONS_SED" \
    | FAVEO_BLOCK="$(apache_vhost_block)" awk '/^[[:space:]]*<\/VirtualHost>/{print ENVIRON["FAVEO_BLOCK"]} {print}' \
    > "$APACHE_NEW"
}

# ----- nginx (faveo.conf) -----
plan_nginx() {
  if (( DETAILS_CONFIRMED == 1 )); then
    NGINX_SITE_FILE="$NGINX_PICK"      # confirmed at the start (empty = none given -> skipped)
    [[ -n "$NGINX_SITE_FILE" ]] && step "Faveo nginx config (confirmed at the start): ${NGINX_SITE_FILE}"
  elif NGINX_SITE_FILE="$(find_site_file "$(nginx_loaded_files)" nginx)"; [[ -n "$NGINX_SITE_FILE" ]]; then
    NGINX_SITE_FILE="$(confirm_site_file nginx "$NGINX_SITE_FILE" /etc/nginx/sites-available/faveo.conf)"
  else
    NGINX_SITE_FILE="$(ask_site_file nginx /etc/nginx/sites-available/faveo.conf)"
  fi
  if [[ -z "$NGINX_SITE_FILE" || ! -f "$NGINX_SITE_FILE" ]]; then
    HARDEN_NOTES+=("nginx: Faveo site config not found - nginx hardening skipped.")
    NGINX_SITE_FILE=""
    return 0
  fi
  local body
  body="$(strip_old_block "$NGINX_SITE_FILE" | sed 's/#.*//')"
  if ! grep -Eq '^[[:space:]]*server[[:space:]]*\{' <<<"$body"; then
    HARDEN_NOTES+=("nginx: no 'server {' line found in ${NGINX_SITE_FILE} - nginx hardening skipped.")
    NGINX_SITE_FILE=""
    return 0
  fi

  # Lines from the Faveo doc. A directive already in the file is not added
  # again (nginx refuses duplicate directives) - your value is kept.
  local lines=() 
  nx() {
    if grep -Eq "^[[:space:]]*$1([[:space:]]|;)" <<<"$body"; then
      HARDEN_NOTES+=("nginx: '${1//\[\[:space:\]\]+/ }' is already in ${NGINX_SITE_FILE} - kept your value.")
    else
      lines+=("    $2")
    fi
  }
  nx 'server_tokens'        'server_tokens off;'
  nx 'etag'                 'etag off;'
  nx 'client_max_body_size' 'client_max_body_size 100M;'
  if grep -q 'request_method' <<<"$body"; then
    HARDEN_NOTES+=("nginx: a request_method rule is already in ${NGINX_SITE_FILE} - kept yours.")
  else
    lines+=('    if ($request_method !~ ^(GET|POST|HEAD|PUT|PATCH|DELETE|OPTIONS)$ ) { return 444; }')
  fi
  nx 'add_header[[:space:]]+X-Frame-Options'           'add_header X-Frame-Options "SAMEORIGIN";'
  nx 'add_header[[:space:]]+X-XSS-Protection'          'add_header X-XSS-Protection "1; mode=block";'
  nx 'add_header[[:space:]]+Referrer-Policy'           'add_header Referrer-Policy "strict-origin";'
  nx 'add_header[[:space:]]+Permissions-Policy'        'add_header Permissions-Policy "geolocation=(), microphone=(), camera=()";'
  nx 'add_header[[:space:]]+Strict-Transport-Security' 'add_header Strict-Transport-Security "max-age=31536000; includeSubDomains";'

  if grep -Eq '^[[:space:]]*add_header[[:space:]]' <<<"$body"; then
    HARDEN_NOTES+=("nginx: some location blocks in ${NGINX_SITE_FILE} have their own add_header lines - nginx does not apply the server-level security headers inside those blocks.")
  fi

  # Insert the block right after every "server {" line.
  NGINX_NEW="$(mktemp)"
  if (( ${#lines[@]} > 0 )); then
    FAVEO_BLOCK="$(printf '    %s\n' "$MARK_BEGIN"; printf '%s\n' "${lines[@]}"; printf '    %s' "$MARK_END")" \
      awk '{print} /^[[:space:]]*server[[:space:]]*\{/{print ENVIRON["FAVEO_BLOCK"]}' \
      <(strip_old_block "$NGINX_SITE_FILE") > "$NGINX_NEW"
  else
    strip_old_block "$NGINX_SITE_FILE" > "$NGINX_NEW"
  fi
}

# Same content? (cksum is in coreutils - always installed; cmp/diff may not be)
files_same() { [[ "$(cksum < "$1")" == "$(cksum < "$2")" ]]; }

# Show the change list for one file: "- removed" / "+ added" with line numbers.
show_changes() {
  local old="$1" new="$2"
  if files_same "$old" "$new"; then
    step "No changes needed - this file is already hardened."
    return 0
  fi
  step "Changes (- removed, + added):"
  if command -v diff >/dev/null 2>&1; then
    { diff -U0 "$old" "$new" || true; } | awk '
      /^(---|\+\+\+) /{next}
      /^@@/{
        split($2,o,","); sub(/^-/,"",o[1]); split($3,n,","); sub(/^\+/,"",n[1])
        line = (n[2] == "0") ? o[1] : n[1]; if (line < 1) line = 1
        printf "      at line %s:\n", line; next }
      {print "        " $0}'
  else
    # No diff installed: list removed old block, changed Options lines, added block.
    awk -v b="$MARK_BEGIN" -v e="$MARK_END" 'index($0,b){on=1} on{print "        -" $0} index($0,e){on=0}' "$old"
    { grep -E '^[[:space:]]*Options.*[[:space:]]\+?Indexes([[:space:]]|$)' "$old" || true; } | while IFS= read -r l; do
      echo "        -${l}"
      echo "        +$(sed -E "$OPTIONS_SED" <<<"$l")"
    done
    awk -v b="$MARK_BEGIN" -v e="$MARK_END" 'index($0,b){on=1} on{print "        +" $0} index($0,e){on=0; exit}' "$new"
  fi
}

file_changes() { [[ -n "$1" && -n "$2" ]] && ! files_same "$1" "$2"; }

preview_hardening() {
  local n
  if [[ -z "$APACHE_SITE_FILE" && -z "$NGINX_SITE_FILE" ]]; then
    for n in ${HARDEN_NOTES[@]+"${HARDEN_NOTES[@]}"}; do
      echo -e "${YELLOW}${BOLD}[NOTE] ${n}${RESET}"
    done
    return 0
  fi
  echo -e "${YELLOW}${BOLD}Please review the changes below before confirming:${RESET}"
  echo
  if [[ -n "$APACHE_SITE_FILE" ]]; then
    step "Apache - file to edit: ${APACHE_SITE_FILE}"
    show_changes "$APACHE_SITE_FILE" "$APACHE_NEW"
    echo
  fi
  if [[ -n "$NGINX_SITE_FILE" ]]; then
    step "nginx - file to edit: ${NGINX_SITE_FILE}"
    show_changes "$NGINX_SITE_FILE" "$NGINX_NEW"
    echo
  fi
  if (( ENABLE_HEADERS == 1 )); then
    step "Apache module to enable: headers (a2enmod headers) - needed for the security headers"
  fi
  step "No other files are changed."
  local bf
  for bf in "$APACHE_SITE_FILE" "$NGINX_SITE_FILE"; do
    [[ -n "$bf" ]] && step "Backup before changes : ${bf}.bak-${BACKUP_STAMP}"
  done
  local svcs=() ws
  [[ "$PHP_MODE" == "php-fpm" ]] && svcs+=("$PHP_SERVICE")
  for ws in "${WEB_SERVERS[@]}"; do
    case "$ws" in nginx) svcs+=(nginx) ;; apache) svcs+=("$APACHE_SERVICE") ;; esac
  done
  step "Services to restart   : ${svcs[*]}"
  for n in ${HARDEN_NOTES[@]+"${HARDEN_NOTES[@]}"}; do
    echo -e "${YELLOW}${BOLD}[NOTE] ${n}${RESET}"
  done
  echo
}

# Backup next to the original, e.g. faveo-ssl.conf.bak-20261117-183000
# (the name does not end in .conf, so Apache/nginx never load it).
backup_file() {
  cp -a "$1" "${1}.bak-${BACKUP_STAMP}"
  step "Backup: ${1}.bak-${BACKUP_STAMP}"
}

# Write new content into the existing file (keeps owner and permissions).
apply_file() {
  backup_file "$1"
  cat "$2" > "$1"
  EDITED_FILES+=("$1")
  step "Updated ${1}"
}

rollback_changes() {
  echo -e "${YELLOW}${BOLD}[WARNING] Restoring the original config from the backup...${RESET}"
  local f
  for f in ${EDITED_FILES[@]+"${EDITED_FILES[@]}"}; do
    cat "${f}.bak-${BACKUP_STAMP}" > "$f"
    step "Restored ${f}"
  done
  EDITED_FILES=()   # nothing is changed any more - summary must not say "Edited"
  if (( HEADERS_ENABLED_BY_SCRIPT == 1 )); then
    a2dismod -q -f headers >/dev/null 2>&1 || true
    HEADERS_ENABLED_BY_SCRIPT=0
    step "Disabled mod_headers again (a2dismod headers)"
  fi
}

# configtest says "Invalid command 'X'" when a directive's module is off.
# Map the directive to the Apache module that provides it.
apache_module_for() {
  case "$1" in
    Header|RequestHeader)                                   echo headers ;;
    RewriteEngine|RewriteRule|RewriteCond|RewriteBase)      echo rewrite ;;
    SSLEngine|SSLCertificateFile|SSLCertificateKeyFile|SSLProtocol|SSLCipherSuite|SSLHonorCipherOrder) echo ssl ;;
    ExpiresActive|ExpiresByType|ExpiresDefault)             echo expires ;;
    *) return 1 ;;
  esac
}

# The existing Apache config fails only because a module is not enabled
# (e.g. a copied faveo-ssl.conf uses "Header" but mod_headers is off):
# ask, enable the module (a2enmod), test again, then restart Apache.
# If the config is still broken, the enabled modules are disabled again.
fix_missing_apache_modules() {
  local out="$1" cmd mod rc tries=0 enabled=()
  command -v a2enmod >/dev/null 2>&1 || return 1
  while (( tries < 5 )); do
    tries=$((tries + 1))
    cmd="$(printf '%s\n' "$out" | sed -n "s/.*Invalid command '\([^']*\)'.*/\1/p" | head -1)"
    [[ -n "$cmd" ]] || break
    mod="$(apache_module_for "$cmd")" || break
    [[ -e "/etc/apache2/mods-enabled/${mod}.load" ]] && break   # already on - the error is something else
    echo -e "${YELLOW}${BOLD}[WARNING] Your Apache config uses '${cmd}', but mod_${mod} is not enabled - that is why the config test fails.${RESET}"
    if (( YES_FLAG != 1 )); then
      has_tty || break
      ask_yes_no "Enable mod_${mod} now (a2enmod ${mod}) to fix it?" || break
    fi
    a2enmod -q "$mod" >/dev/null 2>&1 || break
    enabled+=("$mod")
    step "Enabled mod_${mod} (a2enmod ${mod})"
    rc=0; out="$(apache_ctl -t 2>&1)" || rc=$?
    if (( rc == 0 )); then
      PRECHECK_MODULES+=("${enabled[@]}")
      step "Apache config test is OK now."
      if service_restart "$APACHE_SERVICE" && service_running "$APACHE_SERVICE"; then
        step "Apache is running again."
        APACHE_STOPPED=0
      else
        echo -e "${YELLOW}${BOLD}[WARNING] Apache config is OK, but ${APACHE_SERVICE} did not start - check: systemctl status ${APACHE_SERVICE}${RESET}"
      fi
      return 0
    fi
  done
  for mod in ${enabled[@]+"${enabled[@]}"}; do
    a2dismod -q -f "$mod" >/dev/null 2>&1 || true
    step "Disabled mod_${mod} again (the config still has another error)"
  done
  return 1
}

# Before touching anything: is the CURRENT web server config valid?
# If it is already broken, hardening is skipped (nothing is changed) and the
# error is shown, so it is clear the problem was there before the script.
precheck_configs() {
  local ws out rc
  PRECHECK_FAILED=""
  for ws in "${WEB_SERVERS[@]}"; do
    rc=0
    case "$ws" in
      apache) step "Checking the current Apache config (configtest)..."; out="$(apache_ctl -t 2>&1)" || rc=$?
              if (( rc != 0 )) && fix_missing_apache_modules "$out"; then
                rc=0
              elif (( rc != 0 )); then
                out="$(apache_ctl -t 2>&1)" || true    # show the current error
              fi ;;
      nginx)  step "Checking the current nginx config (nginx -t)...";    out="$(nginx -t 2>&1)" || rc=$? ;;
    esac
    if (( rc != 0 )); then
      echo -e "${YELLOW}${BOLD}[WARNING] Your ${ws} config already has an error (before any change by this script):${RESET}"
      printf '%s\n' "$out" | grep -v '^$' | sed 's/^/    /'
      PRECHECK_FAILED+="${ws} "
    else
      step "Current ${ws} config is OK."
    fi
  done
  [[ -z "$PRECHECK_FAILED" ]]
}

test_configs() {
  if [[ " ${EDITED_FILES[*]:-} " == *" ${APACHE_SITE_FILE:-none} "* ]] || (( HEADERS_ENABLED_BY_SCRIPT == 1 )); then
    step "Testing Apache config (configtest)"
    apache_ctl -t || return 1
  fi
  if [[ " ${EDITED_FILES[*]:-} " == *" ${NGINX_SITE_FILE:-none} "* ]]; then
    step "Testing nginx config (nginx -t)"
    nginx -t || return 1
  fi
}

restart_services() {
  local ws svc
  if [[ "$PHP_MODE" == "php-fpm" ]]; then
    service_restart "$PHP_SERVICE" || return 1
  fi
  for ws in "${WEB_SERVERS[@]}"; do
    case "$ws" in nginx) svc=nginx ;; apache) svc="$APACHE_SERVICE" ;; esac
    service_restart "$svc" || return 1
    service_running "$svc" || return 1
  done
}

run_hardening() {
  if (( ENABLE_HEADERS == 1 )); then
    if a2enmod -q headers >/dev/null 2>&1; then
      HEADERS_ENABLED_BY_SCRIPT=1
      step "Enabled Apache mod_headers (a2enmod headers)"
    else
      echo -e "${YELLOW}${BOLD}[WARNING] Could not enable mod_headers (a2enmod headers) - the security headers will not be sent.${RESET}"
      HARDEN_NOTES+=("Apache: enabling mod_headers failed - run: a2enmod headers && systemctl restart apache2")
    fi
  fi
  if file_changes "$APACHE_SITE_FILE" "$APACHE_NEW"; then apply_file "$APACHE_SITE_FILE" "$APACHE_NEW"; fi
  if file_changes "$NGINX_SITE_FILE"  "$NGINX_NEW";  then apply_file "$NGINX_SITE_FILE"  "$NGINX_NEW";  fi
  echo
  if ! test_configs; then
    rollback_changes
    HARDEN_STATUS="FAILED - config test failed, original config restored (nothing restarted)"
    return 0
  fi
  echo
  if ! restart_services; then
    rollback_changes
    restart_services || true
    HARDEN_STATUS="FAILED - restart failed, original config restored and services restarted"
    return 0
  fi
  HARDEN_STATUS="applied - config tested and services restarted"
}

ask_hardening() {
  (( YES_FLAG == 1 )) && return 0
  if ! has_tty; then
    echo -e "${YELLOW}${BOLD}No terminal to ask for confirmation. Re-run with -y to apply hardening without asking.${RESET}"
    return 2
  fi
  ask_yes_no "Do you want to apply server hardening now? (file is backed up first; PHP and web server will restart)"
}

step3_hardening() {
  if [[ $BANNER_ONLY -eq 1 ]]; then
    HARDEN_STATUS="skipped (--banner-only)"
    return 0
  fi
  if [[ $EUID -ne 0 ]]; then
    echo -e "${YELLOW}${BOLD}[WARNING] Hardening needs root. Re-run with sudo.${RESET}"
    HARDEN_STATUS="skipped (not running as root)"
    return 0
  fi

  if (( DETAILS_DONE == 0 )); then
    detect_web_server
    detect_php
  fi
  if (( ${#WEB_SERVERS[@]} == 0 )); then
    step "Running web server: none found"
  elif (( APACHE_STOPPED == 1 )); then
    echo -e "${YELLOW}${BOLD}[WARNING] Apache (${APACHE_SERVICE}) is installed but NOT running - checking its config.${RESET}"
  elif (( NGINX_STOPPED == 1 )); then
    echo -e "${YELLOW}${BOLD}[WARNING] nginx is installed but NOT running - checking its config.${RESET}"
  else
    step "Running web server: ${WEB_SERVERS[*]}"
  fi
  if [[ -n "$PHP_MODE" ]]; then
    step "Running PHP: ${PHP_VERSION} (${PHP_MODE}${PHP_SERVICE:+, service ${PHP_SERVICE}})"
  else
    step "Running PHP: none found"
  fi
  echo

  if (( ${#WEB_SERVERS[@]} == 0 )); then
    echo -e "${YELLOW}${BOLD}[WARNING] No running nginx or Apache found - hardening skipped.${RESET}"
    HARDEN_STATUS="skipped (no running web server)"
    return 0
  fi

  if ! precheck_configs; then
    echo
    echo -e "${YELLOW}${BOLD}[WARNING] Hardening skipped - nothing was changed. Fix the error above first (do not restart the web server until it is fixed), then run this script again.${RESET}"
    HARDEN_STATUS="skipped - existing ${PRECHECK_FAILED% } config has an error (fix it first, nothing changed)"
    HARDEN_NOTES+=("Your ${PRECHECK_FAILED% } config already has an error. A restart or reboot will fail until it is fixed. Check with: apache2ctl -t (Apache) / nginx -t (nginx).")
    return 0
  fi
  echo

  [[ -n "$APACHE_SERVICE" ]] && plan_apache
  [[ " ${WEB_SERVERS[*]} " == *" nginx "* ]] && plan_nginx
  preview_hardening

  if ! file_changes "$APACHE_SITE_FILE" "$APACHE_NEW" && ! file_changes "$NGINX_SITE_FILE" "$NGINX_NEW" \
     && (( ENABLE_HEADERS == 0 )); then
    if [[ -z "$APACHE_SITE_FILE" && -z "$NGINX_SITE_FILE" ]]; then
      HARDEN_STATUS="skipped - Faveo site config not found"
    else
      HARDEN_STATUS="nothing to change - already hardened, nothing restarted"
    fi
    return 0
  fi

  local rc=0
  ask_hardening || rc=$?
  echo
  case $rc in
    0) run_hardening ;;
    2) HARDEN_STATUS="skipped (no terminal - use -y)" ;;
    *) HARDEN_STATUS="skipped (you answered no)" ;;
  esac
}

print_hardening_summary() {
  local web="none" php="none" n f
  (( ${#WEB_SERVERS[@]} > 0 )) && web="${WEB_SERVERS[*]}"
  [[ -n "$PHP_MODE" ]] && php="${PHP_VERSION} (${PHP_MODE})"
  step "Web server : ${web}"
  step "PHP        : ${php}"
  if [[ "$HARDEN_STATUS" == FAILED* || -n "$PRECHECK_FAILED" ]]; then
    echo -e "${YELLOW}${BOLD}[WARNING] Hardening : ${HARDEN_STATUS}${RESET}"
  else
    step "Hardening  : ${HARDEN_STATUS}"
  fi
  for f in ${PRECHECK_MODULES[@]+"${PRECHECK_MODULES[@]}"}; do
    step "Fixed      : enabled Apache mod_${f} - your config needed it (undo: a2dismod ${f})"
  done
  for f in ${EDITED_FILES[@]+"${EDITED_FILES[@]}"}; do
    step "Edited     : ${f}"
    step "Backup     : ${f}.bak-${BACKUP_STAMP}"
    step "Restore    : cp ${f}.bak-${BACKUP_STAMP} ${f}   (then restart the web server)"
  done
  if (( HEADERS_ENABLED_BY_SCRIPT == 1 )); then
    step "Enabled    : Apache mod_headers (undo: a2dismod headers, then restart Apache)"
  fi
  if (( APACHE_STOPPED == 1 )) && ! service_running "$APACHE_SERVICE"; then
    echo -e "${YELLOW}${BOLD}[WARNING] Apache (${APACHE_SERVICE}) is NOT running - your site is down. Check: ${APACHE_SERVICE/apache2/apache2ctl} -t ; systemctl status ${APACHE_SERVICE}${RESET}"
  fi
  if (( NGINX_STOPPED == 1 )) && ! service_running nginx; then
    echo -e "${YELLOW}${BOLD}[WARNING] nginx is NOT running - your site is down. Check: nginx -t ; systemctl status nginx${RESET}"
  fi
  for n in ${HARDEN_NOTES[@]+"${HARDEN_NOTES[@]}"}; do
    echo -e "${YELLOW}${BOLD}[NOTE] ${n}${RESET}"
  done
}

# =====================================================================
# Step 4: Faveo health check (all checks)
# Based on the Faveo "basic_troubleshoot.sh" v2.0 (Faveo Helpdesk).
# Runs in a subshell with "set +euo pipefail", so it never stops the main
# script. Output is shown on screen and written to HC_LOG; the full log is
# added to the summary file. Important problems are written to HC_ISSUES
# and listed in the summary.
# Questions use defaults with -y or without a terminal.
# =====================================================================
HC_STATUS="skipped"
HC_LOG=""
HC_ISSUES=""

hc_issue() { [[ -n "${HC_ISSUES:-}" ]] && printf '%s\n' "$1" >> "$HC_ISSUES"; return 0; }

# hc_read <var> <prompt> <default>
hc_read() {
    local __var="$1" __prompt="$2" __def="$3" __ans=""
    if (( YES_FLAG == 1 )) || ! has_tty; then
        echo -e "${__prompt}${__def:-<empty>} (default used)" | tee -a "$LOG_FILE"
    else
        read -r -p "$(echo -e "${__prompt}")" __ans </dev/tty || __ans=""
        echo "${__prompt}${__ans:-<Enter>}" | sed 's/\x1b\[[0-9;]*m//g' >> "$LOG_FILE"
    fi
    printf -v "$__var" '%s' "${__ans:-$__def}"
}

# ensure_installed <binary> [debian_pkg] [rhel_pkg]
ensure_installed() {
    local bin="$1" deb_pkg="${2:-$1}" rhel_pkg="${3:-$1}"
    command -v "$bin" &>/dev/null && return 0
    echo -e "${CYAN}$bin not found, attempting install...${RESET}"
    case "$ID" in
        ubuntu|debian)
            apt-get -o DPkg::Lock::Timeout=300 update -qq && \
            DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 install -y "$deb_pkg" >/dev/null 2>&1 ;;
        rhel|centos|rocky|almalinux|fedora|ol)
            yum install -y "$rhel_pkg" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
    command -v "$bin" &>/dev/null
}

# ---------------- Table helpers ----------------
tbl_cell() {
    local text="$1" width="$2" color="${3:-}"
    if (( ${#text} > width )); then
        if (( width > 3 )); then text="${text:0:width-3}..."; else text="${text:0:width}"; fi
    fi
    if [[ -n "$color" ]]; then printf '%b%-*s%b' "$color" "$width" "$text" "$RESET"
    else printf '%-*s' "$width" "$text"; fi
}

tbl_head() {
    local line="" sep="" spec w h
    for spec in "$@"; do
        w="${spec%%:*}"; h="${spec#*:}"
        line+="$(printf '%-*s' "$w" "$h") | "
        sep+="$(printf '%*s' "$w" '' | tr ' ' '-')-+-"
    done
    printf '%b%s%b\n' "$CYAN" "${line% | }" "$RESET" | tee -a "$LOG_FILE"
    printf '%s\n' "${sep%-+-}" | tee -a "$LOG_FILE"
}

tbl_row() {
    local line=""
    while (( $# >= 3 )); do
        line+="$(tbl_cell "$1" "$2" "$3") | "
        shift 3
    done
    printf '%s\n' "${line% | }" | tee -a "$LOG_FILE"
}

usage_color() {
    local pct="$1"
    if [[ ! "$pct" =~ ^[0-9]+$ ]]; then printf '%s' ""
    elif (( pct >= 90 )); then printf '%s' "$RED"
    elif (( pct >= 75 )); then printf '%s' "$YELLOW"
    else printf '%s' "$GREEN"; fi
}

detect_php_version() {
    PHP_VERSION=""; PHP_FPM_SERVICE=""; PHP_INI_FILES=(); PHP_FPM_CONF_FILES=()
    if command -v php &>/dev/null; then
        PHP_VERSION=$(php -v 2>/dev/null | head -n1 | grep -oE 'PHP [0-9]+\.[0-9]+' | awk '{print $2}')
    fi
    if [[ -z "$PHP_VERSION" ]]; then
        case "$ID" in
            ubuntu|debian)
                for d in /etc/php/*/; do
                    v=$(basename "$d")
                    [[ "$v" =~ ^[0-9]+\.[0-9]+$ ]] || continue
                    if [[ -z "$PHP_VERSION" ]] || [[ "$(printf '%s\n%s\n' "$PHP_VERSION" "$v" | sort -V | tail -n1)" == "$v" ]]; then
                        PHP_VERSION="$v"
                    fi
                done ;;
            rhel|centos|rocky|almalinux|fedora|ol)
                PHP_VERSION=$(rpm -qa 2>/dev/null | grep -oE '^php-[0-9]+\.[0-9]+' | grep -oE '[0-9]+\.[0-9]+' | sort -V | tail -n1) ;;
        esac
    fi
    if [[ -z "$PHP_VERSION" ]]; then
        echo -e "${YELLOW}Could not detect an installed PHP version. PHP-specific checks will be limited.${RESET}" | tee -a "$LOG_FILE"
        hc_issue "PHP: no installed PHP version found."
        return 1
    fi
    echo -e "${GREEN}Detected PHP version: $PHP_VERSION${RESET}" | tee -a "$LOG_FILE"
    case "$ID" in
        ubuntu|debian)
            PHP_FPM_SERVICE="php${PHP_VERSION}-fpm"
            PHP_INI_FILES=("/etc/php/${PHP_VERSION}/fpm/php.ini" "/etc/php/${PHP_VERSION}/apache2/php.ini" "/etc/php/${PHP_VERSION}/cli/php.ini")
            PHP_FPM_CONF_FILES=("/etc/php/${PHP_VERSION}/fpm/php.ini")
            [[ -d "/etc/php/${PHP_VERSION}/fpm/pool.d" ]] && PHP_FPM_CONF_FILES+=(/etc/php/${PHP_VERSION}/fpm/pool.d/*.conf) ;;
        rhel|centos|rocky|almalinux|fedora|ol)
            if systemctl list-unit-files 2>/dev/null | awk '{print $1}' | grep -qx "php-fpm.service"; then
                PHP_FPM_SERVICE="php-fpm"
            else
                PHP_FPM_SERVICE="php${PHP_VERSION//./}-php-fpm"
            fi
            PHP_INI_FILES=("/etc/php.ini")
            PHP_FPM_CONF_FILES=("/etc/php.ini")
            [[ -d /etc/php-fpm.d ]] && PHP_FPM_CONF_FILES+=(/etc/php-fpm.d/*.conf) ;;
        *)
            PHP_FPM_SERVICE="php-fpm"; PHP_INI_FILES=("/etc/php.ini") ;;
    esac
    local existing=() f
    for f in "${PHP_INI_FILES[@]}"; do [[ -f "$f" ]] && existing+=("$f"); done
    PHP_INI_FILES=("${existing[@]}")
}

print_header() {
    echo -e "${CYAN}Welcome to $(hostname)\nDate: $(date)${RESET}" | tee -a "$LOG_FILE"
    echo "--------------------------------------------------" | tee -a "$LOG_FILE"
}

# Domain for the SSL check (from APP_URL in .env, or entered).
validate_domain() {
    APP_URL=$(grep APP_URL "$FAVEO_ROOT/.env" 2>/dev/null | cut -d '=' -f2 | tr -d '[:space:]')
    CLEAN_DOMAIN=$(echo "$APP_URL" | sed -E 's@^https?://@@; s@/*$@@')
    echo -e "${YELLOW}Faveo APP_URL from .env: ${RESET}$CLEAN_DOMAIN" | tee -a "$LOG_FILE"
    hc_read USER_DOMAIN "Enter domain for SSL check (leave empty to use APP_URL): " ""
    if [[ -z "$USER_DOMAIN" ]]; then
        DOMAIN="$CLEAN_DOMAIN"
        echo -e "${GREEN}No domain entered. Using APP_URL domain: $DOMAIN${RESET}" | tee -a "$LOG_FILE"
    else
        DOMAIN="$USER_DOMAIN"
        if [[ "$DOMAIN" != "$CLEAN_DOMAIN" ]]; then
            echo -e "${YELLOW}WARNING: Entered domain ($DOMAIN) does NOT match APP_URL ($CLEAN_DOMAIN).${RESET}" | tee -a "$LOG_FILE"
            hc_issue "Domain entered for the SSL check ($DOMAIN) does not match APP_URL ($CLEAN_DOMAIN)."
        else
            echo -e "${GREEN}Domain matches APP_URL in .env${RESET}" | tee -a "$LOG_FILE"
        fi
    fi
}

get_system_info() {
    echo -e "${YELLOW}System Info:${RESET}" | tee -a "$LOG_FILE"
    DISTRO=$(lsb_release -ds 2>/dev/null || awk -F= '/^PRETTY_NAME/{print $2}' /etc/os-release | tr -d '"')
    MEM_INFO=$(free -h | awk '/^Mem:/ {print $3 " used / " $2 " total (available: " $7 ")"}')
    SWAP_INFO=$(free -h | awk '/^Swap:/ {print $3 " used / " $2 " total"}')
    MEM_PCT=$(free -m | awk '/^Mem:/ {printf "%d", ($3/$2)*100}')
    tbl_head "20:Parameter" "62:Value"
    tbl_row "Hostname"     20 "" "$(hostname)"                        62 ""
    tbl_row "Distro"       20 "" "$DISTRO"                            62 ""
    tbl_row "Kernel"       20 "" "$(uname -r)"                        62 ""
    tbl_row "Architecture" 20 "" "$(uname -m)"                        62 ""
    tbl_row "Uptime"       20 "" "$(uptime -p)"                       62 ""
    tbl_row "Load Avg"     20 "" "$(cut -d ' ' -f1-3 /proc/loadavg)"  62 ""
    tbl_row "vCPU Cores"   20 "" "$(nproc)"                           62 ""
    tbl_row "Memory"       20 "$(usage_color "$MEM_PCT")" "$MEM_INFO" 62 "$(usage_color "$MEM_PCT")"
    tbl_row "Swap"         20 "" "${SWAP_INFO:-Not configured}"       62 ""
    echo | tee -a "$LOG_FILE"
    echo -e "${CYAN}Disk Usage (All Mounted Partitions):${RESET}" | tee -a "$LOG_FILE"
    tbl_head "28:Filesystem" "8:Size" "8:Used" "8:Avail" "6:Use%" "24:Mounted On"
    df -h --output=source,size,used,avail,pcent,target 2>/dev/null | tail -n +2 | \
    while read -r src size used avail pcent target; do
        pct="${pcent%\%}"
        tbl_row "$src" 28 "" "$size" 8 "" "$used" 8 "" "$avail" 8 "" "$pcent" 6 "$(usage_color "$pct")" "$target" 24 ""
    done
    echo | tee -a "$LOG_FILE"
}

get_service_status() {
    case "$ID" in
        ubuntu|debian)
            SERVICES=(apache2 mysql mariadb redis-server supervisor cron nginx meilisearch node npm csf) ;;
        rhel|centos|rocky|almalinux|fedora|ol)
            SERVICES=(httpd mysqld mariadb redis supervisord crond nginx meilisearch node npm csf) ;;
        *) SERVICES=() ;;
    esac
    [[ -n "$PHP_FPM_SERVICE" ]] && SERVICES+=("$PHP_FPM_SERVICE")
    CLI_TOOLS=(node npm csf)
    INSTALLED_SERVICES=(); MISSING_SERVICES=()
    local units svc
    units=$(systemctl list-unit-files 2>/dev/null | awk '{print $1}')
    for svc in "${SERVICES[@]}"; do
        if [[ " ${CLI_TOOLS[*]} " == *" $svc "* ]]; then
            if command -v "$svc" >/dev/null 2>&1; then INSTALLED_SERVICES+=("$svc"); else MISSING_SERVICES+=("$svc"); fi
        elif grep -qx "${svc}.service" <<<"$units"; then
            INSTALLED_SERVICES+=("$svc")
        else
            MISSING_SERVICES+=("$svc")
        fi
    done

    echo -e "${YELLOW}Service Status:${RESET}" | tee -a "$LOG_FILE"
    if [[ ${#INSTALLED_SERVICES[@]} -eq 0 ]]; then
        echo -e "${RED}No known Faveo-related services were detected on this system.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    tbl_head "18:Service" "12:Status" "26:Active Since" "40:Version"
    for svc in "${INSTALLED_SERVICES[@]}"; do
        ver="Not available"
        case "$svc" in
            node) ver=$(node -v 2>/dev/null) ;;
            npm)  ver=$(npm -v 2>/dev/null) ;;
            csf)  ver=$(csf -v 2>/dev/null | head -n1) ;;
            *php*fpm*)
                if [[ -n "$PHP_VERSION" ]] && command -v php >/dev/null 2>&1; then
                    ver="$(php -v 2>/dev/null | head -n1 | cut -d'(' -f1 | xargs) (detected: $PHP_VERSION)"
                fi ;;
            redis|redis-server) command -v redis-server >/dev/null && ver=$(redis-server --version | awk '{print $1" "$2" "$3}') ;;
            mysql|mysqld|mariadb) command -v mysql >/dev/null && ver=$(mysql --version | sed 's/^mysql *//; s/, for .*//') ;;
            nginx) command -v nginx >/dev/null && ver=$(nginx -v 2>&1 | sed 's/nginx version: //') ;;
            apache2|httpd)
                command -v apache2 >/dev/null && ver=$(apache2 -v 2>/dev/null | awk -F': ' '/Server version/ {print $2}')
                command -v httpd >/dev/null && ver=$(httpd -v 2>/dev/null | awk -F': ' '/Server version/ {print $2}') ;;
            meilisearch) command -v meilisearch >/dev/null && ver=$(meilisearch --version) ;;
        esac
        if [[ " ${CLI_TOOLS[*]} " == *" $svc "* ]]; then
            tbl_row "$svc" 18 "" "installed" 12 "$GREEN" "-" 26 "" "${ver:-Not available}" 40 ""
        else
            status=$(systemctl is-active "$svc" 2>/dev/null)
            since=$(systemctl show "$svc" -p ActiveEnterTimestamp --value 2>/dev/null)
            if [[ "$status" == "active" ]]; then color="$GREEN"
            elif [[ "$status" == "activating" || "$status" == "reloading" ]]; then color="$YELLOW"
            else color="$RED"; fi
            if [[ "$status" == "failed" ]]; then
                hc_issue "Service ${svc} has FAILED (systemctl status ${svc})."
            elif [[ "$status" != "active" ]]; then
                case "$svc" in
                    mysql|mysqld|mariadb)
                        hc_issue "Service ${svc} is ${status:-not running} - Faveo needs its database (ignore if the database runs on another server)." ;;
                    *php*fpm*|redis|redis-server|supervisor|supervisord|cron|crond)
                        hc_issue "Service ${svc} is ${status:-not running} - Faveo needs it." ;;
                esac
            fi
            tbl_row "$svc" 18 "" "${status:-unknown}" 12 "$color" "${since:--}" 26 "" "${ver:-Not available}" 40 ""
        fi
    done
    if [[ ${#MISSING_SERVICES[@]} -gt 0 ]]; then
        echo | tee -a "$LOG_FILE"
        echo -e "${CYAN}Not installed / not detected on this host:${RESET}" | tee -a "$LOG_FILE"
        tbl_head "18:Service" "12:Status"
        for svc in "${MISSING_SERVICES[@]}"; do tbl_row "$svc" 18 "" "not found" 12 "$YELLOW"; done
    fi
    echo | tee -a "$LOG_FILE"
}

check_faveo_info() {
    echo -e "${YELLOW}Faveo Application Info:${RESET}" | tee -a "$LOG_FILE"
    ENV_FILE="$FAVEO_ROOT/.env"
    CONFIG_FILE="$FAVEO_ROOT/storage/faveoconfig.ini"
    APP_URL=$(grep APP_URL "$ENV_FILE" 2>/dev/null | head -n1 | cut -d '=' -f2 | tr -d '[:space:]')
    PLAN=$(grep APP_NAME "$CONFIG_FILE" 2>/dev/null | head -n1 | cut -d '=' -f2 | tr -d '[:space:]')
    VERSION=$(grep APP_VERSION "$CONFIG_FILE" 2>/dev/null | head -n1 | cut -d '=' -f2 | tr -d '[:space:]')
    DB_NAME=$(grep -E '^DB_DATABASE=' "$ENV_FILE" 2>/dev/null | head -n1 | cut -d '=' -f2- | tr -d '"' | tr -d "'")
    APP_ENV=$(grep -E '^APP_ENV=' "$ENV_FILE" 2>/dev/null | head -n1 | cut -d '=' -f2 | tr -d '[:space:]')
    APP_DEBUG=$(grep -E '^APP_DEBUG=' "$ENV_FILE" 2>/dev/null | head -n1 | cut -d '=' -f2 | tr -d '[:space:]')
    OWNER=$(stat -c "%U:%G" "$FAVEO_ROOT" 2>/dev/null)
    tbl_head "22:Parameter" "12:Status" "56:Value"
    if [[ -d "$FAVEO_ROOT" ]]; then tbl_row "Faveo Root" 22 "" "Found" 12 "$GREEN" "$FAVEO_ROOT" 56 ""
    else tbl_row "Faveo Root" 22 "" "Missing" 12 "$RED" "$FAVEO_ROOT" 56 ""; hc_issue "Faveo root folder not found: $FAVEO_ROOT"; fi
    if [[ -f "$ENV_FILE" ]]; then tbl_row ".env File" 22 "" "Found" 12 "$GREEN" "$ENV_FILE" 56 ""
    else tbl_row ".env File" 22 "" "Missing" 12 "$RED" "$ENV_FILE" 56 ""; hc_issue "Faveo .env file not found: $ENV_FILE"; fi
    if [[ -f "$CONFIG_FILE" ]]; then tbl_row "faveoconfig.ini" 22 "" "Found" 12 "$GREEN" "$CONFIG_FILE" 56 ""
    else tbl_row "faveoconfig.ini" 22 "" "Missing" 12 "$RED" "$CONFIG_FILE" 56 ""; fi
    if [[ -n "$APP_URL" ]]; then URL_ST="Found"; URL_C="$GREEN"; else URL_ST="Not set"; URL_C="$RED"; fi
    tbl_row "URL"           22 "" "$URL_ST" 12 "$URL_C" "${APP_URL:--}" 56 ""
    tbl_row "Plan"          22 "" "-" 12 "" "${PLAN:-Not available}"    56 ""
    tbl_row "Version"       22 "" "-" 12 "" "${VERSION:-Not available}" 56 ""
    tbl_row "Database Name" 22 "" "-" 12 "" "${DB_NAME:-Not available}" 56 ""
    tbl_row "APP_ENV"       22 "" "-" 12 "" "${APP_ENV:-Not set}"       56 ""
    if [[ "${APP_DEBUG,,}" == "true" ]]; then
        tbl_row "APP_DEBUG" 22 "" "Warning" 12 "$YELLOW" "true (should be false in production)" 56 "$YELLOW"
        hc_issue "APP_DEBUG=true in .env - set it to false in production."
    else
        tbl_row "APP_DEBUG" 22 "" "OK" 12 "$GREEN" "${APP_DEBUG:-Not set}" 56 ""
    fi
    if [[ "$OWNER" == "www-data:www-data" || "$OWNER" == "apache:apache" || "$OWNER" == "nginx:nginx" ]]; then
        tbl_row "Directory Owner" 22 "" "Correct" 12 "$GREEN" "$OWNER" 56 ""
    else
        tbl_row "Directory Owner" 22 "" "Check" 12 "$RED" "${OWNER:-Unknown}" 56 ""
        [[ -d "$FAVEO_ROOT" ]] && hc_issue "Faveo folder owner is ${OWNER:-unknown} (expected www-data, apache or nginx)."
    fi
    echo | tee -a "$LOG_FILE"
}

check_cron_jobs() {
    echo -e "${YELLOW}Cron Jobs:${RESET}" | tee -a "$LOG_FILE"
    tbl_head "12:User" "10:Artisan" "72:Cron Entry"
    local user found_artisan=0
    for user in www-data apache nginx root; do
        id "$user" &>/dev/null || continue
        CRONS=$(crontab -u "$user" -l 2>/dev/null | grep -vE '^\s*(#|$)')
        if [[ -z "$CRONS" ]]; then
            tbl_row "$user" 12 "" "-" 10 "" "No cron jobs configured" 72 "$YELLOW"
            continue
        fi
        grep -qEi '\bartisan\b' <<<"$CRONS" && found_artisan=1
        while read -r line; do
            [[ -z "$line" ]] && continue
            if echo "$line" | grep -qEi '\bartisan\b'; then tbl_row "$user" 12 "" "Yes" 10 "$GREEN" "$line" 72 ""
            else tbl_row "$user" 12 "" "No" 10 "" "$line" 72 ""; fi
        done <<<"$CRONS"
    done
    (( found_artisan == 0 )) && hc_issue "No Faveo cron job (artisan schedule:run) found."
    echo | tee -a "$LOG_FILE"
    for user in www-data apache nginx root; do
        id "$user" &>/dev/null || continue
        ARTISAN_CRONS=$(crontab -u "$user" -l 2>/dev/null | grep -vE '^\s*(#|$)' | grep -Ei '\bartisan\b')
        [[ -z "$ARTISAN_CRONS" ]] && continue
        echo -e "${CYAN}Last 6 artisan cron executions for $user:${RESET}" | tee -a "$LOG_FILE"
        if [[ -f /var/log/syslog ]]; then
            CRON_LOG=$(grep -iE "CRON.*\($user\).*artisan" /var/log/syslog 2>/dev/null | tail -n 6)
        elif [[ -f /var/log/cron ]]; then
            CRON_LOG=$(grep -iE "CRON.*\($user\).*artisan" /var/log/cron 2>/dev/null | tail -n 6)
        else
            CRON_LOG=""
            echo "Cron log file not found. Cannot determine last run times." | tee -a "$LOG_FILE"
        fi
        if [[ -n "$CRON_LOG" ]]; then
            tbl_head "18:Timestamp" "74:Log Entry"
            echo "$CRON_LOG" | while read -r logline; do
                TS=$(echo "$logline" | awk '{print $1" "$2" "$3}')
                MSG=$(echo "$logline" | cut -d')' -f2- | xargs)
                tbl_row "$TS" 18 "" "${MSG:-$logline}" 74 ""
            done
        fi
        echo | tee -a "$LOG_FILE"
    done
}

check_supervisor_jobs() {
    echo -e "${YELLOW}Supervisor Jobs:${RESET}" | tee -a "$LOG_FILE"
    if ! command -v supervisorctl &>/dev/null; then
        echo -e "${RED}Supervisor not installed on this host.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    SUP_OUT=$(supervisorctl status 2>/dev/null)
    if [[ -z "$SUP_OUT" ]] || echo "$SUP_OUT" | grep -qiE '^error|refused|permission|no such file|^unix://|sock'; then
        echo -e "${RED}Supervisor is installed but not running / not answering.${RESET}" | tee -a "$LOG_FILE"
        [[ -n "$SUP_OUT" ]] && echo "$SUP_OUT" | head -n 2 | tee -a "$LOG_FILE"
        hc_issue "Supervisor is not running (supervisorctl: ${SUP_OUT:-no output}) - Faveo queues will not be processed. Start it: systemctl start supervisor (RHEL: supervisord)."
        echo | tee -a "$LOG_FILE"
        return
    fi
    tbl_head "34:Program" "12:State" "46:Details"
    echo "$SUP_OUT" | while read -r prog state details; do
        [[ -z "$prog" ]] && continue
        case "$state" in
            RUNNING) color="$GREEN" ;;
            STARTING|BACKOFF) color="$YELLOW" ;;
            *) color="$RED" ;;
        esac
        [[ "$state" != "RUNNING" ]] && hc_issue "Supervisor program ${prog} is ${state}."
        tbl_row "$prog" 34 "" "$state" 12 "$color" "${details:--}" 46 ""
    done
    echo | tee -a "$LOG_FILE"
}

check_logged_users() {
    echo -e "${YELLOW}Logged-in Users (SSH Sessions):${RESET}" | tee -a "$LOG_FILE"
    SESSIONS=$(who | grep -E '\([0-9a-fA-F:.]+\)')
    if [[ -z "$SESSIONS" ]]; then
        echo -e "${GREEN}No active SSH user sessions${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    tbl_head "14:User" "10:TTY" "20:Login Time" "8:Idle" "12:Session" "26:From"
    echo "$SESSIONS" | while read -r user tty date time from; do
        IDLE=$(w -h 2>/dev/null | awk -v t="$tty" '$2==t {print $5}')
        LOGIN_EPOCH=$(date -d "$date $time" +%s 2>/dev/null)
        NOW_EPOCH=$(date +%s)
        if [[ -n "$LOGIN_EPOCH" ]]; then
            DURATION_SEC=$((NOW_EPOCH - LOGIN_EPOCH))
            SESSION_TIME=$(printf '%02dh:%02dm' $((DURATION_SEC/3600)) $(((DURATION_SEC%3600)/60)))
        else
            SESSION_TIME="N/A"
        fi
        tbl_row "$user" 14 "" "$tty" 10 "" "$date $time" 20 "" "${IDLE:-0}" 8 "" "$SESSION_TIME" 12 "" "$(echo "$from" | tr -d '()')" 26 ""
    done
    echo | tee -a "$LOG_FILE"
    echo -e "${GREEN}Total Active SSH Users: $(echo "$SESSIONS" | wc -l)${RESET}" | tee -a "$LOG_FILE"
    echo | tee -a "$LOG_FILE"
}

check_ssl_validity() {
    echo -e "${YELLOW}SSL Check for: $DOMAIN${RESET}" | tee -a "$LOG_FILE"
    SSL_HOST=$(echo "$DOMAIN" | sed -E 's@^https?://@@; s@/.*@@; s@:.*@@')
    if [[ ! "$SSL_HOST" =~ ^[A-Za-z0-9.-]+$ ]]; then
        echo -e "${RED}Invalid or empty domain for SSL check: '$DOMAIN'${RESET}" | tee -a "$LOG_FILE"
        hc_issue "SSL not checked - no valid domain (APP_URL empty or invalid)."
        echo | tee -a "$LOG_FILE"
        return
    fi
    if ! command -v php &>/dev/null; then
        echo -e "${RED}PHP CLI not found; SSL handshake check cannot run.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    # Domain is passed as argv[1], never put into the PHP code.
    RESULT=$(php -r '
    $domain = $argv[1];
    $url = "https://" . $domain . "/cron-test.php";
    $ctx = stream_context_create(["ssl" => ["capture_peer_cert" => true]]);
    $fp = @fopen($url, "rb", false, $ctx);
    if (!$fp) { echo "false"; } else {
        $params = stream_context_get_params($fp);
        $cert = $params["options"]["ssl"]["peer_certificate"] ?? null;
        echo is_null($cert) ? "false" : "true";
    }' "$SSL_HOST" 2>/dev/null)
    tbl_head "22:Check" "14:Status" "56:Details"
    if [[ "$RESULT" == "true" ]]; then
        tbl_row "SSL Handshake" 22 "" "Valid" 14 "$GREEN" "https://$SSL_HOST/cron-test.php reachable over TLS" 56 ""
    else
        tbl_row "SSL Handshake" 22 "" "Not Valid" 14 "$RED" "Could not establish a verified TLS connection" 56 ""
        hc_issue "SSL: could not make a verified HTTPS connection to ${SSL_HOST}."
        echo | tee -a "$LOG_FILE"
        return
    fi
    if ! ensure_installed openssl openssl openssl; then
        tbl_row "OpenSSL Tool" 22 "" "Missing" 14 "$RED" "openssl not available and could not be installed" 56 ""
        echo | tee -a "$LOG_FILE"
        return
    fi
    CERT_RAW=$(echo | openssl s_client -servername "$SSL_HOST" -connect "$SSL_HOST:443" 2>/dev/null)
    CERT_INFO=$(echo "$CERT_RAW" | openssl x509 -noout -issuer -subject -startdate -enddate 2>/dev/null)
    if [[ -z "$CERT_INFO" ]]; then
        tbl_row "Certificate Fetch" 22 "" "Failed" 14 "$RED" "Failed to retrieve certificate details" 56 ""
        echo | tee -a "$LOG_FILE"
        return
    fi
    ISSUER=$(echo "$CERT_INFO" | grep issuer= | sed 's/issuer=//')
    SUBJECT=$(echo "$CERT_INFO" | grep subject= | sed 's/subject=//')
    START_DATE=$(echo "$CERT_INFO" | grep notBefore= | cut -d= -f2)
    END_DATE=$(echo "$CERT_INFO" | grep notAfter= | cut -d= -f2)
    PROTOCOL=$(echo "$CERT_RAW" | awk -F': ' '/^ *Protocol *:/ {print $2; exit}')
    CIPHER=$(echo "$CERT_RAW" | awk -F': ' '/^ *Cipher *:/ {print $2; exit}')
    EXPIRY_TS=$(date -d "$END_DATE" +%s 2>/dev/null)
    if [[ -z "$EXPIRY_TS" ]]; then
        tbl_row "Certificate Expiry" 22 "" "Unknown" 14 "$RED" "Could not parse expiry date: '$END_DATE'" 56 ""
        echo | tee -a "$LOG_FILE"
        return
    fi
    DAYS_LEFT=$(( (EXPIRY_TS - $(date +%s)) / 86400 ))
    echo | tee -a "$LOG_FILE"
    echo -e "${CYAN}Certificate Details:${RESET}" | tee -a "$LOG_FILE"
    tbl_head "22:Parameter" "72:Value"
    tbl_row "Domain"       22 "" "$SSL_HOST"             72 ""
    tbl_row "Subject"      22 "" "$SUBJECT"              72 ""
    tbl_row "Issuer (CA)"  22 "" "$ISSUER"               72 ""
    tbl_row "Valid From"   22 "" "$START_DATE"           72 ""
    tbl_row "Valid Until"  22 "" "$END_DATE"             72 ""
    tbl_row "TLS Protocol" 22 "" "${PROTOCOL:-Unknown}"  72 ""
    tbl_row "Cipher"       22 "" "${CIPHER:-Unknown}"    72 ""
    if (( DAYS_LEFT < 0 )); then
        tbl_row "Certificate Status" 22 "" "EXPIRED ($((DAYS_LEFT * -1)) days ago)" 72 "$RED"
        hc_issue "SSL certificate for ${SSL_HOST} EXPIRED $((DAYS_LEFT * -1)) days ago."
    elif (( DAYS_LEFT <= 15 )); then
        tbl_row "Certificate Status" 22 "" "EXPIRING SOON ($DAYS_LEFT days left)" 72 "$RED"
        hc_issue "SSL certificate for ${SSL_HOST} expires in ${DAYS_LEFT} days."
    elif (( DAYS_LEFT <= 30 )); then
        tbl_row "Certificate Status" 22 "" "WARNING ($DAYS_LEFT days left)" 72 "$YELLOW"
        hc_issue "SSL certificate for ${SSL_HOST} expires in ${DAYS_LEFT} days."
    else
        tbl_row "Certificate Status" 22 "" "OK ($DAYS_LEFT days left)" 72 "$GREEN"
    fi
    echo | tee -a "$LOG_FILE"
}

check_billing_connection() {
    echo -e "${YELLOW}Billing Connection Check:${RESET}" | tee -a "$LOG_FILE"
    tbl_head "44:Endpoint" "10:HTTP" "12:Status" "20:Response Time"
    for ep in "https://store.faveohelpdesk.com" "https://license.faveohelpdesk.com"; do
        READ_OUT=$(curl -sL -o /dev/null -w "%{http_code} %{time_total}" --max-time 15 "$ep" 2>/dev/null)
        CODE=$(echo "$READ_OUT" | awk '{print $1}')
        TIME=$(echo "$READ_OUT" | awk '{printf "%.3f", $2}')
        if [[ "$CODE" =~ ^(200|301|302)$ ]]; then
            tbl_row "$ep" 44 "" "$CODE" 10 "" "Reachable" 12 "$GREEN" "${TIME}s" 20 ""
        else
            tbl_row "$ep" 44 "" "${CODE:-000}" 10 "" "Failed" 12 "$RED" "${TIME:-0}s" 20 ""
            hc_issue "Billing/licence server not reachable: $ep (HTTP ${CODE:-000})."
        fi
    done
    echo | tee -a "$LOG_FILE"
}

check_root_ownership() {
    echo -e "${YELLOW}Root-Owned Files/Folders in Faveo Directory:${RESET}" | tee -a "$LOG_FILE"
    ROOT_OWNED_ITEMS=$(find "$FAVEO_ROOT" -user root 2>/dev/null)
    tbl_head "20:Check" "12:Status" "50:Details"
    if [[ -z "$ROOT_OWNED_ITEMS" ]]; then
        tbl_row "Root-owned items" 20 "" "Clean" 12 "$GREEN" "No files/folders owned by root found" 50 ""
        echo | tee -a "$LOG_FILE"
        return
    fi
    ROOT_COUNT=$(echo "$ROOT_OWNED_ITEMS" | wc -l)
    tbl_row "Root-owned items" 20 "" "Found" 12 "$RED" "$ROOT_COUNT item(s) owned by root" 50 ""
    hc_issue "${ROOT_COUNT} file(s)/folder(s) in ${FAVEO_ROOT} are owned by root (should be the web server user)."
    echo | tee -a "$LOG_FILE"
    tbl_head "74:Path" "12:Type" "10:Perms"
    echo "$ROOT_OWNED_ITEMS" | head -n 200 | while read -r item; do
        [[ -z "$item" ]] && continue
        if [[ -d "$item" ]]; then TYPE="directory"; else TYPE="file"; fi
        tbl_row "$item" 74 "$RED" "$TYPE" 12 "" "$(stat -c "%a" "$item" 2>/dev/null)" 10 ""
    done
    (( ROOT_COUNT > 200 )) && echo "... (first 200 of $ROOT_COUNT shown)" | tee -a "$LOG_FILE"
    echo | tee -a "$LOG_FILE"
}

check_ports() {
    echo -e "${YELLOW}Port Availability Check:${RESET}" | tee -a "$LOG_FILE"
    echo -e "${YELLOW}Ports related issues, for example:
 - Email problems -> check SMTP/IMAP/POP ports
 - Web access issues -> check HTTP/HTTPS ports
 - Database connectivity issues -> check MySQL ports
 - LDAP connectivity issues -> check LDAP/LDAPS ports
 - Websocket proxy issues -> check Websocket proxy port
 - NATS issues -> check NATS port
${RESET}" | tee -a "$LOG_FILE"
    declare -A DEFAULT_PORTS=(
        [80]="HTTP" [443]="HTTPS" [3306]="MySQL" [6379]="Redis" [7700]="Meilisearch"
        [9000]="PHP-FPM" [25]="SMTP-NONE" [465]="SMTP-SSL" [587]="SMTP-STARTTLS"
        [143]="IMAP-Plain/STARTTLS" [993]="IMAP-SSL" [110]="POP-Plain/STARTTLS" [995]="POP-SSL"
        [6001]="Websocket Proxy" [9235]="Nats" [389]="LDAP" [636]="LDAPS"
    )
    hc_read CUSTOM_PORTS "Enter any additional ports to check (comma-separated, or press Enter to skip): " ""
    if [[ -n "$CUSTOM_PORTS" ]]; then
        IFS=',' read -ra ADDITIONAL_PORTS <<< "$CUSTOM_PORTS"
        for port in "${ADDITIONAL_PORTS[@]}"; do
            port=$(echo "$port" | xargs)
            [[ "$port" =~ ^[0-9]+$ ]] && DEFAULT_PORTS[$port]="Custom"
        done
    fi
    tbl_head "8:Port" "24:Service" "16:Internal" "42:Listening On"
    for PORT in $(printf '%s\n' "${!DEFAULT_PORTS[@]}" | sort -n); do
        LABEL=${DEFAULT_PORTS[$PORT]}
        if command -v ss &>/dev/null; then
            LISTEN=$(ss -tuln 2>/dev/null | awk -v p=":$PORT$" '$5 ~ p {print $5}' | paste -sd ', ' -)
        else
            LISTEN=$(netstat -tuln 2>/dev/null | awk -v p=":$PORT$" '$4 ~ p {print $4}' | paste -sd ', ' -)
        fi
        if [[ -n "$LISTEN" ]]; then
            tbl_row "$PORT" 8 "" "$LABEL" 24 "" "OPEN" 16 "$GREEN" "$LISTEN" 42 ""
        else
            tbl_row "$PORT" 8 "" "$LABEL" 24 "" "NOT LISTENING" 16 "$RED" "-" 42 ""
        fi
    done
    echo | tee -a "$LOG_FILE"
}

firewall_check() {
    echo -e "${YELLOW}Firewall Check:${RESET}" | tee -a "$LOG_FILE"
    tbl_head "16:Firewall" "16:Installed" "16:Status" "42:Notes"
    if command -v csf &>/dev/null; then
        if csf -l &>/dev/null; then tbl_row "CSF" 16 "" "Yes" 16 "$GREEN" "active" 16 "$GREEN" "ConfigServer Firewall in use" 42 ""
        else tbl_row "CSF" 16 "" "Yes" 16 "$GREEN" "not running" 16 "$RED" "csf -l returned no rules" 42 ""; fi
    else
        tbl_row "CSF" 16 "" "No" 16 "$YELLOW" "-" 16 "" "Not installed" 42 ""
    fi
    if command -v firewall-cmd &>/dev/null; then
        if systemctl is-active firewalld &>/dev/null; then
            tbl_row "Firewalld" 16 "" "Yes" 16 "$GREEN" "active" 16 "$GREEN" "Default zone: $(firewall-cmd --get-default-zone 2>/dev/null)" 42 ""
        else
            tbl_row "Firewalld" 16 "" "Yes" 16 "$GREEN" "inactive" 16 "$RED" "Service is not running" 42 ""
        fi
    else
        tbl_row "Firewalld" 16 "" "No" 16 "$YELLOW" "-" 16 "" "Not installed" 42 ""
    fi
    if command -v ufw &>/dev/null; then
        if ufw status 2>/dev/null | grep -qi "Status: active"; then tbl_row "UFW" 16 "" "Yes" 16 "$GREEN" "active" 16 "$GREEN" "Uncomplicated Firewall enabled" 42 ""
        else tbl_row "UFW" 16 "" "Yes" 16 "$GREEN" "inactive" 16 "$YELLOW" "Installed but disabled" 42 ""; fi
    else
        tbl_row "UFW" 16 "" "No" 16 "$YELLOW" "-" 16 "" "Not installed" 42 ""
    fi
    if command -v iptables &>/dev/null; then
        tbl_row "iptables" 16 "" "Yes" 16 "$GREEN" "$(iptables -S 2>/dev/null | wc -l) rules" 16 "" "Raw netfilter rules" 42 ""
    else
        tbl_row "iptables" 16 "" "No" 16 "$YELLOW" "-" 16 "" "Not installed" 42 ""
    fi
    if command -v nft &>/dev/null; then
        tbl_row "nftables" 16 "" "Yes" 16 "$GREEN" "$(nft list ruleset 2>/dev/null | wc -l) lines" 16 "" "Raw nftables ruleset" 42 ""
    else
        tbl_row "nftables" 16 "" "No" 16 "$YELLOW" "-" 16 "" "Not installed" 42 ""
    fi
    echo | tee -a "$LOG_FILE"

    if command -v csf &>/dev/null && csf -l &>/dev/null; then
        echo -e "${CYAN}CSF allow rules:${RESET}" | tee -a "$LOG_FILE"
        csf -l 2>/dev/null | awk '/ALLOWIN|ALLOWOUT|ACCEPT/ && /tcp|udp/ {print}' | tee -a "$LOG_FILE"
    elif systemctl is-active firewalld &>/dev/null; then
        echo -e "${CYAN}Firewalld configuration:${RESET}" | tee -a "$LOG_FILE"
        tbl_head "20:Setting" "72:Value"
        firewall-cmd --list-all 2>/dev/null | tail -n +2 | while IFS=':' read -r fkey fval; do
            fkey=$(echo "$fkey" | xargs); fval=$(echo "$fval" | xargs)
            [[ -z "$fkey" ]] && continue
            tbl_row "$fkey" 20 "" "${fval:--}" 72 ""
        done
    elif command -v ufw &>/dev/null && ufw status 2>/dev/null | grep -qi "Status: active"; then
        echo -e "${CYAN}UFW rules:${RESET}" | tee -a "$LOG_FILE"
        tbl_head "8:Num" "30:To" "12:Action" "36:From"
        ufw status numbered 2>/dev/null | grep -E '^\[' | while read -r line; do
            NUM=$(echo "$line" | sed -E 's/^\[ *([0-9]+)\].*/\1/')
            REST=$(echo "$line" | sed -E 's/^\[ *[0-9]+\] *//')
            TO=$(echo "$REST" | awk -F'  +' '{print $1}')
            ACT=$(echo "$REST" | awk -F'  +' '{print $2}')
            FROM=$(echo "$REST" | awk -F'  +' '{print $3}')
            if echo "$ACT" | grep -qi "allow"; then color="$GREEN"; else color="$RED"; fi
            tbl_row "$NUM" 8 "" "$TO" 30 "" "$ACT" 12 "$color" "$FROM" 36 ""
        done
    elif command -v iptables &>/dev/null; then
        echo -e "${CYAN}iptables rules:${RESET}" | tee -a "$LOG_FILE"
        IPTABLES_RULES=$(iptables -L -n -v 2>/dev/null | grep -E "ACCEPT|DROP")
        if [[ -z "$IPTABLES_RULES" ]]; then
            echo -e "${RED}No iptables rules found.${RESET}" | tee -a "$LOG_FILE"
        else
            tbl_head "12:Target" "8:Proto" "24:Source" "24:Destination" "24:Ports/Extra"
            echo "$IPTABLES_RULES" | while read -r pkts bytes target prot opt iface_in iface_out src dst extra; do
                if [[ "$target" == "ACCEPT" ]]; then color="$GREEN"; else color="$RED"; fi
                tbl_row "$target" 12 "$color" "$prot" 8 "" "$src" 24 "" "$dst" 24 "" "${extra:--}" 24 ""
            done
        fi
    elif command -v nft &>/dev/null; then
        echo -e "${CYAN}nftables rules:${RESET}" | tee -a "$LOG_FILE"
        nft list ruleset | tee -a "$LOG_FILE"
    else
        echo -e "${RED}No firewall tools found (csf, firewalld, ufw, iptables, nft).${RESET}" | tee -a "$LOG_FILE"
    fi
    echo | tee -a "$LOG_FILE"
}

# Average latency in ms from ioping's "min/avg/max/mdev = ..." line.
# New format: "198.7 us / 1.33 ms / 1.86 ms / 390.3 us"; old: "0.2/1.3/1.8/0.4 ms".
hc_ioping_avg_ms() {
    printf '%s\n' "$1" | awk '/min\/avg\/max/ {
        sub(/.*= */, "")
        if ($0 ~ / \/ /) { n = split($0, p, / \/ /); split(p[2], a, " "); v = a[1]; u = a[2] }
        else { split($0, a, " "); split(a[1], q, "/"); v = q[2]; u = a[2] }
        if (u == "us") v = v / 1000; else if (u == "s") v = v * 1000; else if (u == "ns") v = v / 1000000
        printf "%.3f", v; exit }'
}

check_disk_io() {
    local DEFAULT_DIR="/var/lib/mysql" IO_COUNT=20 SLA_LATENCY_MS=10
    echo -e "${YELLOW}Disk IO Check (ioping):${RESET}" | tee -a "$LOG_FILE"
    [[ -d "$DEFAULT_DIR" ]] || DEFAULT_DIR="/var/www"
    hc_read TARGET_DIR "Enter directory to test [default: $DEFAULT_DIR]: " "$DEFAULT_DIR"
    if [[ ! -d "$TARGET_DIR" ]]; then
        echo -e "${RED}Directory $TARGET_DIR does not exist${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return 1
    fi
    if ! ensure_installed ioping; then
        echo -e "${RED}ioping not available and could not be installed on this OS${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return 1
    fi
    ensure_installed bc || echo -e "${YELLOW}bc not available; latency will be shown but the SLA pass/fail check will be skipped.${RESET}" | tee -a "$LOG_FILE"

    echo -e "${CYAN}Read latency test:${RESET}" | tee -a "$LOG_FILE"
    READ_OUT=$(ioping -c "$IO_COUNT" "$TARGET_DIR" 2>/dev/null | sed -n '/ioping statistics/,$p')
    echo "$READ_OUT" | tee -a "$LOG_FILE"
    READ_AVG=$(hc_ioping_avg_ms "$READ_OUT")
    echo -e "${CYAN}Write latency test:${RESET}" | tee -a "$LOG_FILE"
    WRITE_OUT=$(ioping -RW -c "$IO_COUNT" "$TARGET_DIR" 2>/dev/null | sed -n '/ioping statistics/,$p')
    echo "$WRITE_OUT" | tee -a "$LOG_FILE"
    WRITE_AVG=$(hc_ioping_avg_ms "$WRITE_OUT")

    echo | tee -a "$LOG_FILE"
    echo -e "${CYAN}Disk I/O Summary (Target: $TARGET_DIR):${RESET}" | tee -a "$LOG_FILE"
    tbl_head "18:Test" "18:Avg Latency" "16:SLA Limit" "14:Result"
    if [[ -z "$READ_AVG" || -z "$WRITE_AVG" ]]; then
        tbl_row "Read latency"  18 "" "${READ_AVG:-N/A}"  18 "" "${SLA_LATENCY_MS} ms" 16 "" "Not parsed" 14 "$YELLOW"
        tbl_row "Write latency" 18 "" "${WRITE_AVG:-N/A}" 18 "" "${SLA_LATENCY_MS} ms" 16 "" "Not parsed" 14 "$YELLOW"
        echo -e "${YELLOW}Could not parse ioping latency output; skipping SLA comparison.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    if ! command -v bc &>/dev/null; then
        tbl_row "Read latency"  18 "" "${READ_AVG} ms"  18 "" "${SLA_LATENCY_MS} ms" 16 "" "Not checked" 14 "$YELLOW"
        tbl_row "Write latency" 18 "" "${WRITE_AVG} ms" 18 "" "${SLA_LATENCY_MS} ms" 16 "" "Not checked" 14 "$YELLOW"
        echo | tee -a "$LOG_FILE"
        return
    fi
    local FAIL=0
    if (( $(echo "$READ_AVG > $SLA_LATENCY_MS" | bc -l) )); then
        tbl_row "Read latency" 18 "" "${READ_AVG} ms" 18 "$RED" "${SLA_LATENCY_MS} ms" 16 "" "FAILED" 14 "$RED"; FAIL=1
    else
        tbl_row "Read latency" 18 "" "${READ_AVG} ms" 18 "$GREEN" "${SLA_LATENCY_MS} ms" 16 "" "PASSED" 14 "$GREEN"
    fi
    if (( $(echo "$WRITE_AVG > $SLA_LATENCY_MS" | bc -l) )); then
        tbl_row "Write latency" 18 "" "${WRITE_AVG} ms" 18 "$RED" "${SLA_LATENCY_MS} ms" 16 "" "FAILED" 14 "$RED"; FAIL=1
    else
        tbl_row "Write latency" 18 "" "${WRITE_AVG} ms" 18 "$GREEN" "${SLA_LATENCY_MS} ms" 16 "" "PASSED" 14 "$GREEN"
    fi
    if [[ "$FAIL" -eq 0 ]]; then
        echo -e "${GREEN}Disk latency within SLA for production workload${RESET}" | tee -a "$LOG_FILE"
    else
        echo -e "${RED}Disk latency breached the ${SLA_LATENCY_MS} ms production SLA${RESET}" | tee -a "$LOG_FILE"
        hc_issue "Disk latency on ${TARGET_DIR} is above ${SLA_LATENCY_MS} ms (read ${READ_AVG} ms / write ${WRITE_AVG} ms) - slow disk."
    fi
    echo | tee -a "$LOG_FILE"
}

check_top_processes() {
    echo -e "${YELLOW}Top CPU / Memory Processes (Production SLA-aware):${RESET}" | tee -a "$LOG_FILE"
    print_proc_table() {
        local sort_key="$1" warn="$2" fail="$3" metric="$4"
        tbl_head "8:PID" "8:CPU%" "8:MEM%" "10:Status" "8:User" "46:Command"
        ps -eo pid,pcpu,pmem,user,args --sort=-"$sort_key" --no-headers 2>/dev/null | head -n 10 | \
        while read -r pid cpu mem user cmd; do
            if [[ "$metric" == "cpu" ]]; then val="$cpu"; else val="$mem"; fi
            val_int=${val%%.*}
            [[ "$val_int" =~ ^[0-9]+$ ]] || val_int=0
            if (( val_int > fail )); then status="CRITICAL"; color="$RED"
            elif (( val_int > warn )); then status="WARNING"; color="$YELLOW"
            else status="OK"; color="$GREEN"; fi
            tbl_row "$pid" 8 "" "$cpu" 8 "" "$mem" 8 "" "$status" 10 "$color" "$user" 8 "" "$cmd" 46 ""
        done
    }
    echo -e "${CYAN}Top 10 processes by CPU usage:${RESET}" | tee -a "$LOG_FILE"
    print_proc_table pcpu 70 90 cpu
    echo | tee -a "$LOG_FILE"
    echo -e "${CYAN}Top 10 processes by Memory usage:${RESET}" | tee -a "$LOG_FILE"
    print_proc_table pmem 70 90 mem
    echo | tee -a "$LOG_FILE"
}

check_network() {
    echo -e "${YELLOW}Network Connectivity Test:${RESET}" | tee -a "$LOG_FILE"
    local HOSTS=("8.8.8.8" "google.com" "store.faveohelpdesk.com" "license.faveohelpdesk.com")
    local SLA_OK=50 SLA_WARN=100 HAVE_BC=false host PING_OUTPUT AVG_LATENCY
    if ensure_installed bc; then HAVE_BC=true
    else echo -e "${YELLOW}bc not available; latency will be shown but not classified against SLA thresholds.${RESET}" | tee -a "$LOG_FILE"; fi
    if ! ensure_installed ping iputils-ping iputils; then
        echo -e "${RED}ping is not installed and could not be installed - network latency test skipped.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    tbl_head "34:Host" "14:Status" "16:Avg Latency" "28:SLA (OK<=50ms, Warn<=100ms)"
    for host in "${HOSTS[@]}"; do
        if ! PING_OUTPUT=$(ping -c2 -W2 "$host" 2>/dev/null); then
            tbl_row "$host" 34 "" "UNREACHABLE" 14 "$RED" "-" 16 "" "Failed (ping, ICMP may be blocked)" 28 "$RED"
            continue
        fi
        AVG_LATENCY=$(echo "$PING_OUTPUT" | awk -F '/' '/rtt|round-trip/ {print $5}')
        if [[ -z "$AVG_LATENCY" ]]; then
            tbl_row "$host" 34 "" "Reachable" 14 "$GREEN" "Unknown" 16 "" "Latency not parsed" 28 "$YELLOW"
        elif [[ "$HAVE_BC" != true ]]; then
            tbl_row "$host" 34 "" "Reachable" 14 "$GREEN" "${AVG_LATENCY} ms" 16 "" "Not classified (no bc)" 28 "$CYAN"
        elif (( $(echo "$AVG_LATENCY <= $SLA_OK" | bc -l) )); then
            tbl_row "$host" 34 "" "Reachable" 14 "$GREEN" "${AVG_LATENCY} ms" 16 "$GREEN" "OK" 28 "$GREEN"
        elif (( $(echo "$AVG_LATENCY <= $SLA_WARN" | bc -l) )); then
            tbl_row "$host" 34 "" "Reachable" 14 "$GREEN" "${AVG_LATENCY} ms" 16 "$YELLOW" "WARNING" 28 "$YELLOW"
        else
            tbl_row "$host" 34 "" "Reachable" 14 "$GREEN" "${AVG_LATENCY} ms" 16 "$RED" "SLOW - SLA breached" 28 "$RED"
        fi
    done
    echo | tee -a "$LOG_FILE"
}

check_faveo_storage() {
    echo -e "${YELLOW}Faveo Storage Usage:${RESET}" | tee -a "$LOG_FILE"
    hc_read MYSQL_DIR "Enter MySQL datadir (default: /var/lib/mysql): " "/var/lib/mysql"
    DB_NAME=$(grep -E '^DB_DATABASE=' "$FAVEO_ROOT/.env" 2>/dev/null | head -n1 | cut -d '=' -f2- | tr -d '"' | tr -d "'")
    DB_PATH="$MYSQL_DIR/$DB_NAME"
    tbl_head "26:Item" "46:Path" "12:Size" "12:Status"
    if [[ -d "$FAVEO_ROOT" ]]; then
        tbl_row "Faveo Directory" 26 "" "$FAVEO_ROOT" 46 "" "$(du -sh "$FAVEO_ROOT" 2>/dev/null | awk '{print $1}')" 12 "" "Found" 12 "$GREEN"
    else
        tbl_row "Faveo Directory" 26 "" "$FAVEO_ROOT" 46 "" "-" 12 "" "Missing" 12 "$RED"
    fi
    if [[ -d "$FAVEO_ROOT/storage" ]]; then
        tbl_row "Faveo Storage" 26 "" "$FAVEO_ROOT/storage" 46 "" "$(du -sh "$FAVEO_ROOT/storage" 2>/dev/null | awk '{print $1}')" 12 "" "Found" 12 "$GREEN"
    else
        tbl_row "Faveo Storage" 26 "" "$FAVEO_ROOT/storage" 46 "" "-" 12 "" "Missing" 12 "$RED"
    fi
    if [[ -d "$FAVEO_ROOT/storage/logs" ]]; then
        tbl_row "Laravel Logs" 26 "" "$FAVEO_ROOT/storage/logs" 46 "" "$(du -sh "$FAVEO_ROOT/storage/logs" 2>/dev/null | awk '{print $1}')" 12 "" "Found" 12 "$GREEN"
    fi
    tbl_row "MySQL Data Dir" 26 "" "$MYSQL_DIR" 46 "" "$(du -sh "$MYSQL_DIR" 2>/dev/null | awk '{print $1}')" 12 "" "-" 12 ""
    if [[ -z "$DB_NAME" ]]; then
        tbl_row "Database folder" 26 "" "DB_DATABASE not found in .env" 46 "" "-" 12 "" "Unknown" 12 "$RED"
    elif [[ -d "$DB_PATH" ]]; then
        tbl_row "Database ($DB_NAME)" 26 "" "$DB_PATH" 46 "" "$(du -sh "$DB_PATH" 2>/dev/null | awk '{print $1}')" 12 "" "Found" 12 "$GREEN"
    else
        tbl_row "Database ($DB_NAME)" 26 "" "$DB_PATH" 46 "" "-" 12 "" "Not found" 12 "$RED"
    fi
    echo | tee -a "$LOG_FILE"
}

check_php_config() {
    echo -e "${YELLOW}PHP Configuration Check:${RESET}" | tee -a "$LOG_FILE"
    if [[ ${#PHP_INI_FILES[@]} -eq 0 ]]; then
        echo -e "${RED}No PHP ini files found (PHP version could not be detected, or PHP is not installed).${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    PHP_FILES=(); PHP_LABELS=()
    for php_file in "${PHP_INI_FILES[@]}"; do
        [[ -f "$php_file" ]] || continue
        PHP_FILES+=("$php_file")
        label=$(basename "$(dirname "$php_file")")
        [[ "$label" == "etc" ]] && label="global"
        PHP_LABELS+=("$label")
    done
    [[ ${#PHP_FILES[@]} -eq 0 ]] && { echo | tee -a "$LOG_FILE"; return; }
    tbl_head "12:SAPI" "80:Configuration File"
    for i in "${!PHP_FILES[@]}"; do tbl_row "${PHP_LABELS[$i]}" 12 "" "${PHP_FILES[$i]}" 80 ""; done
    echo | tee -a "$LOG_FILE"
    REQUIRED_KEYS=(file_uploads max_file_uploads allow_url_fopen short_open_tag memory_limit cgi.fix_pathinfo
                   upload_max_filesize post_max_size max_execution_time max_input_vars max_input_time date.timezone)
    HEAD_SPEC=("26:Parameter")
    for label in "${PHP_LABELS[@]}"; do HEAD_SPEC+=("20:$label"); done
    tbl_head "${HEAD_SPEC[@]}"
    for key in "${REQUIRED_KEYS[@]}"; do
        ROW_ARGS=("$key" 26 "")
        for php_file in "${PHP_FILES[@]}"; do
            value=$(grep -Ei "^[[:space:]]*${key}[[:space:]]*=" "$php_file" 2>/dev/null | grep -v '^;' | tail -n 1 | awk -F= '{print $2}' | xargs)
            if [[ -z "$value" ]]; then ROW_ARGS+=("Not set" 20 "$RED"); else ROW_ARGS+=("$value" 20 "$GREEN"); fi
        done
        tbl_row "${ROW_ARGS[@]}"
    done
    echo | tee -a "$LOG_FILE"
    if [[ ${#PHP_FPM_CONF_FILES[@]} -gt 0 ]]; then
        echo -e "${CYAN}PHP-FPM Pool Configuration:${RESET}" | tee -a "$LOG_FILE"
        tbl_head "30:Parameter" "20:Value" "42:Source File"
        for key in pm pm.max_children pm.start_servers pm.min_spare_servers pm.max_spare_servers pm.max_requests request_terminate_timeout; do
            src=$(grep -RlsE "^[[:space:]]*${key}[[:space:]]*=" "${PHP_FPM_CONF_FILES[@]}" 2>/dev/null | tail -n 1)
            val=$(grep -RhsE "^[[:space:]]*${key}[[:space:]]*=" "${PHP_FPM_CONF_FILES[@]}" 2>/dev/null | grep -v '^;' | tail -n 1 | awk -F= '{print $2}' | xargs)
            if [[ -z "$val" ]]; then tbl_row "$key" 30 "" "Not set" 20 "$YELLOW" "-" 42 ""
            else tbl_row "$key" 30 "" "$val" 20 "$GREEN" "${src:--}" 42 ""; fi
        done
        echo | tee -a "$LOG_FILE"
    fi
}

check_php_extensions() {
    echo -e "${YELLOW}PHP Extensions Check:${RESET}" | tee -a "$LOG_FILE"
    if ! command -v php &>/dev/null; then
        echo -e "${RED}PHP CLI not found; extension check cannot run.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
        return
    fi
    PHP_MODULES=$(php -m 2>/dev/null | tr '[:upper:]' '[:lower:]')
    ext_pkg_name() {
        local suffix="$1"
        [[ "$suffix" == "-" ]] && { echo "-"; return; }
        case "$ID" in
            ubuntu|debian) if [[ "$suffix" == "core" ]]; then echo "php${PHP_VERSION}-common"; else echo "php${PHP_VERSION}-${suffix}"; fi ;;
            *)             if [[ "$suffix" == "core" ]]; then echo "php-common"; else echo "php-${suffix}"; fi ;;
        esac
    }
    ext_pkg_installed() {
        local pkg="$1"
        [[ "$pkg" == "-" ]] && return 0
        case "$ID" in
            ubuntu|debian) dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed" ;;
            rhel|centos|rocky|almalinux|fedora|ol) rpm -q "$pkg" &>/dev/null ;;
            *) return 1 ;;
        esac
    }
    ext_mod_loaded() { [[ "$1" == "-" ]] && return 0; echo "$PHP_MODULES" | grep -qx "$1"; }
    EXT_LIST=(
        "PHP Core|core|core|Required" "CLI SAPI|cli|-|Required" "FPM SAPI|fpm|-|Required"
        "MySQL Driver|mysql|mysqli|Required" "MySQL Native Driver|-|mysqlnd|Required" "PDO|-|pdo|Required"
        "PDO MySQL|-|pdo_mysql|Required" "MBString|mbstring|mbstring|Required" "XML|xml|xml|Required"
        "SimpleXML|-|simplexml|Required" "DOM|-|dom|Required" "cURL|curl|curl|Required" "ZIP|zip|zip|Required"
        "GD|gd|gd|Required" "Intl|intl|intl|Required" "BCMath|bcmath|bcmath|Required" "OpenSSL|-|openssl|Required"
        "JSON|-|json|Required" "Tokenizer|-|tokenizer|Required" "Ctype|-|ctype|Required" "Fileinfo|-|fileinfo|Required"
        "Iconv|-|iconv|Required" "Session|-|session|Required" "Filter|-|filter|Required" "IMAP|imap|imap|Required"
        "LDAP|ldap|ldap|Optional" "SOAP|soap|soap|Optional" "Redis|redis|redis|Optional"
        "Memcached|memcached|memcached|Optional" "OPcache|opcache|zend opcache|Optional" "POSIX|-|posix|Optional"
        "Process Control|-|pcntl|Optional" "Exif|-|exif|Optional" "Sodium|-|sodium|Optional" "GMP|gmp|gmp|Optional"
    )
    MISSING_REQUIRED=(); MISSING_OPTIONAL=()
    tbl_head "22:Component" "22:Package" "14:Pkg State" "18:Module" "12:Requirement" "10:Status"
    for entry in "${EXT_LIST[@]}"; do
        IFS='|' read -r LABEL SUFFIX MODULE REQ <<< "$entry"
        PKG=$(ext_pkg_name "$SUFFIX")
        if [[ "$PKG" == "-" ]]; then PKG_TXT="built-in"; PKG_COLOR="$CYAN"; PKG_OK=true
        elif ext_pkg_installed "$PKG"; then PKG_TXT="installed"; PKG_COLOR="$GREEN"; PKG_OK=true
        else PKG_TXT="missing"; PKG_COLOR="$RED"; PKG_OK=false; fi
        if [[ "$MODULE" == "-" ]]; then MOD_TXT="n/a"; MOD_COLOR="$CYAN"; MOD_OK=true
        elif ext_mod_loaded "$MODULE"; then MOD_TXT="loaded"; MOD_COLOR="$GREEN"; MOD_OK=true
        else MOD_TXT="not loaded"; MOD_COLOR="$RED"; MOD_OK=false; fi
        if [[ "$PKG_OK" == true && "$MOD_OK" == true ]]; then STATUS="OK"; STATUS_COLOR="$GREEN"
        elif [[ "$REQ" == "Required" ]]; then STATUS="MISSING"; STATUS_COLOR="$RED"; MISSING_REQUIRED+=("$LABEL")
        else STATUS="ABSENT"; STATUS_COLOR="$YELLOW"; MISSING_OPTIONAL+=("$LABEL"); fi
        REQ_COLOR=""; [[ "$REQ" == "Optional" ]] && REQ_COLOR="$CYAN"
        tbl_row "$LABEL" 22 "" "$PKG" 22 "" "$PKG_TXT" 14 "$PKG_COLOR" "$MOD_TXT" 18 "$MOD_COLOR" "$REQ" 12 "$REQ_COLOR" "$STATUS" 10 "$STATUS_COLOR"
    done
    echo | tee -a "$LOG_FILE"
    tbl_head "26:Summary" "12:Count" "56:Components"
    if [[ ${#MISSING_REQUIRED[@]} -eq 0 ]]; then
        tbl_row "Missing (required)" 26 "" "0" 12 "$GREEN" "None - all required extensions present" 56 "$GREEN"
    else
        tbl_row "Missing (required)" 26 "" "${#MISSING_REQUIRED[@]}" 12 "$RED" "${MISSING_REQUIRED[*]}" 56 "$RED"
        hc_issue "Required PHP extensions missing: ${MISSING_REQUIRED[*]}"
    fi
    if [[ ${#MISSING_OPTIONAL[@]} -eq 0 ]]; then tbl_row "Missing (optional)" 26 "" "0" 12 "$GREEN" "None" 56 ""
    else tbl_row "Missing (optional)" 26 "" "${#MISSING_OPTIONAL[@]}" 12 "$YELLOW" "${MISSING_OPTIONAL[*]}" 56 ""; fi
    tbl_row "Total modules loaded" 26 "" "$(php -m 2>/dev/null | grep -cvE '^\[|^$')" 12 "" "php -m (CLI SAPI)" 56 ""
    echo | tee -a "$LOG_FILE"
    if [[ ${#MISSING_REQUIRED[@]} -gt 0 ]]; then
        HINT_PKGS=""
        for entry in "${EXT_LIST[@]}"; do
            IFS='|' read -r LABEL SUFFIX MODULE REQ <<< "$entry"
            [[ "$REQ" != "Required" || "$SUFFIX" == "-" ]] && continue
            [[ " ${MISSING_REQUIRED[*]} " == *" $LABEL "* ]] || continue
            HINT_PKGS+="$(ext_pkg_name "$SUFFIX") "
        done
        if [[ -n "$HINT_PKGS" ]]; then
            case "$ID" in
                ubuntu|debian) echo -e "${CYAN}Install hint:${RESET} apt-get install -y $HINT_PKGS" | tee -a "$LOG_FILE" ;;
                *)             echo -e "${CYAN}Install hint:${RESET} yum install -y $HINT_PKGS" | tee -a "$LOG_FILE" ;;
            esac
        fi
        echo -e "${YELLOW}Note: some required extensions are compiled in; verify with 'php -i' if a package looks missing but the module is loaded.${RESET}" | tee -a "$LOG_FILE"
        echo | tee -a "$LOG_FILE"
    fi
    CLI_CONF="/etc/php/${PHP_VERSION}/cli/conf.d"
    FPM_CONF="/etc/php/${PHP_VERSION}/fpm/conf.d"
    if [[ -n "$PHP_VERSION" && -d "$CLI_CONF" && -d "$FPM_CONF" ]]; then
        echo -e "${CYAN}CLI vs FPM enabled extensions:${RESET}" | tee -a "$LOG_FILE"
        tbl_head "34:Extension" "18:CLI" "18:FPM"
        list_sapi_mods() { find "$1" -maxdepth 1 -name '*.ini' -printf '%f\n' 2>/dev/null | sed -E 's/^[0-9]+-//; s/\.ini$//' | sort -u; }
        SAPI_DIFF=$(comm -3 <(list_sapi_mods "$CLI_CONF") <(list_sapi_mods "$FPM_CONF"))
        if [[ -z "$SAPI_DIFF" ]]; then
            tbl_row "All extensions" 34 "" "enabled" 18 "$GREEN" "enabled" 18 "$GREEN"
        else
            echo "$SAPI_DIFF" | while IFS= read -r modline; do
                [[ -z "${modline//[[:space:]]/}" ]] && continue
                if [[ "$modline" == $'\t'* ]]; then tbl_row "${modline#$'\t'}" 34 "" "not enabled" 18 "$YELLOW" "enabled" 18 "$GREEN"
                else tbl_row "$modline" 34 "" "enabled" 18 "$GREEN" "not enabled" 18 "$YELLOW"; fi
            done
        fi
        echo | tee -a "$LOG_FILE"
    fi
}

check_request_timeouts() {
    echo -e "${YELLOW}Request Timeout Check:${RESET}" | tee -a "$LOG_FILE"
    tbl_head "14:Component" "34:Parameter" "24:Value" "24:Source"
    if [[ ${#PHP_FPM_CONF_FILES[@]} -eq 0 ]]; then
        tbl_row "PHP-FPM" 14 "" "config file" 34 "" "Not found" 24 "$RED" "-" 24 ""
    else
        for key in request_terminate_timeout max_execution_time; do
            src=$(grep -RlsEi "^[[:space:]]*${key}[[:space:]]*=" "${PHP_FPM_CONF_FILES[@]}" 2>/dev/null | tail -n 1)
            val=$(grep -RhsEi "^[[:space:]]*${key}[[:space:]]*=" "${PHP_FPM_CONF_FILES[@]}" 2>/dev/null | grep -v '^;' | tail -n 1 | awk -F= '{print $2}' | xargs)
            if [[ -z "$val" ]]; then tbl_row "PHP-FPM" 14 "" "$key" 34 "" "Not set" 24 "$RED" "-" 24 ""
            else tbl_row "PHP-FPM" 14 "" "$key" 34 "" "$val" 24 "$GREEN" "$(basename "${src:--}")" 24 ""; fi
        done
    fi
    if command -v nginx &>/dev/null; then
        local NGINX_DUMP
        NGINX_DUMP=$(nginx -T 2>/dev/null)
        for key in fastcgi_read_timeout proxy_read_timeout send_timeout client_max_body_size; do
            NGINX_VAL=$(echo "$NGINX_DUMP" | grep -E "^\s*${key}\s" | awk '{print $NF}' | tr -d ';' | tail -n 1)
            if [[ -n "$NGINX_VAL" ]]; then tbl_row "Nginx" 14 "" "$key" 34 "" "$NGINX_VAL" 24 "$GREEN" "nginx -T" 24 ""
            else tbl_row "Nginx" 14 "" "$key" 34 "" "Not set (default)" 24 "$YELLOW" "nginx -T" 24 ""; fi
        done
    fi
    if command -v apache2 &>/dev/null || command -v httpd &>/dev/null; then
        APACHE_CONF=$(apache_loaded_files)
        APACHE_ROWS=$(grep -hsEi "^[[:space:]]*(Timeout|ProxyTimeout|FcgidIOTimeout|KeepAliveTimeout)[[:space:]]" $APACHE_CONF 2>/dev/null \
            | awk '{print $1"="$2}' | sort -u)
        if [[ -z "$APACHE_ROWS" ]]; then
            tbl_row "Apache" 14 "" "Timeout directives" 34 "" "Not set (defaults)" 24 "$YELLOW" "-" 24 ""
        else
            echo "$APACHE_ROWS" | while IFS='=' read -r akey aval; do
                [[ -z "$akey" ]] && continue
                tbl_row "Apache" 14 "" "$akey" 34 "" "${aval:--}" 24 "$GREEN" "apache config" 24 ""
            done
        fi
    fi
    echo | tee -a "$LOG_FILE"
}

print_footer() {
    echo -e "\n--------------------------------------------------" | tee -a "$LOG_FILE"
    echo -e "${CYAN}Health check by Faveo Helpdesk | support@faveohelpdesk.com${RESET}" | tee -a "$LOG_FILE"
}

# All checks, same order as option 1 "Run all checks" of the troubleshooting script.
hc_main() {
    set +e +u +o pipefail
    RED='\033[0;31m'
    CYAN='\033[0;36m'
    LOG_FILE="$HC_LOG"
    . /etc/os-release 2>/dev/null
    print_header
    detect_php_version
    if (( DETAILS_CONFIRMED == 1 )) && [[ -n "$FAVEO_DIR" ]]; then
        FAVEO_ROOT="$FAVEO_DIR"
        echo "Faveo root directory: $FAVEO_ROOT (confirmed at the start)" | tee -a "$LOG_FILE"
    else
        hc_read FAVEO_ROOT "Enter Faveo root directory path (press Enter for the default ${FAVEO_DIR:-/var/www/faveo}): " "${FAVEO_DIR:-/var/www/faveo}"
    fi
    validate_domain
    check_ssl_validity
    get_system_info
    get_service_status
    check_faveo_info
    check_cron_jobs
    check_supervisor_jobs
    check_logged_users
    check_billing_connection
    check_root_ownership
    check_ports
    firewall_check
    check_disk_io
    check_top_processes
    check_network
    check_faveo_storage
    check_php_config
    check_php_extensions
    check_request_timeouts
    print_footer
    return 0
}

step4_health_check() {
    if [[ $BANNER_ONLY -eq 1 ]]; then
        HC_STATUS="skipped (--banner-only)"
        return 0
    fi
    HC_LOG="$(mktemp)"
    HC_ISSUES="$(mktemp)"
    ( hc_main ) || true
    HC_STATUS="done - full log is in the summary file"
}

print_health_summary() {
  step "Health check : ${HC_STATUS}"
  if [[ -n "$HC_ISSUES" && -s "$HC_ISSUES" ]]; then
    echo -e "${YELLOW}${BOLD}[WARNING] The health check found these problems (details in the full log below / in the summary file):${RESET}"
    sed '/^$/d; s/^/    - /' "$HC_ISSUES"
  elif [[ "$HC_STATUS" == done* ]]; then
    echo -e "${GREEN}${BOLD}[OK] Health check: no major problems found.${RESET}"
  fi
}

# =====================================================================
# Before Step 1: confirm the server details with the user
#   - which web server runs Faveo
#   - the Faveo config file (the one Step 3 will harden)
#   - the Faveo document root / Faveo folder (used by Step 4)
# Detected values are shown; on "no" the user enters the right ones.
# With -y (or no terminal) the detected values are used, not confirmed.
# =====================================================================
DETAILS_DONE=0         # 1 = web server / PHP already detected (Step 3 reuses it)
DETAILS_CONFIRMED=0    # 1 = the user confirmed or entered the details
APACHE_PICK=""         # Faveo Apache config chosen here
NGINX_PICK=""          # Faveo nginx config chosen here
FAVEO_DOCROOT=""
FAVEO_DIR=""

# DocumentRoot (Apache) / root (nginx) from a site config file.
site_doc_root() {
  local f="$1" kind="$2"
  [[ -f "$f" ]] || return 0
  case "$kind" in
    apache) { grep -m1 -E '^[[:space:]]*DocumentRoot[[:space:]]' "$f" || true; } | awk '{print $2}' | tr -d '"' ;;
    nginx)  { grep -m1 -E '^[[:space:]]*root[[:space:]]' "$f" || true; } | awk '{print $2}' | tr -d '";' ;;
  esac
}

# Faveo folder = document root without a trailing /public.
faveo_dir_from_docroot() {
  local d="${1%/}"
  [[ "$d" == */public ]] && d="${d%/public}"
  printf '%s' "$d"
}

faveo_dir_note() {
  if [[ -z "$1" ]]; then echo "not found"
  elif [[ ! -d "$1" ]]; then echo "folder does not exist"
  elif [[ -f "$1/artisan" || -f "$1/.env" ]]; then echo "Faveo files found"
  else echo "no Faveo files (.env / artisan) in this folder"; fi
}

# Fill the detected values: config file, document root, Faveo folder.
detect_faveo_paths() {
  APACHE_PICK=""; NGINX_PICK=""
  [[ " ${WEB_SERVERS[*]} " == *" apache "* ]] && APACHE_PICK="$(find_site_file "$(apache_loaded_files)" apache)"
  [[ " ${WEB_SERVERS[*]} " == *" nginx "* ]]  && NGINX_PICK="$(find_site_file "$(nginx_loaded_files)" nginx)"
  set_docroot_from_picks
}

set_docroot_from_picks() {
  FAVEO_DOCROOT=""
  [[ -n "$APACHE_PICK" ]] && FAVEO_DOCROOT="$(site_doc_root "$APACHE_PICK" apache)"
  [[ -z "$FAVEO_DOCROOT" && -n "$NGINX_PICK" ]] && FAVEO_DOCROOT="$(site_doc_root "$NGINX_PICK" nginx)"
  if [[ -n "$FAVEO_DOCROOT" ]]; then
    FAVEO_DIR="$(faveo_dir_from_docroot "$FAVEO_DOCROOT")"
  elif [[ -d /var/www/faveo ]]; then
    FAVEO_DIR="/var/www/faveo"
  else
    FAVEO_DIR=""
  fi
}

web_server_label() {
  local ws out=()
  for ws in ${WEB_SERVERS[@]+"${WEB_SERVERS[@]}"}; do
    case "$ws" in
      apache) if (( APACHE_STOPPED == 1 )); then out+=("Apache (${APACHE_SERVICE}, NOT running)"); else out+=("Apache (${APACHE_SERVICE}, running)"); fi ;;
      nginx)  if (( NGINX_STOPPED == 1 )); then out+=("nginx (NOT running)"); else out+=("nginx (running)"); fi ;;
    esac
  done
  if (( ${#out[@]} == 0 )); then printf 'none found'; return 0; fi
  local i res="${out[0]}"
  for (( i = 1; i < ${#out[@]}; i++ )); do res+=" + ${out[$i]}"; done
  printf '%s' "$res"
}

show_server_details() {
  step "Web server          : $(web_server_label)"
  [[ " ${WEB_SERVERS[*]} " == *" apache "* ]] && step "Apache config file  : ${APACHE_PICK:-not found}"
  [[ " ${WEB_SERVERS[*]} " == *" nginx "* ]]  && step "nginx config file   : ${NGINX_PICK:-not found}"
  step "Faveo document root : ${FAVEO_DOCROOT:-not found in the config}"
  step "Faveo path          : ${FAVEO_DIR:-not found} ($(faveo_dir_note "$FAVEO_DIR"))"
  if [[ -n "$PHP_MODE" ]]; then
    step "PHP                 : ${PHP_VERSION} (${PHP_MODE}${PHP_SERVICE:+, service ${PHP_SERVICE}})"
  else
    step "PHP                 : none found"
  fi
}

# Let the user correct the details (Enter keeps the shown value).
edit_server_details() {
  local ans p tries
  # 1. web server
  echo -ne "${FG_BLUE}${BOLD}Which web server does Faveo use? 1) Apache  2) nginx  (Enter = keep: $(web_server_label)): ${RESET}" >&2
  read -r ans </dev/tty || ans=""
  case "$ans" in
    1)
      if [[ " ${WEB_SERVERS[*]} " != *" apache "* ]]; then
        APACHE_SERVICE=""
        if command -v apache2 >/dev/null 2>&1 || [[ -d /etc/apache2 ]]; then APACHE_SERVICE="apache2"
        elif command -v httpd >/dev/null 2>&1 || [[ -d /etc/httpd ]]; then APACHE_SERVICE="httpd"; fi
        if [[ -z "$APACHE_SERVICE" ]]; then
          echo -e "${YELLOW}${BOLD}[WARNING] Apache is not installed on this server - keeping $(web_server_label).${RESET}" >&2
        else
          APACHE_STOPPED=1; pgrep -x "$APACHE_SERVICE" >/dev/null 2>&1 && APACHE_STOPPED=0
          WEB_SERVERS=(apache); NGINX_STOPPED=0
          APACHE_PICK="$(find_site_file "$(apache_loaded_files)" apache)"; NGINX_PICK=""
        fi
      else
        WEB_SERVERS=(apache); NGINX_STOPPED=0; NGINX_PICK=""
      fi ;;
    2)
      if [[ " ${WEB_SERVERS[*]} " != *" nginx "* ]]; then
        if ! command -v nginx >/dev/null 2>&1; then
          echo -e "${YELLOW}${BOLD}[WARNING] nginx is not installed on this server - keeping $(web_server_label).${RESET}" >&2
        else
          NGINX_STOPPED=1; pgrep -x nginx >/dev/null 2>&1 && NGINX_STOPPED=0
          WEB_SERVERS=(nginx); APACHE_STOPPED=0; APACHE_SERVICE=""
          NGINX_PICK="$(find_site_file "$(nginx_loaded_files)" nginx)"; APACHE_PICK=""
        fi
      else
        WEB_SERVERS=(nginx); APACHE_STOPPED=0; APACHE_SERVICE=""; APACHE_PICK=""
      fi ;;
  esac

  # 2. config file (Enter keeps the shown one)
  local ex_a="/etc/apache2/sites-available/faveo-ssl.conf"
  [[ -d /etc/httpd ]] && ex_a="/etc/httpd/conf.d/faveo-ssl.conf"
  if [[ " ${WEB_SERVERS[*]} " == *" apache "* ]]; then
    [[ -n "$APACHE_PICK" ]] && echo -e "${FG_BLUE}${BOLD}==> Apache config file now: ${APACHE_PICK} (press Enter to keep it)${RESET}" >&2
    p="$(ask_site_file Apache "$ex_a" other)"
    [[ -n "$p" ]] && APACHE_PICK="$p"
  fi
  if [[ " ${WEB_SERVERS[*]} " == *" nginx "* ]]; then
    [[ -n "$NGINX_PICK" ]] && echo -e "${FG_BLUE}${BOLD}==> nginx config file now: ${NGINX_PICK} (press Enter to keep it)${RESET}" >&2
    p="$(ask_site_file nginx /etc/nginx/sites-available/faveo.conf other)"
    [[ -n "$p" ]] && NGINX_PICK="$p"
  fi
  set_docroot_from_picks

  # 3. Faveo folder
  tries=0
  while (( tries < 3 )); do
    tries=$(( tries + 1 ))
    echo -ne "${FG_BLUE}${BOLD}Faveo filesystem path (Enter = keep: ${FAVEO_DIR:-none}): ${RESET}" >&2
    read -r p </dev/tty || p=""
    [[ -z "$p" ]] && break
    p="${p%/}"
    if [[ -d "$p" ]]; then FAVEO_DIR="$p"; break; fi
    echo -e "${YELLOW}${BOLD}Folder not found: ${p}${RESET}" >&2
  done
}

confirm_server_details() {
  (( BANNER_ONLY == 1 )) && return 0
  banner_line "--------------------------------------------------------"
  step "Server details (please confirm before the script starts)"
  echo
  detect_web_server
  detect_php
  DETAILS_DONE=1
  detect_faveo_paths
  show_server_details
  echo
  if (( YES_FLAG == 1 )) || ! has_tty; then
    step "Using the detected details (not confirmed - running with -y or without a terminal)."
    echo
    return 0
  fi
  if ask_yes_no "Are these details correct?"; then
    DETAILS_CONFIRMED=1
  else
    echo
    edit_server_details
    DETAILS_CONFIRMED=1
    echo
    step "Details that will be used:"
    show_server_details
  fi
  echo
}

# Final summary printed at the end of the run.
print_summary() {
  echo
  banner_line "========================================================"
  banner_line "SUMMARY"
  banner_line "========================================================"
  step "OS         : ${OS_NAME}"
  step "Version    : ${OS_VERSION:-unknown}"
  if [[ "$UPDATE_STATUS" == FAILED* ]]; then
    echo -e "${YELLOW}${BOLD}[WARNING] Update : ${UPDATE_STATUS}${RESET}"
  else
    step "Update     : ${UPDATE_STATUS}"
  fi
  if [[ -n "$HELD_BACK" ]]; then
    echo -e "${YELLOW}${BOLD}[WARNING] These packages were held back (they need new dependencies). Review, then install with: sudo apt-get full-upgrade${RESET}"
    printf '%s\n' "$HELD_BACK" | sed '/^$/d; s/^/    - /'
  fi
  if [[ "$REBOOT_STATUS" == "REQUIRED" ]]; then
    echo -e "${YELLOW}${BOLD}[WARNING] Reboot     : REQUIRED - please reboot the server to finish the update${REBOOT_REASON:+ (${REBOOT_REASON% })}.${RESET}"
  elif [[ -n "$REBOOT_STATUS" ]]; then
    step "Reboot     : ${REBOOT_STATUS}"
  fi
  step "Autoclean  : ${CLEAN_STATUS}"
  step "Autoremove : ${AUTOREMOVE_STATUS}"
  if (( AUTOREMOVE_PENDING == 1 )); then
    echo -e "${YELLOW}${BOLD}[WARNING] These packages can be removed after review (${AUTOREMOVE_CMD}):${RESET}"
    printf '%s\n' "$AUTOREMOVE_LIST" | sed '/^$/d; s/^/    - /'
  fi
  print_os_status
  echo
  step "Performance (min ${MIN_VCPU} vCPU / ${MIN_RAM_GB} GB RAM, recommended ${REC_VCPU} vCPU / ${REC_RAM_GB} GB RAM):"
  print_performance
  echo
  print_hardening_summary
  echo
  print_health_summary
  echo
  step "Happy Black Friday 2026 from Faveo!"
}

# ---------- Run inside a screen session ----------
# The script is run inside "screen -S faveoblackfridayoffer" so it keeps
# running if the SSH connection drops. Reconnect with:
#   sudo screen -r faveoblackfridayoffer
SCREEN_NAME="faveoblackfridayoffer"
# The session belongs to root, so a normal user must reattach with sudo.
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
  REATTACH_CMD="sudo screen -r ${SCREEN_NAME}"
else
  REATTACH_CMD="screen -r ${SCREEN_NAME}"
fi

install_screen() {
  detect_pkg_manager
  step "screen is not installed - installing it (${PKG_MANAGER})..."
  case "$PKG_MANAGER" in
    apt-get)
      DEBIAN_FRONTEND=noninteractive apt-get install -y screen \
        || { apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y screen; }
      ;;
    dnf|yum)
      # On RHEL / Rocky / AlmaLinux 8+ screen comes from the EPEL repository.
      "$PKG_MANAGER" install -y screen \
        || { "$PKG_MANAGER" install -y epel-release && "$PKG_MANAGER" install -y screen; }
      ;;
  esac
}

start_in_screen() {
  # Already inside our screen session -> just continue.
  [[ -n "${FAVEO_IN_SCREEN:-}" ]] && return 0

  # Not possible without a terminal (cron, pipe) or a script file on disk.
  if ! has_tty || [[ -z "$SCRIPT_PATH" ]]; then
    echo -e "${YELLOW}${BOLD}[NOTE] Running without screen (no terminal or no script file).${RESET}"
    return 0
  fi

  if ! command -v screen >/dev/null 2>&1; then
    if ! install_screen || ! command -v screen >/dev/null 2>&1; then
      echo -e "${YELLOW}${BOLD}[WARNING] Could not install screen - running without it. Do not close the SSH session until the script finishes.${RESET}"
      return 0
    fi
    step "screen installed."
  fi

  # A previous run is still going (e.g. SSH dropped) -> reattach to it.
  local sessions
  sessions="$(screen -ls 2>/dev/null || true)"
  if grep -q "[0-9]\.${SCREEN_NAME}[[:space:]]" <<<"$sessions"; then
    step "Screen session '${SCREEN_NAME}' is already running - reattaching to it..."
    exec screen -d -r "$SCREEN_NAME"
  fi

  step "Starting screen session '${SCREEN_NAME}'..."
  step "If your SSH connection drops, log in again and run: ${REATTACH_CMD}"
  sleep 2
  # Run this script inside screen. When it ends, wait for Enter so the
  # output and SUMMARY stay visible before the screen session closes.
  exec screen -S "$SCREEN_NAME" bash -c '
    FAVEO_IN_SCREEN=1 bash "$0" "$@"
    rc=$?
    echo
    read -r -p "Script finished (exit code $rc). Press Enter to close the screen session... " _
    exit $rc
  ' "$SCRIPT_PATH" "${SCRIPT_ARGS[@]+"${SCRIPT_ARGS[@]}"}"
}

start_in_screen

show_banner

# ---------- First question: does the user know the server details? ----------
# Step 3 changes the Faveo web server config, so the person running the script
# must know which web server, document root and config file Faveo uses.
ask_known_details() {
  (( BANNER_ONLY == 1 || YES_FLAG == 1 )) && return 0
  has_tty || return 0
  echo -e "${YELLOW}${BOLD}Before we start, please make sure you know these details of this Faveo server:${RESET}"
  echo -e "${YELLOW}${BOLD}  1. Which web server is running Faveo (Apache or nginx)${RESET}"
  echo -e "${YELLOW}${BOLD}  2. The Faveo filesystem path    (e.g. /var/www/faveo)${RESET}"
  echo -e "${YELLOW}${BOLD}  3. The web server config file   (e.g. /etc/apache2/sites-available/faveo-ssl.conf${RESET}"
  echo -e "${YELLOW}${BOLD}                                   or /etc/nginx/sites-available/faveo.conf)${RESET}"
  echo
  if ask_yes_no "Do you know the web server, the Faveo filesystem path and the web server config file path?"; then
    echo
    return 0
  fi
  echo
  echo -e "${YELLOW}${BOLD}Please find these details first, then run the script again. Nothing was changed.${RESET}"
  echo "How to find them:"
  echo "  Web server  : systemctl status apache2 nginx      (RHEL/Rocky/Alma: httpd instead of apache2)"
  echo "  Config file : apache2ctl -S                        (RHEL: httpd -S)   /   nginx -T | grep 'configuration file'"
  echo "  Faveo path  : grep -R 'DocumentRoot' /etc/apache2/sites-enabled/   (RHEL: /etc/httpd/conf.d/)"
  echo "                grep -R ' root ' /etc/nginx/sites-enabled/ /etc/nginx/conf.d/"
  exit 0
}
ask_known_details

detect_os
check_os_version
step "Detected OS: ${OS_NAME} (version ${OS_VERSION:-unknown})"
print_os_status
echo
confirm_server_details

# Ask one question before updating. -y skips the question.
# On "yes" the package manager runs with -y, so there are no further prompts.
confirm_update() {
  [[ -n "$AUTO_YES" ]] && return 0
  local answer=""
  if [[ -r /dev/tty ]] && { true </dev/tty; } 2>/dev/null; then
    echo -ne "${FG_BLUE}${BOLD}Do you want to execute the system update now? [y/N]: ${RESET}"
    read -r answer </dev/tty || answer=""
  else
    echo -e "${YELLOW}${BOLD}No terminal to ask for confirmation. Re-run with -y to update without asking.${RESET}"
    return 2
  fi
  case "$answer" in
    y|Y|yes|YES|Yes) AUTO_YES="-y"; return 0 ;;
    *) return 1 ;;
  esac
}

CLEAN_STATUS="skipped"
HELD_BACK=""
REBOOT_STATUS=""
REBOOT_REASON=""
AUTOREMOVE_STATUS="skipped"
AUTOREMOVE_PENDING=0
AUTOREMOVE_LIST=""
AUTOREMOVE_CMD=""

if [[ $BANNER_ONLY -eq 1 ]]; then
  UPDATE_STATUS="skipped (--banner-only)"
else
  banner_line "--------------------------------------------------------"
  step "Step 1: OS update"
  echo
  rc=0
  confirm_update || rc=$?
  echo
  if [[ $rc -eq 0 ]]; then
    if run_updates; then
      UPDATE_STATUS="completed"
      run_cleanup
    else
      echo
      echo -e "${YELLOW}${BOLD}[WARNING] The update failed (see the output above). Continuing with the other checks.${RESET}"
      UPDATE_STATUS="FAILED - see the output above"
    fi
    check_reboot
  elif [[ $rc -eq 2 ]]; then
    step "Update skipped. No changes were made."
    UPDATE_STATUS="skipped (no terminal - use -y)"
  else
    step "Update cancelled. No changes were made."
    UPDATE_STATUS="skipped (you answered no)"
  fi
fi

echo
banner_line "--------------------------------------------------------"
step "Step 2: Performance check"
step "Minimum: ${MIN_VCPU} vCPU / ${MIN_RAM_GB} GB RAM | Recommended: ${REC_VCPU} vCPU / ${REC_RAM_GB} GB RAM | Storage warning above ${DISK_USAGE_LIMIT}%"
echo
check_performance
print_performance

echo
banner_line "--------------------------------------------------------"
step "Step 3: Server hardening"
echo
step3_hardening

# ---------- Step 4: Faveo health check ----------
if [[ $BANNER_ONLY -ne 1 ]]; then
  echo
  banner_line "--------------------------------------------------------"
  step "Step 4: Faveo health check (all checks)"
  echo
fi
step4_health_check

# ---------- Summary: show it and save it next to the script ----------
SUMMARY_FILE="${SCRIPT_DIR}/faveo-black-friday-offer-summary-$(date +%Y%m%d-%H%M%S).txt"
SUMMARY_TEXT="$(print_summary)"
printf '%s\n' "$SUMMARY_TEXT"
if {
     echo "Faveo Helpdesk - server check summary"
     echo "Date   : $(date '+%Y-%m-%d %H:%M:%S %Z')"
     echo "Server : $(hostname 2>/dev/null || echo unknown)"
     printf '%s\n' "$SUMMARY_TEXT" | sed 's/\x1b\[[0-9;]*m//g; s/[[:space:]]*$//'
     if [[ -n "$HC_LOG" && -s "$HC_LOG" ]]; then
       echo
       echo "========================================================"
       echo "FAVEO HEALTH CHECK - FULL LOG"
       echo "========================================================"
       sed 's/\x1b\[[0-9;]*m//g; s/[[:space:]]*$//' "$HC_LOG"
     fi
   } > "$SUMMARY_FILE" 2>/dev/null; then
  # same owner as the folder, so the user can open/delete it without sudo
  chown --reference="$SCRIPT_DIR" "$SUMMARY_FILE" 2>/dev/null || true
  echo
  step "Summary saved to: ${SUMMARY_FILE}"
else
  echo
  echo -e "${YELLOW}${BOLD}[WARNING] Could not save the summary to ${SCRIPT_DIR} (no write permission).${RESET}"
fi

# ---------- Ask to remove this script before exit ----------
if [[ -n "$SCRIPT_PATH" ]]; then
  echo
  if (( YES_FLAG == 1 )) || ! has_tty; then
    step "Script kept: ${SCRIPT_PATH}"
  elif ask_yes_no "Do you want to remove this script (${SCRIPT_PATH}) now? The summary file is kept."; then
    rm -f -- "$SCRIPT_PATH"
    step "Script removed: ${SCRIPT_PATH}"
  else
    step "Script kept: ${SCRIPT_PATH}"
  fi
fi

#!/usr/bin/env bash
# OS update for the Ship Date Engine server (RHEL 9 / dnf).
#
# Usage: ./os_update.sh [options]
#   --check       only list available updates, change nothing
#   --security    limit to security updates
#   --autoremove  also run 'dnf autoremove' after upgrading
#   --reboot      reboot automatically if the update requires it
#
# Env overrides: HEALTH_HOST, HEALTH_PORT, SERVICE, LOG_FILE
set -euo pipefail

SERVICE="${SERVICE:-ship-date-engine}"
HEALTH_HOST="${HEALTH_HOST:-shipdata.kaytheon.com}"
HEALTH_PORT="${HEALTH_PORT:-443}"
LOG_FILE="${LOG_FILE:-$HOME/os_update.log}"
LOCK_FILE="/tmp/ship-date-engine-os-update.lock"
MIN_BOOT_FREE_MB=100

CHECK_ONLY=0
SECURITY=0
AUTOREMOVE=0
AUTO_REBOOT=0

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; }

for arg in "$@"; do
    case "$arg" in
        --check) CHECK_ONLY=1 ;;
        --security) SECURITY=1 ;;
        --autoremove) AUTOREMOVE=1 ;;
        --reboot) AUTO_REBOOT=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

exec > >(tee -a "$LOG_FILE") 2>&1
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }
die() { log "ERROR: $*"; exit 1; }

exec 9>"$LOCK_FILE"
flock -n 9 || die "another os_update.sh run is in progress"

health_check() {
    # The public hostname doesn't resolve back to this host (no hairpin NAT), so pin it to localhost.
    local url="https://${HEALTH_HOST}:${HEALTH_PORT}/health"
    for _ in $(seq 1 10); do
        if curl -sf --max-time 5 --resolve "${HEALTH_HOST}:${HEALTH_PORT}:127.0.0.1" -o /dev/null "$url"; then
            return 0
        fi
        sleep 3
    done
    return 1
}

log "=== OS update started (kernel $(uname -r)) ==="
sudo -v || die "sudo access is required"

dnf_scope=()
[[ $SECURITY -eq 1 ]] && dnf_scope=(--security)

log "Checking for available updates${dnf_scope[*]:+ (security only)}"
set +e
sudo dnf check-update --refresh "${dnf_scope[@]}"
status=$?
set -e

case $status in
    0) log "System is already up to date."; exit 0 ;;
    100) ;;
    *) die "dnf check-update failed (exit $status)" ;;
esac

if [[ $CHECK_ONLY -eq 1 ]]; then
    log "Updates are available. Run without --check to install."
    exit 0
fi

boot_free=$(df -m --output=avail /boot | tail -1 | tr -d ' ')
log "/boot free space: ${boot_free}MB"
if (( boot_free < MIN_BOOT_FREE_MB )); then
    log "/boot is low on space; removing old kernels (the running kernel is kept)"
    sudo dnf remove --oldinstallonly -y || log "No old kernels to remove"
    boot_free=$(df -m --output=avail /boot | tail -1 | tr -d ' ')
    (( boot_free < MIN_BOOT_FREE_MB )) && log "WARNING: /boot still has only ${boot_free}MB free; the kernel update may fail"
fi

log "Installing updates"
sudo dnf upgrade -y "${dnf_scope[@]}" || die "dnf upgrade failed"

txn_id=$(sudo dnf history list 2>/dev/null | awk '$1 ~ /^[0-9]+$/ {print $1; exit}')
[[ -n "$txn_id" ]] && log "dnf transaction $txn_id applied (undo with: sudo dnf history undo $txn_id)"

if [[ $AUTOREMOVE -eq 1 ]]; then
    log "Removing unneeded packages"
    sudo dnf autoremove -y
fi

log "Checking whether a reboot is required"
set +e
sudo needs-restarting -r >/dev/null
reboot_status=$?
set -e

case $reboot_status in
    0) reboot_needed=0 ;;
    1) reboot_needed=1 ;;
    *) reboot_needed=0; log "WARNING: needs-restarting failed (exit $reboot_status); reboot status unknown" ;;
esac

if [[ $reboot_needed -eq 1 ]]; then
    if [[ $AUTO_REBOOT -eq 1 ]]; then
        log "Reboot required; rebooting now ($SERVICE.service starts automatically on boot)"
        sudo systemctl reboot
        exit 0
    fi
    log "REBOOT REQUIRED. Run: sudo reboot (or rerun with --reboot)"
else
    stale=$(sudo needs-restarting -s 2>/dev/null | grep -v '^$' || true)
    if grep -qx "${SERVICE}.service" <<<"$stale"; then
        log "Restarting $SERVICE (it uses updated libraries)"
        sudo systemctl restart "$SERVICE"
        stale=$(grep -vx "${SERVICE}.service" <<<"$stale" || true)
    fi
    [[ -n "$stale" ]] && { log "Other services using updated libraries (restart when convenient):"; echo "$stale"; }
fi

log "Verifying web app health"
if health_check; then
    log "OK: Ship Date Engine is healthy."
else
    die "web app not healthy at https://${HEALTH_HOST}:${HEALTH_PORT}/health; check: systemctl status $SERVICE"
fi

log "=== OS update finished ==="

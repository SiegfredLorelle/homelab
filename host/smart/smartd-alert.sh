#!/usr/bin/env bash
# Disk health alerts via healthchecks.io.
#   daily  -> called by cron: ping OK if both disks pass, else fail with the reasons
#   (none) -> called by smartd (-M exec) when it detects a problem: fail
# The ping URL lives in /etc/smart-healthcheck.env (root-only, not in git).
set -euo pipefail
source /etc/smart-healthcheck.env

D10=/dev/disk/by-id/ata-HGST_HUS728T8TALE6L4_VRGVDSPK   # backup drive (USB)

ping() { curl -fsS -m 10 --retry 3 -o /dev/null "$@"; }

case "${1:-}" in
  daily)
    problems=()

    # System SSD
    out=$(smartctl -H /dev/sda || true)
    grep -q PASSED <<<"$out" || problems+=("/dev/sda (system SSD): smartctl -H did not report PASSED")

    # Backup drive: don't wake it if asleep (smartd checks it at least every ~12 h)
    if [[ ! -e $D10 ]]; then
      problems+=("backup drive (D10) is not connected")
    else
      out=$(smartctl -n standby -H -d sat "$D10" || true)
      grep -q -e PASSED -e STANDBY <<<"$out" || problems+=("backup drive (D10): smartctl -H did not report PASSED")
    fi

    if (( ${#problems[@]} )); then
      ping --data-raw "$(printf '%s\n' "${problems[@]}")" "$HC_URL/fail"
    else
      ping "$HC_URL"
    fi
    ;;
  *)
    ping --data-raw "${SMARTD_MESSAGE:-smartd reported a problem on ${SMARTD_DEVICE:-unknown}}" "$HC_URL/fail"
    ;;
esac

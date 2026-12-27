#!/usr/bin/env bash
# Nightly backup of the homelab.
#   /srv/apps (compose, .env, all data dirs) + host configs
#   -> local restic repo on the D10 (/mnt/backup/restic)
#   -> copied up to Backblaze B2.
# Pi-hole and Uptime Kuma are stopped briefly so their SQLite DBs copy cleanly.
# Status -> healthchecks.io (nuc-backup); failures also -> ntfy.
# Secrets (repo password, B2 key) live in /etc/restic/*, not in git.
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

APPS=/srv/apps
LOCAL_REPO=/mnt/backup/restic
B2_REPO='b2:sieg-nuc-backup-rjA6TIGXGcEozbLyv6PRaxDw:restic'
PW=/etc/restic/password
export RESTIC_PASSWORD_FILE="$PW"

# B2 credentials (required)
source /etc/restic/b2.env
export B2_ACCOUNT_ID B2_ACCOUNT_KEY
# Alert URLs (optional: HC_URL, NTFY_URL)
source /etc/restic/backup.env 2>/dev/null || true

STOP_SERVICES=(pihole uptime-kuma vaultwarden couchdb)
CRON_DUMP=/var/backups/crontabs
BACKUP_PATHS=(/srv/apps /etc/cloudflared /home/asdasd/.cloudflared /etc/smart-healthcheck.env "$CRON_DUMP")

hc()     { [[ -n "${HC_URL:-}" ]] && curl -fsS -m 10 --retry 3 -o /dev/null "$@" || true; }
notify() { [[ -n "${NTFY_URL:-}" ]] && curl -fsS -m 10 -H "Title: NUC backup FAILED" -H "Priority: high" -H "Tags: warning,floppy_disk" -d "$1" "$NTFY_URL" >/dev/null 2>&1 || true; }

fail() {
  trap - ERR
  local msg="$1"
  echo "FAIL: $msg" >&2
  hc --data-raw "$msg" "$HC_URL/fail"
  notify "$msg"
  (cd "$APPS" && docker compose start "${STOP_SERVICES[@]}") >/dev/null 2>&1 || true
  exit 1
}

# Wake the backup drive (this USB enclosure can be slow to spin up) and confirm the repo is readable.
# Try a few times; if it won't wake, fail now -- before stopping any service -- so there is no DNS downtime.
wake_drive() {
  for i in 1 2 3; do
    timeout 60 cat "$LOCAL_REPO/config" >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

trap 'fail "backup.sh error near line $LINENO"' ERR

hc "$HC_URL/start"

# Preflight: mounted, awake, repo readable -- all before touching services.
mountpoint -q /mnt/backup || fail "backup drive /mnt/backup is not mounted"
wake_drive || fail "backup drive did not wake / repo unreadable"

# Capture the schedules too.
mkdir -p "$CRON_DUMP"
crontab -l -u root   > "$CRON_DUMP/root.cron"   2>/dev/null || true
crontab -l -u asdasd > "$CRON_DUMP/asdasd.cron" 2>/dev/null || true

# Stop the SQLite-backed services for a consistent copy.
cd "$APPS"
docker compose stop "${STOP_SERVICES[@]}"

# Back up to the local drive (fast), capturing the exit code even on failure.
set +e
restic -r "$LOCAL_REPO" backup --tag nuc "${BACKUP_PATHS[@]}"
rc=$?
set -e

# Always bring the services back, whatever happened.
docker compose start "${STOP_SERVICES[@]}"
[[ $rc -eq 0 ]] || fail "restic backup to local drive failed (rc=$rc)"

# Copy the new snapshot up to B2 (no downtime).
restic -r "$B2_REPO" copy --from-repo "$LOCAL_REPO" --from-password-file "$PW"

# Retention on both repos: 7 daily, 4 weekly, 12 monthly.
for repo in "$LOCAL_REPO" "$B2_REPO"; do
  restic -r "$repo" forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --tag nuc
done

hc "$HC_URL"
echo "backup OK"

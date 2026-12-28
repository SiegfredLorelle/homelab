# Backups

Nightly, encrypted, off-site backups of the homelab using [restic](https://restic.net/).

## What's backed up
- `/srv/apps` — the whole repo: compose file, `.env`, and all app data dirs (`pihole/data`, `uptime-kuma/data`, `caddy/data`, `vaultwarden/data`, `couchdb/data`, …)
- `/etc/cloudflared` — cloudflared service config
- `/home/asdasd/.cloudflared` — Cloudflare tunnel credentials (`<tunnel>.json`, `cert.pem`)
- `/etc/smart-healthcheck.env` — smartd alert config
- `/var/backups/crontabs` — root + user crontab dumps (written by the script each run)

**Not** backed up: `/etc/restic/` (repo password, B2 key). Those are the keys *to* the backup, so they live in Bitwarden instead.

## Where
Two independent restic repos, same encryption password:

| Repo | Location | Purpose |
|------|----------|---------|
| Local | `/mnt/backup/restic` (WD_BLACK D10, HGST 8 TB) | fast, on-site |
| Off-site | `b2:sieg-nuc-backup-rjA6TIGXGcEozbLyv6PRaxDw:restic` (Backblaze B2, EU Central) | disaster recovery |

Each night: stop Pi-hole, Uptime Kuma, Vaultwarden and CouchDB → back up to local → restart them → `restic copy` local → B2 → prune both. The two databases (Vaultwarden, CouchDB) are stopped during the snapshot so their files are captured consistently, not mid-write.

## Secrets (Bitwarden, NOT git)

| Item | Bitwarden item | On disk (root-only) |
|------|----------------|---------------------|
| restic encryption password | `restic — NUC backup` | `/etc/restic/password` |
| B2 application key | `Backblaze B2 — restic-nuc key` | `/etc/restic/b2.env` |
| healthchecks + ntfy URLs | — | `/etc/restic/backup.env` |

**Lose the restic password and every backup is permanently unreadable — there is no recovery.** Keep the Bitwarden copy plus one copy outside the NUC (Bitwarden is itself backed up *by* the NUC, so the only copy must not live inside what it protects).

## Schedule & retention
- Nightly at **03:00 Asia/Manila** (root crontab → `host/backup/backup.sh`, logged to `/var/log/nuc-backup.log`).
- Retention, both repos: **7 daily, 4 weekly, 12 monthly**.

## Monitoring
- healthchecks.io check **`nuc-backup`** (`0 3 * * *`, Asia/Manila, 1 h grace) → email + ntfy on a missed or failed run.
- On failure the script also posts the reason to ntfy (if `NTFY_URL` is set in `/etc/restic/backup.env`).

## The backup drive
- WD_BLACK D10 enclosure, HGST Ultrastar HC320 8 TB, USB, mounted at `/mnt/backup` (`fstab`, `nofail`).
- `hd-idle` spins it down after 10 min idle; `smartd` monitors health.
- The enclosure can be slow to wake, so the script's `wake_drive()` reads the repo config (3 tries × 60 s) **before** stopping any service — a stuck wake fails fast and alerts instead of hanging with DNS down.

## Run a backup manually
```bash
sudo /srv/apps/host/backup/backup.sh
```

## Restore
List snapshots:
```bash
sudo restic -r /mnt/backup/restic --password-file /etc/restic/password snapshots
```
Latest, from the local drive:
```bash
sudo restic -r /mnt/backup/restic --password-file /etc/restic/password restore latest --target /tmp/restore
```
From B2 (if the local drive is gone):
```bash
sudo bash -c 'set -a; source /etc/restic/b2.env; set +a; \
  restic -r b2:sieg-nuc-backup-rjA6TIGXGcEozbLyv6PRaxDw:restic \
  --password-file /etc/restic/password restore latest --target /tmp/restore'
```
Single path: add `--include /srv/apps/.env`. Restores write decrypted secrets — delete the restore folder afterwards.

## Integrity checks
- Quick (structure): `sudo restic -r /mnt/backup/restic --password-file /etc/restic/password check`
- **Monthly**, deep (re-reads data): add `--read-data` (slow over B2 — prefer the local repo).

## Full rebuild
See [rebuild.md](rebuild.md): install Docker + restic, restore `/etc/restic/*` from Bitwarden, restore the latest B2 snapshot, `docker compose up -d`.

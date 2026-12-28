# Monitoring

Two layers, each covering the other's blind spot:

| Layer | Answers | Alerts within |
| --- | --- | --- |
| **healthchecks.io** (outside) | Is the NUC alive and online? Is its disk healthy? | ~15 minutes (disk: instant on failure) |
| **Uptime Kuma** (on the NUC) | Is each app working? | ~3 minutes |

Uptime Kuma keeps its settings in its database, not in git. Until backups exist, this page is how to recreate them.

## healthchecks.io

Alerts: email + **ntfy** push (priority high for down, default for up). Ping URLs stay out of git — anyone holding one could send fake "alive" pings.

### Whole-box heartbeat: `nuc`

- Period: **5 minutes**, grace: **10 minutes**
- Pinged by the user crontab — see `host/crontab.example`

### Disk health: `nuc-disk`

- Period: **1 day**, grace: **2 hours**
- `smartd` watches `/dev/sda` (short self-test daily 02:00, long Sundays 03:00) and runs `host/smart/smartd-alert.sh` on any problem → instant **fail** ping
- Cron runs the same script daily at 09:00 → **OK** ping if `smartctl -H` reports PASSED
- Ping URL in `/etc/smart-healthcheck.env` (root-only, not in git)
- Drive: BIWIN 64 GB SATA SSD. `Power_On_Hours` is unreliable on this model; watch reallocated sectors, uncorrectable errors, and wear leveling instead

## Uptime Kuma

Version 2, SQLite database, data in `uptime-kuma/data/` (gitignored).
Reachable only over Tailscale at `https://status.lab.sieg.dev`, with `https://<nuc>.<tailnet>.ts.net:3001` as a fallback (see `host/tailscale-serve.sh`).
The container has a fixed IP, `172.30.0.10`, so Pi-hole's Query Log shows its DNS checks as `uptime-kuma`.

### Notification

| Setting | Value |
| --- | --- |
| Type | Email (SMTP) |
| Friendly name | Personal Gmail |
| Host / port | `smtp.gmail.com` / `587`, None / STARTTLS |
| Username | Gmail address |
| Password | Google **app password** (kept in the password manager) |
| Default enabled | Yes, and applied to all existing monitors |

Switch this to the new provider's SMTP server when email moves off Gmail, then revoke the app password.

A second notification, **ntfy (phone)**, sends push alerts:

| Setting | Value |
| --- | --- |
| Type | ntfy |
| Server URL | `https://ntfy.sh` |
| Topic | random `sieg-lab-…` name, kept in the password manager — never in git (anyone with it can read and send alerts) |
| Priority | 3 (DOWN events: 4) |
| Default enabled | Yes, and applied to all existing monitors |

**Phone:** ntfy app (Google Play, by Philipp C. Heckel), subscribed to the topic on ntfy.sh; instant delivery in doze mode off.
ntfy.sh is used (not self-hosted) so "NUC is down" alerts still arrive when the NUC is off.

### Monitors

All monitors: heartbeat interval **60 s**, retries **2**, retry interval **60 s** (mail DNS monitors: **300 s**).

| Name | Type | Target | Extra |
| --- | --- | --- | --- |
| Personal Website (public) | HTTP(s) - Keyword | `https://sieg.dev` | Keyword from the page title; certificate expiry and domain expiry notifications on |
| viralab site (public) | HTTP(s) - Keyword | `https://viralab.sieg.dev/privacy/` | Keyword `privacy policy` (page title); checks the hostname route and the tunnel entry. Domain expiry off (covered by the `sieg.dev` monitor) |
| Caddy (internal) | HTTP(s) | `http://caddy:8081` | Uses the Docker service name, not `127.0.0.1` |
| Pi-hole (DNS) | DNS | `github.com` via resolver `pihole`, port 53 | Containers can't reach `100.115.71.107` (ufw blocks the Docker bridge), so it uses the service name. Domain expiry off |
| Lab HTTPS (certificate) | HTTP(s) | `https://status.lab.sieg.dev` | Certificate expiry on, domain expiry off. Reaches Caddy through Docker network aliases on the `caddy` service, since containers can't resolve `lab.sieg.dev` or reach the Tailscale IP |
| Dashboard (lab.sieg.dev) | HTTP(s) | `https://lab.sieg.dev` | Certificate expiry on (covers the separate `lab.sieg.dev` certificate), domain expiry off. Via the `lab.sieg.dev` Docker alias on Caddy |
| Unbound (encrypted DNS) | DNS | `github.com` via resolver `172.30.0.53`, port 53 | Pi-hole's upstream; forwards to Quad9 over DNS-over-TLS. Fixed IP on the compose network. Domain expiry off |
| Mail MX (sieg.dev) | DNS | `sieg.dev` MX via resolver `1.1.1.1`, every 300 s | Alerts if the mail delivery (MX) records disappear or stop resolving (checks public DNS, not Pi-hole). Domain expiry off |
| Mail DKIM (Resend) | DNS | `resend._domainkey.sieg.dev` TXT via `1.1.1.1`, every 300 s | Alerts if Resend's signing record disappears. Domain expiry off |
| Vaultwarden | HTTP(s) | `http://vaultwarden:80/alive` | Service health only (not the public route); the `*.lab.sieg.dev` cert is covered by **Lab HTTPS**. Domain expiry off |
| CouchDB (Obsidian sync) | HTTP(s) | `http://couchdb:5984/` | Obsidian LiveSync backend. Accepted status `200-299,401` — `require_valid_user=true` returns 401, which still proves CouchDB is answering. Domain expiry off |

**Status page `lab`** (slug `lab`) lists every monitor. Homepage's Uptime Kuma widget reads it, so add new monitors to it too.

If only the public monitor fails, the problem is the tunnel or Cloudflare. If both fail, Caddy is down.

When you add a monitor, add a row here in the same commit.

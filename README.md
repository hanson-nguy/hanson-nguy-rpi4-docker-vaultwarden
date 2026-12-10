# rpi4-docker

Docker Compose setup for a Raspberry Pi 4 running:

| Service | Folder | Port(s) | What it does |
|---|---|---|---|
| **Nginx Proxy Manager** | `nginx/` | 80, 443, 81 (admin UI) — host network | Reverse proxy + Let's Encrypt certificates |
| **GoAccess** | `nginx/` | 7880 | Web dashboard for NPM access logs |
| **Vaultwarden** | `vaultwarden/` | 127.0.0.1:3012 | Self-hosted Bitwarden-compatible password manager |

Traffic flow: `https://vault.<your-domain>` → NPM (443) → `127.0.0.1:3012` → Vaultwarden.

```
docker/
├── nginx/
│   ├── docker-compose.yml
│   ├── .env.example        # copy to .env
│   └── data/               # NPM database, certs, logs   (NOT in git)
├── vaultwarden/
│   ├── docker-compose.yml
│   ├── .env.example        # copy to .env
│   └── vw-data/            # vault DB, RSA key, attachments (NOT in git)
├── scripts/
│   ├── backup.sh                 # backup + copy to RPi5
│   ├── backup.env.example        # copy to backup.env
│   ├── install-backup-timer.sh   # installs the daily systemd timer
│   └── systemd/                  # .service + .timer units
└── rpi5/                         # runs ON the RPi5: snapshot job + installer
```

> **Git only holds configuration.** Every folder that contains data or secrets
> (`nginx/data/`, `vaultwarden/vw-data/`, `.env`, `scripts/backup.env`, `backups/`) is git-ignored.
> To move an *existing* install you need a backup archive, not just this repo.

---

## 1. Fresh install on a new machine

### Prerequisites

```bash
# Docker + Compose plugin (Raspberry Pi OS / Debian / Ubuntu)
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER     # log out/in afterwards to use docker without sudo
docker compose version            # should print v2.x
```

Ports 80 and 443 must be free on the host (NPM uses host networking).

### Clone and configure

```bash
git clone git@github.com:hanson-nguy/hanson-nguy-rpi4-docker-vaultwarden.git ~/docker
cd ~/docker

cp nginx/.env.example nginx/.env
cp vaultwarden/.env.example vaultwarden/.env
chmod 600 nginx/.env vaultwarden/.env
```

Edit `vaultwarden/.env`:

- `DOMAIN` — the HTTPS URL you'll use, e.g. `https://vault.example.com`
- `ADMIN_TOKEN` — generate an Argon2 hash and paste it **in single quotes**:
  ```bash
  docker run --rm -it vaultwarden/server /vaultwarden hash
  ```
  The password you type here is what you enter on `https://<DOMAIN>/admin`.
- `SIGNUPS_ALLOWED` — set `true` only long enough to create your account, then back to `false`
  (or leave it `false` and invite users from the admin page).

Edit `nginx/.env`: initial NPM admin login and GoAccess basic-auth credentials.

### Start

```bash
cd ~/docker/nginx       && docker compose up -d
cd ~/docker/vaultwarden && docker compose up -d
```

### Configure Nginx Proxy Manager

1. Open `http://<host-ip>:81`, log in with the initial credentials, and change them right away.
2. **Hosts → Proxy Hosts → Add**:
   - Domain: `vault.example.com`
   - Scheme `http`, Forward host `127.0.0.1`, port `3012`
   - Enable **Websockets Support** and **Block Common Exploits**
   - SSL tab: request a Let's Encrypt cert using a **DNS Challenge** with provider
     **Cloudflare** (paste a Cloudflare API token with *Zone → DNS → Edit*), then enable
     **Force SSL** and **HTTP/2**. The DNS challenge is needed because the site is
     only reachable over Tailscale, so Let's Encrypt can't reach it over HTTP.
3. Visit `https://vault.example.com`, create your account, then disable signups.

### DNS / remote access (Tailscale only)

The vault is **not exposed to the internet**. In Cloudflare DNS, `vault.<domain>`
is an `A` record pointing at the RPi4's **Tailscale IP** (`100.x.y.z`, from
`tailscale ip -4`), so only devices on your tailnet can reach it.

```bash
curl -fsSL https://tailscale.com/install.sh | sh && sudo tailscale up
tailscale ip -4      # put this IP in the Cloudflare A record (DNS only, not proxied)
```

No router port-forwarding is needed. Never forward 81 (NPM admin) or 7880 (GoAccess).

---

## 2. Migrating an existing install (restore from backup)

```bash
git clone git@github.com:hanson-nguy/hanson-nguy-rpi4-docker-vaultwarden.git ~/docker
cd ~/docker

# copy a backup archive over from the RPi5 (or wherever it lives)
scp rpi5:/srv/backups/rpi4-docker/rpi4-docker-YYYYMMDD-HHMMSS.tar.gz /tmp/

# restores vaultwarden/vw-data, vaultwarden/.env, nginx/data, nginx/.env
sudo tar -xzf /tmp/rpi4-docker-*.tar.gz -C ~/docker

cd nginx       && docker compose up -d && cd ..
cd vaultwarden && docker compose up -d && cd ..
```

Then update the Cloudflare `A` record to the new machine's Tailscale IP
(`tailscale ip -4`). Certificates, proxy
hosts, and every vault account come back exactly as they were.

---

## 3. Where secrets live

| Secret | Location | Notes |
|---|---|---|
| Vaultwarden admin token | `vaultwarden/.env` (`ADMIN_TOKEN`) | Should be an Argon2 hash, not plaintext |
| Vault contents (your passwords) | `vaultwarden/vw-data/db.sqlite3` | End-to-end encrypted with your **master password** |
| Your master password | **Nowhere** — only in your head | Server stores only a hash. Lose it = lose the vault. |
| Login-token signing key | `vaultwarden/vw-data/rsa_key.pem` | Regenerated if missing (just logs everyone out) |
| NPM admin login | `nginx/data/npm_data/database.sqlite` | bcrypt hash; initial value from `nginx/.env` |
| NPM JWT keys | `nginx/data/npm_data/keys.json` | |
| TLS certs + Let's Encrypt account | `nginx/data/npm_letsencrypt/` | Can be re-issued, but backing up avoids rate limits |
| GoAccess basic auth | `nginx/.env` | |
| Cloudflare API token (DNS challenge) | `nginx/data/npm_letsencrypt/credentials/` | Needed to renew the cert every ~60–90 days |

**Recommended:** save the admin token, NPM admin login, GoAccess password and
Cloudflare API token as a Secure Note in Vaultwarden itself. The one thing that must
*not* live only in the vault is the **master password** (and your 2FA recovery
code) — keep those on paper somewhere safe, otherwise a dead SD card locks
you out of everything.

---

## 4. Backups (to the RPi5)

`scripts/backup.sh` stops Vaultwarden for a few seconds (so SQLite is
consistent), tars up all data + `.env` files into `backups/`, prunes archives
older than `KEEP_DAYS`, and rsyncs the folder to the RPi5.

It runs automatically every day at ~03:30 via a **systemd timer**
(`scripts/systemd/`). The timer is `Persistent`, so if the Pi was off at 03:30
the backup runs right after boot.

### How it's protected

```
RPi4  03:30  backup.sh --rsync--> RPi5:/srv/backups/rpi4-docker            (landing, owned by hansonng)
RPi5  05:00  snapshot job  -----> RPi5:/srv/backups/rpi4-docker-snapshots  (root-only, 90 days)
```

- The RPi4 logs in with a **dedicated, passphrase-less key** (`~/.ssh/rpi5_backup`,
  SSH alias `rpi5-backup`). On the RPi5 that key is locked in `authorized_keys`
  to `rrsync -wo /srv/backups/rpi4-docker`: it can only *write* into the landing
  folder -- no shell, no reading, no access anywhere else.
- Once a day the RPi5 (as root) checks each new archive with `gzip -t` and copies
  it into the root-only snapshot folder. Existing snapshots are never
  overwritten. Retention is 90 days, but the newest 14 are always kept.
- The snapshot job **fails** (`systemctl --failed`) if the newest snapshot is
  more than 3 days old, so you notice when the RPi4 stops sending.
- So if the RPi4 is ever compromised, it can wipe the landing folder but not the
  snapshots. Keep your normal `~/.ssh/id_ed25519` passphrase-protected, because
  that key *does* have full shell access to the RPi5.

### One-time setup

```bash
# 1. On the RPi4: SSH access + a dedicated backup key
ssh-copy-id rpi5                                   # normal login (Host entry in ~/.ssh/config)
ssh-keygen -t ed25519 -N "" -C rpi4-docker-backup -f ~/.ssh/rpi5_backup
cat >> ~/.ssh/config <<'CFG'
Host rpi5-backup
    HostName <rpi5 tailscale ip>
    User hansonng
    IdentityFile ~/.ssh/rpi5_backup
    IdentitiesOnly yes
CFG

# 2. Install the RPi5 side (landing folder, restricted key, snapshot timer)
scp -r rpi5 rpi5:rpi4-backup-setup
ssh -t rpi5 "sudo ~/rpi4-backup-setup/install.sh '$(cat ~/.ssh/rpi5_backup.pub)'"

# 3. Install the RPi4 side
cp scripts/backup.env.example scripts/backup.env && chmod 600 scripts/backup.env
sudo ./scripts/install-backup-timer.sh
sudo systemctl start rpi4-docker-backup.service    # first run, right now
```

### Restoring from a snapshot

```bash
ssh -t rpi5 'sudo ls -lt /srv/backups/rpi4-docker-snapshots | head'
ssh -t rpi5 'sudo cat /srv/backups/rpi4-docker-snapshots/rpi4-docker-YYYYMMDD-HHMMSS.tar.gz' > /tmp/restore.tar.gz
```
Then follow section 2.

### Checking on it

```bash
systemctl list-timers rpi4-docker-backup.timer        # next/last run
systemctl status rpi4-docker-backup.service            # last result
journalctl -u rpi4-docker-backup.service -n 50         # output
ssh -t rpi5 'sudo systemctl status rpi4-backup-snapshot.service'   # RPi5 snapshot job
ssh -t rpi5 'sudo ls -lh /srv/backups/rpi4-docker-snapshots'        # snapshots
```

To uninstall: `sudo systemctl disable --now rpi4-docker-backup.timer` and
delete the two files from `/etc/systemd/system/`.

**Test a restore** occasionally (section 2) -- an untested backup isn't a backup.

As an extra safety net, periodically do *Tools -> Export vault -> `.json (Encrypted)`*
from the web vault and keep that file somewhere other than the two Pis.

---

## 5. Day-to-day

```bash
# update images
cd ~/docker/vaultwarden && docker compose pull && docker compose up -d
cd ~/docker/nginx       && docker compose pull && docker compose up -d
docker image prune -f

# logs
docker logs -f vaultwarden
docker logs -f nginx_proxy_manager
```

Back up **before** updating Vaultwarden.

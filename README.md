# homelab

Config for my home server (`srv01`). It's an old i5-4570T box running Debian 13, and it hosts the self-hosted services I use every day.

Everything on the server comes from this repo. Ansible sets up the system and Docker Compose runs the services, so I can rebuild the machine from scratch if I ever need to.

## What's running

| Service | What I use it for |
|---|---|
| AdGuard Home | DNS for the whole home network, ad blocking |
| Traefik | Reverse proxy, Let's Encrypt wildcard cert via Cloudflare DNS-01 |
| cloudflared | Cloudflare Tunnel, so a few services are reachable from outside without opening ports |
| Nextcloud | Files, calendar, tasks |
| Immich | Photo backup (my Google Photos replacement) |
| FreshRSS | RSS reader |
| Syncthing | Syncs my Obsidian vault |
| tryatirim | API for one of my own projects |

Internal services live under `*.home.seaydin.com` and only resolve inside the home network. The few that need to be reachable from outside go through the tunnel.

## Layout

```
ansible/        playbook (site.yml) and the system config files it installs
stacks/<name>/  one compose file per service, plus its encrypted secrets
restic/         backup script, systemd service and timer
notify/         Telegram notification for failed units
.githooks/      pre-commit hook that runs gitleaks
renovate.json   Renovate config
```

App data isn't in the repo. It lives in `~/appdata/<service>/` on the server.

## Deploying

```bash
git pull --ff-only
cd ansible
ansible-playbook site.yml --check --diff -K   # dry run first
ansible-playbook site.yml -K
```

## Secrets

Secrets are stored in the repo as `secrets.sops.env`, encrypted with SOPS + age. Ansible decrypts them and writes a plain `.env` next to each compose file, and those `.env` files are gitignored. A gitleaks pre-commit hook catches anything that slips through.

A few things are kept off git entirely (restic password, Telegram token, the age key itself). They're in my password manager.

## Backups

restic runs every night at 03:30 to an SSD on the server. Database dumps are taken first. If the backup fails, I get a Telegram message.

## Updates

- Debian packages: unattended-upgrades (security updates, no automatic reboot)
- Containers: every image is pinned to version + digest. Renovate opens PRs on weekends, and new releases have to be at least 3 days old before it suggests them. I merge them by hand, then pull and run the playbook on the server. Nothing deploys itself.

## Security

- SSH: key only, no root login
- nftables firewall, deny by default. Only SSH, DNS, 80/443 and Syncthing are open, and only to the LAN
- Services exposed through the tunnel use their own login (Nextcloud requires 2FA)

## Still to do

- Monitoring and alerts (Prometheus, Alertmanager, Loki)
- A second AdGuard instance so DNS isn't a single point of failure
- Off-site backup
- Swap the flaky USB backup enclosure for a SATA caddy

# Deploying Awesomic on Coolify

This fork adds a Coolify deployment on top of the upstream Awesomic repository. Coolify's
proxy (Traefik) handles HTTPS and the subdomains. The upstream files stay as they are, so
upstream releases can be merged in.

| File | Purpose |
| --- | --- |
| `docker-compose.coolify.yml` | The stack Coolify deploys. It publishes no host ports. |
| `coolify/web.Dockerfile` | Caddy image with the UI build and in-app docs inside it. |
| `coolify/Caddyfile` | Trusts Coolify's proxy, then imports the unchanged `Caddyfile.selfhost`. |

```
https://studio.example.com            ─┐
https://<slug>.example-sites.com      ─┤→ Coolify proxy (Traefik, TLS) → web (Caddy :80) → worker :3000
                                                                                          ├ postgres (pgvector)
                                                                                          ├ redis
                                                                                          └ pptx-sidecar
```

## 1. Server requirements

- **Linux kernel 6.2 or newer with Landlock.** Each chat runs as its own Linux user, confined
  to its project with Landlock. Check with `uname -r`. Ubuntu 24.04 and Debian 13 work as
  installed. Ubuntu 22.04 needs the HWE kernel
  (`sudo apt install linux-generic-hwe-22.04 && sudo reboot`). If the worker log says
  `Landlock ABI 3 is not available`, the kernel is too old.
- **RAM:** 4 GB or more, plus swap, for the first build. 8 GB is comfortable. Coolify builds
  the images on the server.
- **Traefik v3** as the Coolify proxy. This is the default on current Coolify. The sites router
  uses v3 `HostRegexp` syntax.

## 2. DNS

Use two different registrable domains, so published sites can never set cookies the app reads:

| Record | Points to |
| --- | --- |
| `A studio.example.com` | VPS IP |
| `A *.example-sites.com` (wildcard) | VPS IP |

> You can use `*.sites.yourdomain.com` instead, which gives you one domain. Upstream recommends
> a separate domain because site scripts could then set cookies for `yourdomain.com`.

## 3. Wildcard certificate (for published sites)

A certificate for `*.example-sites.com` needs the ACME **DNS challenge**. Coolify's default
resolver uses the HTTP challenge, which cannot issue wildcards. In Coolify, go to
**Servers → your server → Proxy** and change the `letsencrypt` resolver to a DNS challenge.
For Cloudflare:

```yaml
    environment:
      - CF_DNS_API_TOKEN=<token with Zone:DNS:Edit>
    command:
      # replace the httpchallenge lines of the letsencrypt resolver with:
      - '--certificatesresolvers.letsencrypt.acme.dnschallenge=true'
      - '--certificatesresolvers.letsencrypt.acme.dnschallenge.provider=cloudflare'
      - '--certificatesresolvers.letsencrypt.acme.dnschallenge.delaybeforecheck=0'
```

Restart the proxy afterwards. The DNS challenge also works for normal domains, so your other
Coolify apps keep working.

If you'd rather keep the default HTTP resolver for everything else, add a second resolver
(for example `letsencrypt-dns`) and set `SITES_CERT_RESOLVER=letsencrypt-dns` in step 5.

## 4. Create the resource in Coolify

1. **Projects → + New → Public/Private Repository** (this repo), branch
   `claude/laughing-shannon-fjojgc`, or whichever branch you merge it into.
2. **Build Pack:** `Docker Compose`.
3. **Base Directory:** `/`. **Docker Compose Location:** `/docker-compose.coolify.yml`.
4. Click **Load Compose File**.
5. Under **Domains**, set only the **web** service:
   `https://studio.example.com:80`. The `:80` is the container port Caddy listens on.
   Leave every other service empty. Do **not** add the sites wildcard here: the compose
   labels already declare it.

## 5. Environment variables

Set these in the resource's **Environment Variables** tab:

| Variable | Required | Example / notes |
| --- | --- | --- |
| `APP_DOMAIN` | yes | `studio.example.com`. Must match the web Domain, without `https://`. |
| `SITES_BASE_DOMAIN` | yes for subdomain sites | `example-sites.com`. Sites answer at `https://<slug>.example-sites.com`. If you leave it empty, site links fall back to `https://studio.example.com/s/<slug>/`. |
| `SITES_CERT_RESOLVER` | no | Default `letsencrypt`. |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY` | no | You can also add keys later in the app (**Settings → Models**). |
| `WORKER_CONCURRENCY` | no | Default `4` (chats that run at once). |
| `INTERNAL_ADMISSION_MODE` | no | Default `invite-only`. See `docs/self-hosting.md` § Sign-up. |
| `MAILTRAP_API_KEY`, `GITHUB_*`, `FIGMA_*`, `GOOGLE_OAUTH_*`, `COMPOSIO_*`, `SENTRY_DSN` | no | Same meaning as in `worker-engine/.env.example`. |

`SERVICE_PASSWORD_POSTGRES` and `SERVICE_PASSWORD_REDIS` appear automatically. Coolify
generates them once. **Never change them:** the database login depends on them.

The worker's four encryption keys (`SOMIC_SECRET_ENC_KEY`, `EXPORT_HANDOFF_SECRET`,
`FIGMA_PAT_ENC_KEY`, `SOMIC_MEMORY_CAPABILITY_SECRET`) are generated on first start into the
`worker_secrets` volume and reused from then on. Stored API keys are encrypted with them, so
back that volume up and never delete it.

Click **Deploy**. The first build takes several minutes.

## 6. Claim the owner account

Open **Terminal** in Coolify, choose the **worker** container, and run:

```bash
cat /app/worker-engine/artifacts/install/setup-code
```

Then open `https://studio.example.com/install#code=<that code>` in your browser. This signs
you in as the owner. Keep the link private until you have used it.

Later, to get a one-time sign-in link (valid for 10 minutes):

```bash
bun run scripts/create-admin.ts --signin-code
```

Then open `https://studio.example.com/install#signin=<code>`.

## Operating

- **Updates:** upstream's `./awesomic update` (signed releases, systemd timer) is **not** used
  here. To update, merge upstream and redeploy:

  ```bash
  git fetch upstream && git merge upstream/main
  ```

  (`upstream` = `https://github.com/awesomic/awesomic`). After merging, check whether
  `ui/Dockerfile` changed: its build stages are mirrored in `coolify/web.Dockerfile`.
- **Backups:** enable Coolify's scheduled backups, or back up the volumes yourself:
  `pgdata` (database), `worker_artifacts` (project files) and `worker_secrets` (keys).

  ```bash
  docker exec <postgres-container> pg_dump -U worker worker_engine > awesomic.sql
  ```
- **Redeploys** stop the worker gracefully. Running chats get up to 10 minutes
  (`stop_grace_period: 670s`) to finish.
- **Logs:** use the Coolify log view, or the `worker_logs` volume (`worker-<date>.jsonl`).
- **Private use:** restrict access with a firewall or VPN, or with a Traefik IP-allowlist
  middleware on the web service. Do not use basic auth: it collides with the app's own
  `Authorization` header.

## Troubleshooting

- **Sites return 404 or a certificate error:** check the wildcard DNS record, check that the
  proxy has a DNS-challenge resolver, and look at the proxy logs for `awesomic-sites`.
- **Login loops or "insecure" cookie issues:** `APP_DOMAIN` must equal the Domain set on the
  web service.
- **`host chat isolation failed`:** the kernel is too old. See step 1.
- **The worker cannot reach the database after a redeploy:** someone changed
  `SERVICE_PASSWORD_POSTGRES`. Restore its old value.

# Deploying Awesomic on Coolify

This fork adds a Coolify deployment on top of the upstream Awesomic repository. Coolify's
proxy (Traefik) handles the domain and HTTPS. You set the domain in the Coolify UI; there are
no custom Traefik labels and no wildcard DNS.

| File | Purpose |
| --- | --- |
| `docker-compose.coolify.yml` | The stack Coolify deploys. It publishes no host ports. |
| `coolify/web.Dockerfile` | Caddy image with the UI build and in-app docs inside it. |
| `coolify/Caddyfile` | Plain HTTP on :80 for any host. Reuses the routing snippets of the unchanged `Caddyfile.selfhost` and adds `/s/*` for published sites. |

```
https://studio.example.com → Coolify proxy (Traefik, TLS) → web (Caddy :80) → worker :3000
                                                                            ├ postgres (pgvector)
                                                                            ├ redis
                                                                            └ pptx-sidecar
```

Published sites are served at `https://studio.example.com/s/<slug>/`, on the app domain.

## 1. Server requirements

- **Linux kernel 6.2 or newer with Landlock.** Each chat runs as its own Linux user, confined
  to its project with Landlock. Check with `uname -r`. Ubuntu 24.04 and Debian 13 work as
  installed. Ubuntu 22.04 needs the HWE kernel
  (`sudo apt install linux-generic-hwe-22.04 && sudo reboot`).
- **RAM:** 4 GB or more, plus swap, for the first build. 8 GB is comfortable. Coolify builds
  the images on the server.

## 2. Create the resource in Coolify

1. **Projects → + New → Public/Private Repository** (this repo), branch `main`.
2. **Build Pack:** `Docker Compose`.
3. **Base Directory:** `/`. **Docker Compose Location:** `/docker-compose.coolify.yml`.
4. Click **Load Compose File**.
5. Under **Domains**, set the **web** service to `https://studio.example.com:80`. The `:80` is
   the container port. Leave every other service empty.
6. Point an `A` record for `studio.example.com` at the server. Coolify gets the certificate.

## 3. Environment variables

| Variable | Required | Notes |
| --- | --- | --- |
| `PUBLIC_APP_URL` | yes | `https://studio.example.com`. Same address as the web Domain, without `:80`. |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `OPENROUTER_API_KEY` | no | You can also add keys later in the app (**Settings → Models**). |
| `WORKER_CONCURRENCY` | no | Default `4` (chats that run at once). |
| `INTERNAL_ADMISSION_MODE` | no | Default `invite-only`. See `docs/self-hosting.md` § Sign-up. |
| `MAILTRAP_API_KEY`, `GITHUB_*`, `FIGMA_*`, `GOOGLE_OAUTH_*`, `COMPOSIO_*`, `SENTRY_DSN` | no | Same meaning as in `worker-engine/.env.example`. |

`SERVICE_PASSWORD_POSTGRES` and `SERVICE_PASSWORD_REDIS` appear automatically. Coolify
generates them once. **Never change them:** the database login depends on them.

The worker's four encryption keys are generated on first start into the `worker_secrets`
volume and reused from then on. Stored API keys are encrypted with them, so back that volume
up and never delete it.

Click **Deploy**. The first build takes several minutes.

## 4. Claim the owner account

Open **Terminal** in Coolify, choose the **worker** container, and run:

```bash
cat /app/worker-engine/artifacts/install/setup-code
```

Then open `https://studio.example.com/install#code=<that code>`. This signs you in as the
owner. Keep the link private until you have used it.

Later, to get a one-time sign-in link (valid for 10 minutes):

```bash
bun run scripts/create-admin.ts --signin-code
```

Then open `https://studio.example.com/install#signin=<code>`.

## Operating

- **Changing the domain:** change the web Domain and `PUBLIC_APP_URL` together, then redeploy.
- **Updates:** upstream's `./awesomic update` (signed releases, systemd timer) is not used
  here. To update, merge upstream and redeploy:

  ```bash
  git fetch upstream && git merge upstream/main
  ```

  (`upstream` = `https://github.com/awesomic/awesomic`). After merging, check whether
  `ui/Dockerfile` changed: its build stages are mirrored in `coolify/web.Dockerfile`.
- **Backups:** back up the `pgdata` (database), `worker_artifacts` (project files) and
  `worker_secrets` (keys) volumes, or use Coolify's scheduled backups.
- **Redeploys** stop the worker gracefully. Running chats get up to 10 minutes to finish.
- **Logs:** use the Coolify log view, or the `worker_logs` volume.
- **Private use:** use a firewall or VPN. Do not use basic auth: it collides with the app's
  own `Authorization` header.

## Troubleshooting

- **Every `/api` call answers `404` with `x-oss-edition: not-installed`** (the install link says
  "We couldn't reach your Studio"): the worker treats the app host as a published-site host.
  Delete any `SITES_BASE_DOMAIN` / `SITE_ROOT_DOMAIN` variable in Coolify and redeploy the
  latest commit (the compose file pins `SITES_BASE_DOMAIN=localhost` for the worker).
- **Login loops or cookie problems:** `PUBLIC_APP_URL` must equal the web Domain, with
  `https://`.
- **`host chat isolation failed`:** the kernel is too old. See step 1.
- **The worker cannot reach the database after a redeploy:** someone changed
  `SERVICE_PASSWORD_POSTGRES`. Restore its old value.

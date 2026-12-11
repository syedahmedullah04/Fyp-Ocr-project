# Deploying HarfScan on a VPS (IP only, no domain)

The **OCR backend** (`fyp_ocr_project/backend_api`) runs on the VPS in Docker, behind **Caddy**, which handles HTTPS. The **Flutter app** stays on the phone and talks to the VPS over the internet. On the VPS you don't need the laptop, the `.bat` scripts or the Cloudflare tunnel.

```
Phone (HarfScan app) ──HTTPS──▶ Caddy :443 ──▶ api:8000 (FastAPI + UTRNet + EasyOCR + Paddle det) ──▶ Gemini API
                                  (VPS, docker compose)
```

| File | Purpose |
|---|---|
| `deploy/docker-compose.yml` | `api` (OCR server, not public) + `caddy` (ports 80/443) |
| `deploy/Caddyfile` | Reverse proxy: streaming on, 10 min timeouts, 25 MB uploads |
| `deploy/.env.example` | All settings. Copy it to `deploy/.env` (git ignores that file) |
| `deploy/setup_vps.sh` | One-time VPS setup: Docker, swap, firewall, clone, `.env` |
| `deploy/update.sh` | Pull the latest code and rebuild |
| `fyp_ocr_project/backend_api/Dockerfile` | Python 3.11 image, same install order as `setup_backend.bat` |

## 1. VPS requirements

| | Minimum | Recommended |
|---|---|---|
| OS | Ubuntu 22.04 / 24.04 | same |
| RAM | 4 GB + 4 GB swap (made by `setup_vps.sh`) | 8 GB |
| CPU | 2 vCPU | 4+ vCPU (a page takes ~100 s on 2 cores, less on more) |
| Disk | 15 GB free | 25 GB |

There's no GPU (`OCR_DEVICE=cpu`). The image is about 4–5 GB because of torch, paddle and opencv.

## 2. Things that are NOT in git (bring them yourself)

1. **UTRNet weights `best_norm_ED.pth`.** This file holds the trained Urdu model, and accuracy depends on it. Git ignores `*.pth`. On the old PC it was in `fyp_ocr_project\backend_api\UTRNet-High-Resolution-Urdu-Text-Recognition\saved_models\UTRNet-Large\best_norm_ED.pth`. If you can't find it, download UTRNet-Large from the link in `UTRNet-High-Resolution-Urdu-Text-Recognition/README.md`.
2. **Gemini API key** from Google AI Studio.
3. `Dataset/` is **not needed** on the server: no code reads it. It's only training/test material and the report diagrams.

## 3. First deployment

On the VPS (SSH in as root):

```bash
# 1. setup: Docker, swap, firewall, clone to /opt/harfscan, create deploy/.env
curl -fsSL https://raw.githubusercontent.com/syedahmedullah04/Fyp-Ocr-project/main/deploy/setup_vps.sh | bash
```

On your PC, copy the weights:

```bash
scp best_norm_ED.pth root@<VPS-IP>:/opt/harfscan/deploy/models/UTRNet-Large/
```

Back on the VPS:

```bash
cd /opt/harfscan/deploy
nano .env                      # put GEMINI_API_KEY, check SITE_ADDRESS / API_KEY
docker compose --profile caddy up -d --build   # empty VPS: API + Caddy; first build ~10-20 min
docker compose logs -f api     # wait for "Application startup complete"
curl https://<VPS-IP>.sslip.io/health    # -> {"status":"ok", ...}
```

The **first start** downloads the PaddleOCR detector, the EasyOCR Arabic model and LayoutParser into the `model-cache` volume, which takes a few minutes. Later starts take about 1 minute. Until the models are loaded, `/health` returns `{"status":"loading"}`.

### Shared VPS that already runs Nginx (the current setup)

HarfScan runs on the **Eelaf VPS** (`ssh eelaf`, 187.127.190.126, 1 vCPU / 4 GB). There, host Nginx owns ports 80/443, so Caddy is **not** used:

- The `api` container listens only on `127.0.0.1:8010`. `deploy/nginx/harfscan.conf` (installed as `/etc/nginx/sites-available/harfscan`) proxies `187.127.190.126.sslip.io` to it. Certbot added HTTPS to that file only.
- Limits in `.env` (`API_CPUS`, `API_MEM_LIMIT`, `API_MEMSWAP_LIMIT`) plus `cpu_shares: 256` and `oom_score_adj: 1000` mean that Eelaf always gets the CPU first. If memory runs out, only HarfScan is killed.
- Code is in `/opt/harfscan`. Run `docker compose up -d` (without `--profile caddy`).
- GetQuwwa (`/root/getquwwa-web`, `/root/getquwwa-backend`) was **stopped** to free RAM/CPU. Its containers and data still exist; `docker compose start` in those folders brings it back.
- **Never** edit the Eelaf files (`/opt/eelaf`, `/etc/nginx/sites-available/eelaf`).

### HTTPS without a domain: sslip.io

`<IP>.sslip.io` (for example `203.0.113.25.sslip.io`) is a free hostname that always points to that IP. With it, Caddy gets a real Let's Encrypt certificate by itself, so the app works over `https://` with nothing bought. `setup_vps.sh` fills this in automatically.

If the certificate fails (Let's Encrypt rate limits, or port 80 blocked by the provider), use plain HTTP:
`SITE_ADDRESS=:80` in `.env` → `docker compose up -d` → app URL `http://<VPS-IP>`. This works because the Android app allows cleartext. It is not encrypted, though, so the API key is visible on the network.

## 4. Changes to make after deployment

### Server: `deploy/.env`

| Variable | What to put |
|---|---|
| `SITE_ADDRESS` | `<VPS-IP>.sslip.io` (or `:80`; later a real domain) |
| `GEMINI_API_KEY` | Your Google AI Studio key. Without it you get only the rough draft |
| `API_KEY` | A long random string (`openssl rand -hex 24`). The app must send the same value |
| `TORCH_THREADS` | Number of vCPUs (`nproc`) |
| `OCR_CPU_THREADS` | Half of that |
| `MAX_UPLOAD_MB`, `LOG_LEVEL`, `GEMINI_*` | Defaults are fine; see `backend_api/README.md` |

After any `.env` change, run `docker compose up -d`. No rebuild is needed.

### App: point it at the VPS and send the key

Build the APK with both values (from `fyp_ocr_project/frontend_app`):

```bash
flutter build apk --release \
  --dart-define=API_BASE_URL=https://<VPS-IP>.sslip.io \
  --dart-define=API_KEY=<same value as API_KEY in deploy/.env>
```

- `API_BASE_URL` is the default server. Users can still change it in **Settings → Server address**.
- `API_KEY` is compiled into the app and sent as the `X-API-Key` header on every request. If the server has `API_KEY` set and the app doesn't send it, scans fail with **"Invalid or missing API key"**.
- Because an `https://` address counts as an "internet server" in the app, the app waits longer and stops scanning the Wi-Fi for a laptop.

### What is no longer needed

`start_server.bat`, `install_autostart.bat`, `start_tunnel.bat/.ps1` (the trycloudflare tunnel) and keeping the laptop awake. These are still useful for local development on Windows.

## 5. Day-to-day operations

```bash
cd /opt/harfscan/deploy
docker compose ps                 # status (api shows "healthy" once models are loaded)
docker compose logs -f api        # server log (also app error reports / feedback from /api/v1/log)
docker compose logs -f caddy      # HTTPS / certificate log
docker compose restart api        # restart the OCR server
bash update.sh                    # after pushing new code to GitHub: pull + rebuild
docker compose down               # stop everything (volumes and models are kept)
```

- **Rotate the API key:** change `API_KEY` in `.env`, run `docker compose up -d`, then rebuild the app with the new `--dart-define=API_KEY`.
- **Change the Gemini key:** edit `.env`, then run `docker compose up -d`.
- **Move to a real domain later:** point the domain's A record at the VPS IP, set `SITE_ADDRESS=api.yourdomain.com`, run `docker compose up -d`, then rebuild the app with the new `API_BASE_URL`.
- **New VPS IP:** update `SITE_ADDRESS` and rebuild the app (or change the address in its Settings).

## 6. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `api` keeps restarting, `Killed` in logs | Out of memory. Add swap (`setup_vps.sh` does 4 GB) or use 8 GB RAM |
| `/health` stays `loading` | The first start is still downloading models: `docker compose logs -f api` |
| Startup error about `best_norm_ED.pth` | Weights missing: copy them to `deploy/models/UTRNet-Large/` and run `docker compose restart api` |
| App: "Invalid or missing API key" | The app's `--dart-define=API_KEY` doesn't match `API_KEY` in `.env` |
| Browser/curl certificate error | Check `docker compose logs caddy`. Ports 80/443 must be open in the provider's firewall too. Fallback is `SITE_ADDRESS=:80` |
| `ai_correction: failed: ...` | Gemini quota is used up or the key is wrong; the rough draft is returned meanwhile |
| Page takes several minutes | CPU-bound. Give more vCPUs and set `TORCH_THREADS`. `language=urdu` skips EasyOCR |

## Licence note

UTRNet code and models are **CC BY-NC-SA 4.0**: non-commercial and academic use only.

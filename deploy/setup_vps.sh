#!/usr/bin/env bash
# One-time setup of a fresh Ubuntu 22.04/24.04 VPS for HarfScan.
# Safe to run again. Run as root (or with sudo):
#   curl -fsSL https://raw.githubusercontent.com/syedahmedullah04/Fyp-Ocr-project/main/deploy/setup_vps.sh | sudo bash
# or, after cloning:  sudo bash deploy/setup_vps.sh
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/syedahmedullah04/Fyp-Ocr-project.git}"
APP_DIR="${APP_DIR:-/opt/harfscan}"

if [ "$(id -u)" -ne 0 ]; then echo "Run as root (sudo)."; exit 1; fi

echo "== Packages"
apt-get update -y
apt-get install -y ca-certificates curl git ufw

echo "== Docker"
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker

echo "== Swap (the OCR models need about 3-4 GB of RAM)"
RAM_MB=$(free -m | awk '/^Mem:/{print $2}')
if [ "$RAM_MB" -lt 7500 ] && ! swapon --show | grep -q .; then
  fallocate -l 4G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  echo "4 GB swap created (RAM: ${RAM_MB} MB)."
fi

echo "== Firewall"
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

echo "== Code"
if [ -d "$APP_DIR/.git" ]; then
  git -C "$APP_DIR" pull --ff-only
else
  git clone "$REPO_URL" "$APP_DIR"
fi

cd "$APP_DIR/deploy"
mkdir -p models/UTRNet-Large
if [ ! -f .env ]; then
  cp .env.example .env
  IP=$(curl -fs https://api.ipify.org || hostname -I | awk '{print $1}')
  sed -i "s/^SITE_ADDRESS=.*/SITE_ADDRESS=${IP}.sslip.io/" .env
  sed -i "s/^TORCH_THREADS=.*/TORCH_THREADS=$(nproc)/" .env
  sed -i "s/^OCR_CPU_THREADS=.*/OCR_CPU_THREADS=$(( $(nproc) / 2 > 0 ? $(nproc) / 2 : 1 ))/" .env
  sed -i "s/^API_KEY=.*/API_KEY=$(openssl rand -hex 24)/" .env
  echo "Created deploy/.env (SITE_ADDRESS=${IP}.sslip.io, a random API_KEY)."
fi

echo
echo "== Next steps"
if [ ! -f models/UTRNet-Large/best_norm_ED.pth ]; then
  echo "1. Copy the UTRNet weights from your PC:"
  echo "   scp best_norm_ED.pth root@<VPS-IP>:$APP_DIR/deploy/models/UTRNet-Large/"
else
  echo "1. UTRNet weights found."
fi
echo "2. Put GEMINI_API_KEY in $APP_DIR/deploy/.env  (nano $APP_DIR/deploy/.env)"
echo "3. cd $APP_DIR/deploy && docker compose up -d --build"
echo "4. curl https://\$(grep ^SITE_ADDRESS .env | cut -d= -f2)/health"

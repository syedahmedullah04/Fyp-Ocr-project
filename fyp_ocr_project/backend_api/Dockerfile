# HarfScan OCR backend (FastAPI + PaddleOCR detection + UTRNet + EasyOCR),
# CPU only. Built by deploy/docker-compose.yml; see deploy/DEPLOYMENT.md.
#
# The UTRNet weights are NOT in the image (they are not in git): compose
# mounts deploy/models/UTRNet-Large/best_norm_ED.pth into saved_models/.
FROM python:3.11-slim

ENV PYTHONUTF8=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    # PaddleX (~/.paddlex), EasyOCR (~/.EasyOCR) and LayoutParser (~/.torch)
    # download their models into HOME on the first start; compose keeps this
    # folder in a volume so they are downloaded only once.
    HOME=/cache

# OpenCV / Paddle / Torch run-time libraries
RUN apt-get update \
 && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 libgomp1 curl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Same install order as setup_backend.bat:
# 1. requirements, 2. opencv-contrib last (shares cv2 with opencv-python),
# 3. EasyOCR without its opencv-python-headless dependency.
COPY requirements.txt .
RUN pip install -r requirements.txt \
 && pip install --no-deps --force-reinstall opencv-contrib-python==4.10.0.84 \
 && pip install --no-deps easyocr==1.7.2

COPY . .
RUN mkdir -p /cache temp_uploads \
    UTRNet-High-Resolution-Urdu-Text-Recognition/saved_models/UTRNet-Large

EXPOSE 8000

# /health says "loading" while the models load (about 1 min, longer on the
# very first start while models download), then "ok".
HEALTHCHECK --interval=30s --timeout=10s --start-period=300s --retries=3 \
  CMD curl -fs http://localhost:8000/health | grep -q '"ok"' || exit 1

# One worker: every worker loads all models into RAM.
CMD ["python", "-m", "uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]

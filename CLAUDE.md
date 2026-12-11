# HarfScan (Final Year Project): Urdu/Arabic book OCR

HarfScan turns photos of Urdu (Nastaliq) and Arabic (Naskh) book pages into editable text, with layout. It has two parts:

- **`fyp_ocr_project/frontend_app/`**: Flutter app (Android/iOS). It handles camera capture, page review, books/e-books, a dictionary, and export to PDF/Word/EPUB. Login is **local only** (`lib/auth_service.dart`: PBKDF2 hash in shared_preferences, no server accounts).
- **`fyp_ocr_project/backend_api/`**: FastAPI OCR server (`main.py`). Full details are in `backend_api/README.md`.

## OCR pipeline (backend)
`image_processing.py` (orientation, deskew, binarise) → PaddleOCR `PP-OCRv5_mobile_det` (detection only) → rows/blocks/tables (`ocr_pipeline.py`) → recognition: **UTRNet-Large** for Urdu and **EasyOCR** for Arabic boxes → rough draft → **Gemini vision correction** (`services/gemini_service.py`) → Markdown + boxes.

Endpoints: `GET /health`, `POST /api/v1/ocr`, `/api/v1/ocr/stream` (NDJSON), `/api/v1/correct`, `/api/v1/summarize`, `/api/v1/export-searchable-pdf`, `/api/v1/log`. All app requests go through `ApiService` in `frontend_app/lib/api_service.dart`. The server address logic (Wi-Fi scan vs internet `https://`) is in `lib/app_settings.dart`.

## Not in git (must be provided separately)
- **UTRNet weights**: `backend_api/UTRNet-High-Resolution-Urdu-Text-Recognition/saved_models/UTRNet-Large/best_norm_ED.pth`. The server will not start without them. Accuracy depends on this file.
- `backend_api/.env` and `deploy/.env` (secrets: `GEMINI_API_KEY`, `API_KEY`).
- `Dataset/` (training/test images + report diagrams), the report `.docx` and the presentation `.pptx`. These are kept locally only, and no code reads them.

## Run / test locally (Windows)
- Backend: `backend_api\setup_backend.bat` once (Python 3.11 venv), then `start_server.bat` (port 8000). `start_tunnel.bat` gives a temporary trycloudflare URL.
- App: `flutter run --dart-define=API_BASE_URL=http://<PC-LAN-IP>:8000`
- All tests: `fyp_ocr_project\run_tests.bat`. Backend only: `venv\Scripts\python -m unittest test_correction test_book_tools test_api_key -v`. App only: `flutter test`.

## Deployment (VPS)
Docker Compose + Caddy, reachable by IP via `<IP>.sslip.io` (no domain bought). The guide is **`deploy/DEPLOYMENT.md`**: first deploy, the `.env` values to change, the app build flags (`--dart-define=API_BASE_URL=... --dart-define=API_KEY=...`), updates and troubleshooting.

Security: when `API_KEY` is set, every `/api/...` request must send `X-API-Key` (`backend_api/api_key.py`). The app sends it from `--dart-define=API_KEY`. `/health` is always open.

## Conventions
- Code comments are often Roman Urdu; keep that style when editing nearby code.
- Pinned versions in `requirements.txt` are tested together. Keep the OpenCV install order (contrib last, EasyOCR `--no-deps`) in both `setup_backend.bat` and the `Dockerfile`.
- UTRNet is CC BY-NC-SA 4.0 (non-commercial).

"""Optional shared API key for the /api/... endpoints.

When the API_KEY environment variable (backend_api/.env or deploy/.env) is
set, every request to a path under /api/ must send the same value in the
X-API-Key header, or it gets 401. /health and /docs stay open, so the app
and a browser can still see whether the server is up.

API_KEY not set (the default, e.g. on the laptop on the local Wi-Fi):
nothing is checked and the server behaves as before.

API_KEY set ho to /api/... ki har request ko X-API-Key header mein yahi
key bhejni hogi, warna 401. Public VPS par Gemini quota bachane ke liye.
"""
from __future__ import annotations

import os
import secrets

from fastapi import Request
from fastapi.responses import JSONResponse

HEADER = "X-API-Key"


def configured_key() -> str:
    """The key from the environment, '' when the check is off."""
    return os.getenv("API_KEY", "").strip()


def is_allowed(path: str, method: str, sent_key: str | None, key: str) -> bool:
    """True if a request may go through."""
    if not key:
        return True  # check off
    if method == "OPTIONS" or not path.startswith("/api/"):
        return True  # CORS preflight, /health, /docs, /openapi.json
    return secrets.compare_digest((sent_key or "").encode(), key.encode())


async def api_key_middleware(request: Request, call_next):
    if not is_allowed(request.url.path, request.method,
                      request.headers.get(HEADER), configured_key()):
        return JSONResponse({"detail": "Invalid or missing API key"}, status_code=401)
    return await call_next(request)

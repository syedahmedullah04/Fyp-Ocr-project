"""Tests for the optional X-API-Key check (api_key.py). No models needed.

Run: venv\\Scripts\\python -m unittest test_api_key -v
"""
import os
import unittest
from unittest import mock

from fastapi import FastAPI
from fastapi.testclient import TestClient

import api_key


def make_app() -> FastAPI:
    app = FastAPI()
    app.middleware("http")(api_key.api_key_middleware)

    @app.get("/health")
    def health():
        return {"status": "ok"}

    @app.post("/api/v1/summarize")
    def summarize():
        return {"summary": "ok"}

    return app


class ApiKeyTest(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(make_app())

    def test_no_key_configured_everything_open(self):
        with mock.patch.dict(os.environ, {"API_KEY": ""}):
            self.assertEqual(self.client.post("/api/v1/summarize").status_code, 200)

    def test_key_configured_missing_header_401(self):
        with mock.patch.dict(os.environ, {"API_KEY": "secret"}):
            res = self.client.post("/api/v1/summarize")
            self.assertEqual(res.status_code, 401)
            self.assertEqual(res.json()["detail"], "Invalid or missing API key")

    def test_key_configured_wrong_header_401(self):
        with mock.patch.dict(os.environ, {"API_KEY": "secret"}):
            res = self.client.post("/api/v1/summarize", headers={"X-API-Key": "nope"})
            self.assertEqual(res.status_code, 401)

    def test_key_configured_right_header_ok(self):
        with mock.patch.dict(os.environ, {"API_KEY": "secret"}):
            res = self.client.post("/api/v1/summarize", headers={"X-API-Key": "secret"})
            self.assertEqual(res.status_code, 200)

    def test_health_always_open(self):
        with mock.patch.dict(os.environ, {"API_KEY": "secret"}):
            self.assertEqual(self.client.get("/health").status_code, 200)


if __name__ == "__main__":
    unittest.main()

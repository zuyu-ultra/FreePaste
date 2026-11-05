from copy import deepcopy
from pathlib import Path

from fastapi.testclient import TestClient
import pytest

import app as server


RESULT = {
    "video_id": "QRS8MkLhQmM", "title": "测试 / Transcript", "author": "Example",
    "source_url": "https://www.youtube.com/watch?v=QRS8MkLhQmM", "language": "English", "language_code": "en",
    "source": "manual_subtitles", "duration": 3.6, "created_at": "2026-10-23T00:00:00Z",
    "segments": [{"start": 0.125, "duration": 1.875, "text": "Hello, 世界。"}, {"start": 2.9996, "duration": 0.6, "text": "A second line."}],
}


@pytest.fixture
def client(monkeypatch):
    server.jobs.clear()
    monkeypatch.setattr(server.executor, "submit", lambda fn, *args: fn(*args))
    monkeypatch.setattr(server.service, "run_youtube", lambda *args: deepcopy(RESULT))
    monkeypatch.setattr(server, "whisper_available", lambda: True)
    with TestClient(server.app) as instance:
        yield instance
    server.jobs.clear()


def test_youtube_job_and_exports(client):
    response = client.post("/api/jobs", json={"url": RESULT["source_url"]})
    assert response.status_code == 202
    job_id = response.json()["id"]
    job = client.get(f"/api/jobs/{job_id}").json()
    assert job["status"] == "completed"
    assert job["progress"] == 100
    assert job["result"]["segments"][0]["text"] == "Hello, 世界。"
    assert "_time" not in job
    text = client.get(f"/api/jobs/{job_id}/download?format=txt&timestamps=true")
    assert "[00:00:00] Hello, 世界。" in text.text
    assert "filename*=UTF-8''" in text.headers["content-disposition"]
    srt = client.get(f"/api/jobs/{job_id}/download?format=srt").text
    assert "00:00:00,125 --> 00:00:02,000" in srt
    assert "00:00:03,000 --> 00:00:03,600" in srt
    assert client.get(f"/api/jobs/{job_id}/download?format=md").text.startswith("# 测试 / Transcript")


def test_invalid_input_does_not_create_job(client):
    response = client.post("/api/jobs", json={"url": "https://evil.example/watch?v=QRS8MkLhQmM"})
    assert response.status_code == 400
    assert server.jobs == {}
    assert client.post("/api/jobs", json={"url": RESULT["source_url"], "mode": "unsupported"}).status_code == 422


def test_busy_and_not_ready(client, monkeypatch):
    monkeypatch.setattr(server.executor, "submit", lambda *args: None)
    job_id = client.post("/api/jobs", json={"url": RESULT["source_url"]}).json()["id"]
    assert client.post("/api/jobs", json={"url": RESULT["source_url"]}).status_code == 409
    assert client.get(f"/api/jobs/{job_id}/download").status_code == 409


def test_structured_errors(client, monkeypatch):
    def fail(*_):
        raise server.service.ServiceError("blocked", "YouTube 暂时限制访问。", "稍后重试。")
    monkeypatch.setattr(server.service, "run_youtube", fail)
    job_id = client.post("/api/jobs", json={"url": RESULT["source_url"]}).json()["id"]
    job = client.get(f"/api/jobs/{job_id}").json()
    assert job["status"] == "failed"
    assert job["error"]["code"] == "blocked"
    assert job["error"]["hint"] == "稍后重试。"


def test_upload_cleanup_and_names(client, monkeypatch):
    observed = {}
    def transcribe(path, original_name, language, model, progress):
        observed.update(path=path, name=original_name, data=Path(path).read_bytes())
        return deepcopy(RESULT)
    monkeypatch.setattr(server.service, "run_upload", transcribe)
    response = client.post("/api/jobs/upload", files={"file": ("../../escape.mp3", b"mock audio", "audio/mpeg")})
    assert response.status_code == 202
    assert observed["name"] == "escape.mp3"
    assert observed["data"] == b"mock audio"
    assert not observed["path"].parent.exists()


def test_upload_validation_releases_job(client, monkeypatch):
    assert client.post("/api/jobs/upload", files={"file": ("bad.exe", b"a")}).status_code == 400
    assert client.post("/api/jobs/upload", files={"file": ("empty.mp3", b"")}).status_code == 400
    monkeypatch.setattr(server, "MAX_UPLOAD_BYTES", 2)
    assert client.post("/api/jobs/upload", files={"file": ("large.mp3", b"123")}).status_code == 413
    assert server.jobs == {}


def test_loopback_guards(client):
    assert client.post("/api/jobs", json={"url": RESULT["source_url"]}, headers={"Origin": "https://external.example"}).status_code == 403
    assert client.get("/api/health", headers={"Host": "attacker.example"}).status_code == 400
    assert client.get("/api/health").headers["cache-control"] == "no-store"
    assert client.get("/api/jobs/nonexistent").status_code == 404


def test_whisper_not_installed(client, monkeypatch):
    monkeypatch.setattr(server, "whisper_available", lambda: False)
    assert client.post("/api/jobs", json={"url": RESULT["source_url"], "mode": "whisper"}).status_code == 503
    assert client.post("/api/jobs/upload", files={"file": ("audio.mp3", b"a")}).status_code == 503
    assert server.jobs == {}


def test_upload_temp_directory_failure_does_not_block_next_task(client, monkeypatch):
    def disk_full(*args, **kwargs):
        raise OSError("disk full")
    monkeypatch.setattr(server.tempfile, "mkdtemp", disk_full)
    with pytest.raises(OSError, match="disk full"):
        client.post("/api/jobs/upload", files={"file": ("audio.wav", b"sample")})
    assert server.jobs == {}
    assert client.post("/api/jobs", json={"url": RESULT["source_url"]}).status_code == 202


def test_page_assets_are_served(client):
    assert client.get("/").status_code == 200
    assert client.get("/static/styles.css").status_code == 200

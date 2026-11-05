"""听稿: loopback-only transcription workspace, with one bounded worker."""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
import importlib.util
import logging
import math
from pathlib import Path
import re
import shutil
import tempfile
import threading
import time
from typing import Literal
from urllib.parse import quote, urlparse
import uuid
import webbrowser

from fastapi import FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import JSONResponse, Response
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field
from starlette.middleware.trustedhost import TrustedHostMiddleware

import service

BASE_DIR = Path(__file__).resolve().parent
MAX_UPLOAD_MB = 250
MAX_UPLOAD_BYTES = MAX_UPLOAD_MB * 1024 * 1024
MAX_JOBS = 20
JOB_TTL = 24 * 60 * 60
LANGUAGES = {"auto", "zh", "en", "ja", "ko", "es", "fr", "de"}
MEDIA_EXTENSIONS = {".mp3", ".wav", ".m4a", ".mp4", ".mov", ".webm", ".ogg", ".flac", ".aac", ".mkv", ".opus", ".wma", ".m4v", ".aif", ".aiff"}
log = logging.getLogger("tingao")
app = FastAPI(title="听稿", docs_url=None, redoc_url=None, openapi_url=None)
app.add_middleware(TrustedHostMiddleware, allowed_hosts=["127.0.0.1", "localhost", "[::1]", "testserver"])
jobs: dict[str, dict] = {}
lock = threading.RLock()
executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="tingao")


def problem(status: int, code: str, message: str, hint: str = "") -> HTTPException:
    return HTTPException(status_code=status, detail={"code": code, "message": message, "hint": hint})


@app.middleware("http")
async def local_request_guard(request: Request, call_next):
    if request.method in {"POST", "PUT", "PATCH", "DELETE"}:
        origin = request.headers.get("origin")
        if origin:
            parsed = urlparse(origin)
            if parsed.scheme not in {"http", "https"} or parsed.netloc != request.url.netloc:
                return JSONResponse(status_code=403, content={"detail": {"code": "origin_rejected", "message": "请从听稿的本地页面提交任务。", "hint": "在浏览器中重新打开本地地址。"}})
        length = request.headers.get("content-length")
        if length:
            try:
                oversized = int(length) > MAX_UPLOAD_BYTES + 1024 * 1024
            except ValueError:
                return JSONResponse(status_code=400, content={"detail": "无效的请求大小。"})
            if oversized:
                return JSONResponse(status_code=413, content={"detail": {"code": "file_too_large", "message": "文件超过 250 MB。", "hint": "请先截取片段或压缩音频后重试。"}})
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["X-Frame-Options"] = "DENY"
    if request.url.path.startswith("/api/"):
        response.headers["Cache-Control"] = "no-store"
    return response


class YouTubeRequest(BaseModel):
    url: str = Field(min_length=1, max_length=2048)
    language: Literal["auto", "zh", "en", "ja", "ko", "es", "fr", "de"] = "auto"
    mode: Literal["auto", "subtitles", "whisper"] = "auto"
    model: Literal["tiny", "base", "small"] = "base"


def whisper_available() -> bool:
    return importlib.util.find_spec("faster_whisper") is not None


@app.get("/api/health")
def health():
    return {"status": "ok", "whisper_available": whisper_available(), "default_model": "base", "max_upload_mb": MAX_UPLOAD_MB, "max_duration_seconds": 10800, "network": service.network_status()}


def reserve_job() -> str:
    with lock:
        now = time.time()
        for key in list(jobs):
            if jobs[key]["status"] in {"completed", "failed"} and now - jobs[key]["_time"] > JOB_TTL:
                del jobs[key]
        if any(job["status"] in {"queued", "running"} for job in jobs.values()):
            raise problem(409, "busy", "已有任务正在处理。", "等当前任务完成后，再提交新的视频。")
        while len(jobs) >= MAX_JOBS:
            del jobs[next(iter(jobs))]
        job_id = uuid.uuid4().hex
        jobs[job_id] = {"id": job_id, "status": "queued", "progress": 0, "message": "等待开始", "result": None, "error": None, "_time": now}
        return job_id


def update_job(job_id: str, **changes):
    with lock:
        if job_id in jobs:
            jobs[job_id].update(changes)


def work(job_id: str, function, args: tuple, cleanup: Path | None = None):
    def progress(value, message):
        update_job(job_id, progress=max(0, min(99, int(value))), message=str(message))

    update_job(job_id, status="running", message="正在准备")
    try:
        result = function(*args, progress)
        if not result.get("segments"):
            raise service.ServiceError("empty_transcript", "没有识别到文字。", "请确认视频包含清晰的人声。")
        update_job(job_id, status="completed", progress=100, message="文字稿已准备好", result=result)
    except service.ServiceError as exc:
        update_job(job_id, status="failed", message=exc.message, error=exc.to_dict())
    except Exception:
        log.exception("Transcription task failed: %s", job_id)
        update_job(job_id, status="failed", message="处理未完成", error={"code": "internal_error", "message": "处理时遇到了意外问题。", "hint": "请重试；更多信息可在启动窗口中查看。"})
    finally:
        if cleanup:
            shutil.rmtree(cleanup, ignore_errors=True)


@app.post("/api/jobs", status_code=202)
def create_job(payload: YouTubeRequest):
    try:
        service.extract_video_id(payload.url)
    except service.ServiceError as exc:
        raise HTTPException(status_code=400, detail=exc.to_dict()) from exc
    if payload.mode == "whisper" and not whisper_available():
        raise problem(503, "whisper_unavailable", "尚未安装本地语音识别组件。", "在工具目录运行 uv sync --extra whisper，随后重新启动。")
    job_id = reserve_job()
    executor.submit(work, job_id, service.run_youtube, (payload.url, payload.language, payload.mode, payload.model))
    return {"id": job_id}


@app.post("/api/jobs/upload", status_code=202)
async def create_upload_job(file: UploadFile = File(...), language: str = Form("auto"), model: str = Form("base")):
    if language not in LANGUAGES or model not in {"tiny", "base", "small"}:
        await file.close()
        raise problem(422, "invalid_options", "语言或模型选项无效。")
    original_name = Path((file.filename or "audio").replace("\\", "/")).name
    suffix = Path(original_name).suffix.lower()
    if suffix not in MEDIA_EXTENSIONS:
        await file.close()
        raise problem(400, "unsupported_file", "不支持这个文件格式。", "请选择 MP3、M4A、WAV、MP4、MOV 或 WebM 等音视频文件。")
    if not whisper_available():
        await file.close()
        raise problem(503, "whisper_unavailable", "上传转写需要本地 Whisper 组件。", "在工具目录运行 uv sync --extra whisper，随后重新启动。")
    job_id = None
    temp_dir = None
    try:
        job_id = reserve_job()
        temp_dir = Path(tempfile.mkdtemp(prefix="tingao-upload-"))
        path = temp_dir / ("media" + suffix)
        size = 0
        with path.open("wb") as target:
            while chunk := await file.read(1024 * 1024):
                size += len(chunk)
                if size > MAX_UPLOAD_BYTES:
                    raise problem(413, "file_too_large", "文件超过 250 MB。", "请先截取片段或压缩音频后重试。")
                target.write(chunk)
        if size == 0:
            raise problem(400, "empty_file", "这个文件是空的。", "请选择包含声音的音视频文件。")
        executor.submit(work, job_id, service.run_upload, (path, original_name, language, model), temp_dir)
    except BaseException:
        if temp_dir:
            shutil.rmtree(temp_dir, ignore_errors=True)
        with lock:
            if job_id:
                jobs.pop(job_id, None)
        raise
    finally:
        await file.close()
    return {"id": job_id}


def get_job(job_id: str) -> dict:
    with lock:
        if job_id not in jobs:
            raise problem(404, "job_not_found", "任务已过期或服务已重新启动。", "已完成的文字稿可从浏览器的最近记录中打开。")
        return {key: deepcopy(value) for key, value in jobs[job_id].items() if not key.startswith("_")}


@app.get("/api/jobs/{job_id}")
def read_job(job_id: str):
    return get_job(job_id)


def timestamp(seconds: float, srt: bool = False) -> str:
    value = float(seconds)
    if not math.isfinite(value):
        value = 0
    milliseconds = max(0, round(value * 1000))
    hours, remainder = divmod(milliseconds, 3600000)
    minutes, remainder = divmod(remainder, 60000)
    secs, millis = divmod(remainder, 1000)
    if srt:
        return f"{hours:02d}:{minutes:02d}:{secs:02d},{millis:03d}"
    return f"{hours:02d}:{minutes:02d}:{secs:02d}"


def export_transcript(result: dict, format: str, timestamps: bool = False) -> str:
    segments = result["segments"]
    if format == "srt":
        return "\n\n".join(f"{i}\n{timestamp(s['start'], True)} --> {timestamp(s['start'] + max(s['duration'], 0.001), True)}\n{s['text']}" for i, s in enumerate(segments, 1)) + "\n"
    body = "\n\n".join((f"[{timestamp(s['start'])}] " if timestamps else "") + s["text"] for s in segments)
    if format == "md":
        title = str(result.get("title", "文字稿")).replace("\n", " ")
        source = result.get("source_url")
        return f"# {title}\n\n" + (f"来源：{source}\n\n" if source else "") + body + "\n"
    return body + "\n"


@app.get("/api/jobs/{job_id}/download")
def download(job_id: str, format: Literal["txt", "srt", "md"] = "txt", timestamps: bool = False):
    job = get_job(job_id)
    if job["status"] != "completed":
        raise problem(409, "not_ready", "文字稿尚未准备好。", "请等待处理完成。")
    result = job["result"]
    name = re.sub(r'[\\/:*?"<>|\x00-\x1f]', "_", result.get("title", "文字稿"))[:100].strip(" .") or "文字稿"
    return Response(export_transcript(result, format, timestamps), media_type="text/plain; charset=utf-8", headers={"Content-Disposition": f"attachment; filename*=UTF-8''{quote(name + '.' + format)}"})


app.mount("/static", StaticFiles(directory=BASE_DIR / "static"), name="assets")
app.mount("/", StaticFiles(directory=BASE_DIR / "static", html=True), name="static")


def main():
    parser = argparse.ArgumentParser(description="听稿 · 本地 YouTube 文字稿工具")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--open", action="store_true", help="启动后打开浏览器")
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("端口须在 1–65535 之间")
    if args.open:
        def open_when_ready():
            import urllib.request
            for _ in range(100):
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{args.port}/api/health", timeout=0.5) as response:
                        if response.status == 200:
                            webbrowser.open(f"http://127.0.0.1:{args.port}")
                            return
                except OSError:
                    time.sleep(0.1)
        threading.Thread(target=open_when_ready, daemon=True).start()
    import uvicorn
    uvicorn.run(app, host="127.0.0.1", port=args.port, log_level="info")


if __name__ == "__main__":
    main()

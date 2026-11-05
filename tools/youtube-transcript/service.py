"""YouTube captions and private, local audio transcription.

Network requests only receive a canonical YouTube URL built from a validated ID.
Whisper is imported and its weights are downloaded only for audio transcription.
"""

from __future__ import annotations

from datetime import datetime, timezone
from functools import lru_cache
import html
import importlib.util
import math
import os
from pathlib import Path
import re
import shutil
import tempfile
import threading
from typing import Any, Callable
from urllib.parse import parse_qs, urlsplit

import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry
from youtube_transcript_api import YouTubeTranscriptApi
from youtube_transcript_api import _errors as transcript_errors
import yt_dlp

import network


MAX_DURATION_SECONDS = 3 * 60 * 60
MAX_MEDIA_BYTES = 250 * 1024 * 1024
MODELS = {"tiny", "base", "small"}
ProgressCallback = Callable[[int, str], None]
_VIDEO_ID = re.compile(r"[A-Za-z0-9_-]{11}\Z")
_MODEL_LOCK = threading.Lock()
_LANGUAGE_NAMES = {
    "en": "英语", "zh": "中文", "ja": "日语", "ko": "韩语", "de": "德语",
    "fr": "法语", "es": "西班牙语", "it": "意大利语", "pt": "葡萄牙语",
    "ru": "俄语", "ar": "阿拉伯语", "hi": "印地语", "yue": "粤语",
}
# Whisper's multilingual language identifiers; regional caption tags are accepted too.
_WHISPER_LANGUAGES = set(
    "en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu "
    "ta no th ur hr bg lt la mi ml cy sk te fa lv bn sr az sl kn et mk br eu is hy ne "
    "mn bs kk sq sw gl mr pa si km sn yo so af oc ka be tg sd gu am yi lo uz fo ht ps "
    "tk nn mt sa lb my bo tl mg as tt haw ln ha ba jw su yue".split()
)


class ServiceError(Exception):
    """A safe, actionable error suitable for the HTTP job response."""

    def __init__(self, code: str, message: str, hint: str = "") -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.hint = hint

    def to_dict(self) -> dict[str, str]:
        return {"code": self.code, "message": self.message, "hint": self.hint}


def _invalid_url() -> ServiceError:
    return ServiceError(
        "invalid_url", "请输入有效的 YouTube 视频链接。",
        "支持 youtube.com/watch、youtu.be、Shorts、live、embed，或 11 位视频 ID。",
    )


def extract_video_id(url_or_id: str) -> str:
    """Extract one video ID, never accepting another host or arbitrary URL."""
    if not isinstance(url_or_id, str):
        raise _invalid_url()
    value = url_or_id.strip()
    if _VIDEO_ID.fullmatch(value):
        return value
    if not value or len(value) > 2048 or any(ord(c) < 32 for c in value) or "\\" in value:
        raise _invalid_url()
    # Pasting the visible host without its scheme is common and unambiguous.
    if re.match(r"^(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)/", value, re.I):
        value = "https://" + value
    try:
        parsed = urlsplit(value)
        if parsed.scheme not in {"http", "https"} or parsed.username is not None or parsed.password is not None:
            raise _invalid_url()
        if parsed.port not in {None, 80 if parsed.scheme == "http" else 443}:
            raise _invalid_url()
        host = (parsed.hostname or "").lower()
        path = parsed.path.rstrip("/")
        if host in {"youtu.be", "www.youtu.be"}:
            candidate = path[1:] if path.startswith("/") else ""
        elif host in {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}:
            if path == "/watch":
                values = parse_qs(parsed.query, keep_blank_values=True).get("v", [])
                candidate = values[0] if len(values) == 1 else ""
            else:
                match = re.fullmatch(r"/(?:shorts|live|embed)/([A-Za-z0-9_-]{11})", path)
                candidate = match.group(1) if match else ""
        elif host in {"youtube-nocookie.com", "www.youtube-nocookie.com"}:
            match = re.fullmatch(r"/embed/([A-Za-z0-9_-]{11})", path)
            candidate = match.group(1) if match else ""
        else:
            raise _invalid_url()
        if not _VIDEO_ID.fullmatch(candidate):
            raise _invalid_url()
        return candidate
    except (ValueError, UnicodeError) as exc:
        raise _invalid_url() from exc


def _report(callback: ProgressCallback | None, progress: int, message: str) -> None:
    if callback:
        callback(max(0, min(100, int(progress))), message)


def _options(language: str, model: str) -> str:
    language = (language or "auto").strip().lower().replace("_", "-")
    if language != "auto" and (
        not re.fullmatch(r"[a-z]{2,3}(?:-[a-z]{2,8})?", language)
        or language.split("-")[0] not in _WHISPER_LANGUAGES
    ):
        raise ServiceError("invalid_language", "不支持这个识别语言。", "请选择自动识别或列表中的语言。")
    if model not in MODELS:
        raise ServiceError("invalid_model", "不支持这个识别模型。", "请选择 tiny、base 或 small。")
    return language


def _proxy() -> str | None:
    try:
        return network.resolve_proxy()
    except ValueError as exc:
        raise ServiceError("invalid_proxy", "代理地址配置无效。", str(exc)) from exc


def network_status() -> dict[str, Any]:
    try:
        info = network.get_proxy_info()
        return {"proxy_configured": bool(info["url"]), "proxy_source": info["source"]}
    except ValueError:
        return {"proxy_configured": False, "proxy_source": "invalid"}


def _blocked_hint() -> str:
    info = network_status()
    if info["proxy_configured"]:
        return "已使用本机代理，但 YouTube 仍要求验证此视频。请切换可播放该视频的代理节点后重试，或上传已有音视频。连续点击重试通常无法解除验证。"
    return "YouTube 要求验证此视频。请先在浏览器检查是否可以直接播放；需要代理时，工具会读取 macOS 系统代理，也支持 YTT_PROXY。已有音视频可直接上传转写。"


class _TimeoutSession(requests.Session):
    def request(self, method: str, url: str, **kwargs: Any) -> requests.Response:
        kwargs.setdefault("timeout", (8, 18))
        return super().request(method, url, **kwargs)


def _session() -> requests.Session:
    session = _TimeoutSession()
    retries = Retry(total=1, connect=1, read=0, status=0, backoff_factor=0.2)
    session.mount("https://", HTTPAdapter(max_retries=retries))
    proxy = _proxy()
    # Use one explicit resolution for both HTTP libraries, including Finder launch
    # and YTT_PROXY=direct. Do not let requests silently choose a different route.
    session.trust_env = False
    session.verify = os.getenv("REQUESTS_CA_BUNDLE") or os.getenv("CURL_CA_BUNDLE") or True
    if proxy:
        session.proxies.update({"http": proxy, "https": proxy})
    return session


def _raise_caption_error(exc: Exception) -> None:
    if isinstance(exc, transcript_errors.RequestBlocked):
        raise ServiceError(
            "youtube_blocked", "YouTube 要求对此视频进行浏览器验证。",
            _blocked_hint(),
        ) from exc
    if isinstance(exc, (transcript_errors.TranscriptsDisabled, transcript_errors.NoTranscriptFound)):
        raise ServiceError(
            "no_subtitles", "这个视频没有可读取的字幕。", "选择智能模式或本地识别，使用音频生成文字稿。",
        ) from exc
    if isinstance(exc, (transcript_errors.VideoUnavailable, transcript_errors.VideoUnplayable,
                        transcript_errors.AgeRestricted)):
        raise ServiceError(
            "video_unavailable", "这个视频无法公开读取，可能已删除、设为私密，或有年龄 / 地区限制。",
            "请确认链接能公开播放；已有音视频文件可以直接上传转写。",
        ) from exc
    if isinstance(exc, (requests.RequestException, transcript_errors.YouTubeRequestFailed)):
        raise ServiceError(
            "network_error", "连接 YouTube 失败。", "检查网络或 YTT_PROXY / HTTPS_PROXY，然后重试；也可以上传本地文件。",
        ) from exc
    raise ServiceError(
        "caption_error", "暂时无法解析 YouTube 字幕。",
        "可重试，或更新 youtube-transcript-api；也可以切换本地识别或上传音视频。",
    ) from exc


def _clean_text(text: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(str(text))).strip()


def _number(value: Any, default: float = 0.0) -> float:
    try:
        number = float(value)
        return number if math.isfinite(number) else default
    except (TypeError, ValueError):
        return default


def _captions(video_id: str, language: str) -> dict[str, Any]:
    try:
        with _session() as session:
            transcripts = list(YouTubeTranscriptApi(http_client=session).list(video_id))
            available = [
                {"code": item.language_code, "name": item.language, "is_generated": item.is_generated}
                for item in transcripts
            ]
            if not transcripts:
                raise ServiceError("no_subtitles", "这个视频没有可读取的字幕。", "使用智能模式或本地识别生成文字稿。")
            if language == "auto":
                selected = min(transcripts, key=lambda item: bool(item.is_generated))
            else:
                candidates = [item for item in transcripts
                              if item.language_code.lower().split("-")[0] == language.split("-")[0]]
                if not candidates:
                    names = "、".join(dict.fromkeys(item.language for item in transcripts))
                    raise ServiceError(
                        "language_unavailable", "视频没有所选语言的字幕。",
                        f"可用字幕：{names}。请选择自动识别、可用语言，或使用本地识别；识别语言应与音频语言一致。",
                    )
                selected = min(candidates, key=lambda item: (
                    item.language_code.lower() != language, bool(item.is_generated)))
            fetched = selected.fetch()
            raw = fetched.to_raw_data() if hasattr(fetched, "to_raw_data") else fetched
            segments = []
            for item in raw:
                if isinstance(item, dict):
                    text, start, duration = item.get("text", ""), item.get("start", 0), item.get("duration", 0)
                else:
                    text, start, duration = item.text, item.start, item.duration
                text = _clean_text(text)
                if text:
                    segments.append({"start": round(max(0, _number(start)), 3),
                                     "duration": round(max(0, _number(duration)), 3), "text": text})
            if not segments:
                raise ServiceError("no_subtitles", "字幕内容为空。", "使用智能模式或本地识别生成文字稿。")
            segments.sort(key=lambda item: item["start"])
            duration = max(item["start"] + item["duration"] for item in segments)
            _check_duration(duration)
            return {
                "language": selected.language, "language_code": selected.language_code,
                "source": "auto_subtitles" if selected.is_generated else "manual_subtitles",
                "segments": segments, "duration": round(duration, 3), "available_languages": available,
            }
    except ServiceError:
        raise
    except Exception as exc:
        _raise_caption_error(exc)
    raise AssertionError("unreachable")


def _metadata(video_id: str) -> dict[str, str]:
    # oEmbed is small and does not require downloading a player or media formats.
    try:
        with _session() as session:
            response = session.get("https://www.youtube.com/oembed", params={
                "url": f"https://www.youtube.com/watch?v={video_id}", "format": "json",
            }, timeout=(5, 7))
            response.raise_for_status()
            data = response.json()
            return {"title": _clean_text(data.get("title", "")), "author": _clean_text(data.get("author_name", ""))}
    except (requests.RequestException, ValueError, TypeError, AttributeError):
        return {"title": f"YouTube · {video_id}", "author": ""}


def _check_duration(duration: float) -> None:
    if duration > MAX_DURATION_SECONDS:
        raise ServiceError("media_too_long", "暂时只支持 3 小时以内的音视频。", "请先把文件分成较短的片段。")


def _require_whisper() -> None:
    # Checking the package spec neither imports the inference runtime nor downloads weights.
    if importlib.util.find_spec("faster_whisper") is None:
        raise ServiceError("whisper_not_installed", "尚未安装本地语音识别组件。",
                           "运行 uv sync --extra whisper，或安装 faster-whisper；仅字幕模式不需要这个组件。")


def _check_media_info(info: dict[str, Any]) -> None:
    if info.get("is_live") or info.get("live_status") in {"is_live", "is_upcoming", "post_live"}:
        raise ServiceError("live_not_supported", "暂时不支持正在直播或尚未结束处理的视频。", "请在直播结束并生成回放后重试。")
    _check_duration(_number(info.get("duration")))
    if _number(info.get("filesize")) > MAX_MEDIA_BYTES:
        raise ServiceError("media_too_large", "音视频文件超过 250 MB。", "请先压缩音频或分成较小的片段。")


class _QuietLogger:
    def debug(self, message: str) -> None:
        pass

    def warning(self, message: str) -> None:
        pass

    def error(self, message: str) -> None:
        pass


def _download_error(exc: Exception) -> ServiceError:
    reason = str(exc).lower()
    if any(text in reason for text in ("sign in", "not a bot", "429", "403", "too many requests", "blocked")):
        return ServiceError("youtube_blocked", "YouTube 要求验证后才能下载此视频的音频。", _blocked_hint())
    if any(text in reason for text in ("private video", "unavailable", "removed", "age-restricted", "not available")):
        return ServiceError("video_unavailable", "视频无法公开下载，可能有访问限制或已被删除。",
                            "请确认视频能公开播放，或上传已有音视频文件。")
    if any(text in reason for text in ("timed out", "timeout", "connection", "resolve", "proxy", "ssl")):
        return ServiceError("network_error", "下载音频时网络连接失败。", "检查网络或 YTT_PROXY / HTTPS_PROXY 后重试。")
    if any(text in reason for text in ("javascript", "js runtime", "requested format is not available", "signature", "nsig")):
        return ServiceError("download_runtime_error", "暂时无法取得可下载的音频格式。",
                            "更新 yt-dlp[default]，并安装 Node.js 22+ 或 Deno 以支持 YouTube 的播放器验证。")
    return ServiceError("download_failed", "音频下载失败。", "重试或更新 yt-dlp[default]；也可以上传本地音视频。")


def _download_audio(video_id: str, directory: Path, callback: ProgressCallback | None) -> tuple[Path, dict[str, Any]]:
    def progress(data: dict[str, Any]) -> None:
        downloaded = _number(data.get("downloaded_bytes"))
        total = _number(data.get("total_bytes") or data.get("total_bytes_estimate"))
        if downloaded > MAX_MEDIA_BYTES or _number(data.get("total_bytes")) > MAX_MEDIA_BYTES:
            raise ServiceError("media_too_large", "下载的音频超过 250 MB，已停止。", "请上传更小的文件或分段处理。")
        if data.get("status") == "downloading":
            fraction = min(1, downloaded / total) if total else 0
            _report(callback, 15 + int(20 * fraction), "正在下载音频…")

    def match_filter(info: dict[str, Any], *, incomplete: bool = False) -> None:
        _check_media_info(info)

    options: dict[str, Any] = {
        "format": "bestaudio[ext=m4a]/bestaudio", "outtmpl": str(directory / "audio.%(ext)s"),
        "noplaylist": True, "quiet": True, "no_warnings": True, "logger": _QuietLogger(),
        "socket_timeout": 18, "retries": 1, "fragment_retries": 1, "extractor_retries": 1,
        "file_access_retries": 0, "max_filesize": MAX_MEDIA_BYTES,
        "progress_hooks": [progress], "match_filter": match_filter,
        "postprocessors": [], "fixup": "never", "cachedir": False,
        "restrictfilenames": True, "overwrites": False, "ignoreerrors": False,
        "allowed_extractors": ["youtube"], "enable_file_urls": False,
    }
    options["proxy"] = _proxy() or ""
    # EJS is bundled by yt-dlp[default]; no remote scripts or browser cookies are enabled.
    runtimes: dict[str, dict[str, str]] = {"deno": {}}
    node = os.getenv("YTT_NODE_PATH") or shutil.which("node")
    if node:
        runtimes["node"] = {"path": node}
    options["js_runtimes"] = runtimes
    try:
        with yt_dlp.YoutubeDL(options) as downloader:
            info = downloader.extract_info(f"https://www.youtube.com/watch?v={video_id}", download=True)
            if not info or info.get("_type") in {"playlist", "multi_video"}:
                raise ServiceError("video_unavailable", "没有取得可下载的单个视频。", "请提供具体视频的链接。")
            _check_media_info(info)
            files = [path for path in directory.glob("audio.*")
                     if path.is_file() and path.suffix not in {".part", ".ytdl", ".temp"}]
            if len(files) != 1:
                raise ServiceError("download_failed", "没有取得完整音频文件。", "可能达到 250 MB 限制，或下载被中断；请重试或上传本地文件。")
            if files[0].stat().st_size > MAX_MEDIA_BYTES:
                raise ServiceError("media_too_large", "音频文件超过 250 MB。", "请先分段处理。")
            return files[0], info
    except ServiceError:
        raise
    except Exception as exc:
        raise _download_error(exc) from exc


def _probe_media(path: Path) -> float:
    try:
        import av
        with av.open(str(path)) as container:
            if not container.streams.audio:
                raise ServiceError("no_audio", "这个文件没有可识别的音轨。", "请上传包含声音的音频或视频文件。")
            duration = _number(container.duration) / av.time_base
            if not duration:
                stream = container.streams.audio[0]
                duration = _number(stream.duration) * _number(stream.time_base)
            _check_duration(duration)
            return duration
    except ServiceError:
        raise
    except ImportError as exc:
        raise ServiceError("whisper_not_installed", "尚未安装本地语音识别组件。", "运行 uv sync --extra whisper，或安装 faster-whisper。") from exc
    except Exception as exc:
        raise ServiceError("invalid_media", "无法读取这个音视频文件。", "请确认文件完整，或转换为 MP3、M4A、WAV、MP4、WebM 后再上传。") from exc


@lru_cache(maxsize=1)
def _load_whisper_model(model: str) -> Any:
    try:
        from faster_whisper import WhisperModel
    except ImportError as exc:
        raise ServiceError("whisper_not_installed", "尚未安装本地语音识别组件。", "运行 uv sync --extra whisper，或安装 faster-whisper。") from exc
    try:
        return WhisperModel(model, device="cpu", compute_type="int8", cpu_threads=min(4, os.cpu_count() or 2),
                            num_workers=1, download_root=os.getenv("YTT_MODEL_DIR") or None)
    except Exception as exc:
        raise ServiceError("model_load_failed", "本地识别模型加载失败，首次使用需要下载模型。",
                           "请检查能否连接 Hugging Face，以及磁盘空间；可设置 HTTPS_PROXY 后重试。") from exc


def _transcribe(path: Path, language: str, model: str, callback: ProgressCallback | None) -> dict[str, Any]:
    if path.stat().st_size > MAX_MEDIA_BYTES:
        raise ServiceError("media_too_large", "音视频文件超过 250 MB。", "请先压缩或分段处理。")
    _report(callback, 38, "正在检查音轨…")
    duration = _probe_media(path)
    _report(callback, 40, f"正在加载 {model} 模型；首次使用需要下载，完成后会缓存到本机…")
    # Serialize inference as well as model loads to bound memory on local laptops.
    with _MODEL_LOCK:
        whisper = _load_whisper_model(model)
        _report(callback, 45, "开始在本机识别语音…")
        try:
            stream, info = whisper.transcribe(
                str(path), language=None if language == "auto" else language.split("-")[0],
                beam_size=5, vad_filter=True, condition_on_previous_text=False,
            )
            duration = _number(getattr(info, "duration", duration), duration)
            _check_duration(duration)
            segments = []
            for item in stream:
                _check_duration(_number(item.end))
                text = _clean_text(item.text)
                if text:
                    segments.append({"start": round(max(0, _number(item.start)), 3),
                                     "duration": round(max(0, _number(item.end) - _number(item.start)), 3), "text": text})
                fraction = min(1, _number(item.end) / duration) if duration else 0
                _report(callback, 45 + int(50 * fraction), f"正在识别语音… 已处理 {int(_number(item.end))} 秒")
        except ServiceError:
            raise
        except Exception as exc:
            raise ServiceError("transcription_failed", "本地语音识别失败。", "请确认文件包含人声且能正常播放；可以尝试较小模型或更短的片段。") from exc
    if not segments:
        raise ServiceError("no_speech", "没有识别到可转写的人声。", "请确认音轨包含清晰语音，或手动选择音频对应的语言。")
    code = str(getattr(info, "language", language if language != "auto" else ""))
    return {"language": _LANGUAGE_NAMES.get(code, code), "language_code": code, "source": "whisper",
            "segments": segments, "duration": round(duration or max(s["start"] + s["duration"] for s in segments), 3)}


def _result(video_id: str | None, title: str, author: str, source_url: str | None,
            transcription: dict[str, Any]) -> dict[str, Any]:
    return {"video_id": video_id, "title": title, "author": author, "source_url": source_url,
            **transcription, "created_at": datetime.now(timezone.utc).isoformat()}


def run_youtube(url: str, language: str = "auto", mode: str = "auto", model: str = "base",
                progress_callback: ProgressCallback | None = None) -> dict[str, Any]:
    video_id = extract_video_id(url)
    language = _options(language, model)
    if mode not in {"auto", "subtitles", "whisper"}:
        raise ServiceError("invalid_mode", "不支持这个转写模式。", "请选择智能模式、仅字幕或本地识别。")
    canonical = f"https://www.youtube.com/watch?v={video_id}"
    if mode != "whisper":
        _report(progress_callback, 8, "正在查找视频字幕…")
        try:
            transcription = _captions(video_id, language)
        except ServiceError as exc:
            if mode == "subtitles" or exc.code not in {"no_subtitles", "language_unavailable"}:
                raise
            _report(progress_callback, 12, "没有可用字幕，将下载音频并在本机识别…")
        else:
            _report(progress_callback, 90, "字幕已取得，正在读取视频信息…")
            metadata = _metadata(video_id)
            _report(progress_callback, 100, "文字稿已完成")
            return _result(video_id, metadata["title"], metadata["author"], canonical, transcription)
    else:
        _report(progress_callback, 10, "正在准备下载音频…")
    _require_whisper()
    with tempfile.TemporaryDirectory(prefix="ytt-audio-") as directory:
        path, info = _download_audio(video_id, Path(directory), progress_callback)
        transcription = _transcribe(path, language, model, progress_callback)
        title = _clean_text(info.get("title") or f"YouTube · {video_id}")
        author = _clean_text(info.get("uploader") or info.get("channel") or "")
        result = _result(video_id, title, author, canonical, transcription)
    _report(progress_callback, 100, "文字稿已完成，临时音频已清理")
    return result


def run_upload(path: str | Path, original_name: str, language: str = "auto", model: str = "base",
               progress_callback: ProgressCallback | None = None) -> dict[str, Any]:
    language = _options(language, model)
    media = Path(path)
    if not media.is_file():
        raise ServiceError("file_missing", "上传的文件不存在或已被清理。", "请重新上传音视频文件。")
    # The provided name is display-only, never used to construct filesystem paths.
    name = str(original_name).replace("\\", "/").rsplit("/", 1)[-1]
    title = _clean_text(name)[:250] or "本地音视频"
    transcription = _transcribe(media, language, model, progress_callback)
    _report(progress_callback, 100, "文字稿已完成")
    return _result(None, title, "", None, transcription)

from pathlib import Path
import sys
from types import SimpleNamespace
from unittest.mock import Mock, patch

import pytest
import requests
from youtube_transcript_api import _errors

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import service


VIDEO = "dQw4w9WgXcQ"


@pytest.mark.parametrize("value", [
    VIDEO, f"https://www.youtube.com/watch?v={VIDEO}&t=12", f"https://youtu.be/{VIDEO}?si=example",
    f"https://m.youtube.com/shorts/{VIDEO}", f"https://youtube.com/live/{VIDEO}",
    f"https://www.youtube.com/embed/{VIDEO}", f"youtube.com/watch?v={VIDEO}",
    f"https://www.youtube-nocookie.com/embed/{VIDEO}",
])
def test_supported_urls(value):
    assert service.extract_video_id(value) == VIDEO


@pytest.mark.parametrize("value", [
    f"https://youtube.com.evil.test/watch?v={VIDEO}", f"https://youtube.com@evil.test/watch?v={VIDEO}",
    f"https://user:password@youtube.com/watch?v={VIDEO}", f"http://127.0.0.1/watch?v={VIDEO}",
    f"file:///watch?v={VIDEO}", f"https://youtube.com:8000/watch?v={VIDEO}",
    f"https://youtu.be/{VIDEO}/extra", f"https://youtube.com/playlist?list={VIDEO}",
    f"https://youtube.com/watch?v={VIDEO}&v={VIDEO}", f"https://youtube.com/watch?v={VIDEO}%0A",
    f"https://youtube.com\\@evil.test/watch?v={VIDEO}", f"//youtube.com/watch?v={VIDEO}",
    "https://youtube.com/watch?v=bad", "", None,
])
def test_rejects_arbitrary_urls_and_ambiguous_ids(value):
    with pytest.raises(service.ServiceError, match="YouTube") as caught:
        service.extract_video_id(value)
    assert caught.value.code == "invalid_url"


def transcript(code="en", generated=False, text="Hello &amp; welcome", start=1, duration=2):
    item = Mock(language_code=code, language=code, is_generated=generated)
    item.fetch.return_value.to_raw_data.return_value = [{"text": text, "start": start, "duration": duration}]
    return item


def test_auto_prefers_manual_subtitle_and_does_not_load_whisper():
    generated = transcript(generated=True)
    manual = transcript(text="Manual   text")
    with patch.object(service, "YouTubeTranscriptApi") as api, \
            patch.object(service, "_metadata", return_value={"title": "Video", "author": "Author"}), \
            patch.object(service, "_transcribe") as whisper:
        api.return_value.list.return_value = [generated, manual]
        result = service.run_youtube(VIDEO)
    assert result["source"] == "manual_subtitles"
    assert result["segments"] == [{"text": "Manual text", "start": 1.0, "duration": 2.0}]
    assert result["duration"] == 3
    assert result["source_url"] == f"https://www.youtube.com/watch?v={VIDEO}"
    generated.fetch.assert_not_called()
    whisper.assert_not_called()


def test_requested_language_uses_its_generated_caption_over_other_language_manual():
    french, english = transcript("fr"), transcript("en", generated=True)
    with patch.object(service, "YouTubeTranscriptApi") as api:
        api.return_value.list.return_value = [french, english]
        result = service._captions(VIDEO, "en")
    assert result["language_code"] == "en"
    assert result["source"] == "auto_subtitles"
    french.fetch.assert_not_called()


def test_requested_regional_caption_prefers_exact_language():
    traditional, simplified = transcript("zh-TW", True), transcript("zh-Hans")
    with patch.object(service, "YouTubeTranscriptApi") as api:
        api.return_value.list.return_value = [simplified, traditional]
        assert service._captions(VIDEO, "zh-tw")["language_code"] == "zh-TW"


@pytest.mark.parametrize("error,code", [
    (_errors.RequestBlocked(VIDEO), "youtube_blocked"),
    (_errors.IpBlocked(VIDEO), "youtube_blocked"),
    (_errors.VideoUnavailable(VIDEO), "video_unavailable"),
    (_errors.AgeRestricted(VIDEO), "video_unavailable"),
    (_errors.YouTubeRequestFailed(VIDEO, requests.HTTPError("server")), "network_error"),
    (requests.Timeout("timeout"), "network_error"),
])
def test_real_library_exceptions_have_actionable_errors_and_never_download(error, code):
    with patch.object(service, "YouTubeTranscriptApi") as api, \
            patch.object(service, "_download_audio") as download:
        api.return_value.list.side_effect = error
        with pytest.raises(service.ServiceError) as caught:
            service.run_youtube(VIDEO)
    assert caught.value.code == code
    assert caught.value.hint
    download.assert_not_called()


def test_subtitles_only_reports_missing_subtitles():
    with patch.object(service, "YouTubeTranscriptApi") as api, patch.object(service, "_download_audio") as download:
        api.return_value.list.side_effect = _errors.TranscriptsDisabled(VIDEO)
        with pytest.raises(service.ServiceError) as caught:
            service.run_youtube(VIDEO, mode="subtitles")
    assert caught.value.code == "no_subtitles"
    download.assert_not_called()


def test_auto_falls_back_when_captions_are_disabled_and_cleans_download():
    temporary_paths = []
    def fake_download(video_id, directory, callback):
        temporary_paths.append(directory)
        media = directory / "audio.m4a"
        media.write_bytes(b"audio")
        return media, {"title": "Title", "uploader": "Channel"}
    with patch.object(service, "YouTubeTranscriptApi") as api, \
            patch.object(service, "_download_audio", side_effect=fake_download), \
            patch.object(service, "_transcribe", return_value={"source": "whisper", "segments": []}):
        api.return_value.list.side_effect = _errors.TranscriptsDisabled(VIDEO)
        result = service.run_youtube(VIDEO)
    assert result["source"] == "whisper"
    assert result["title"] == "Title"
    assert not temporary_paths[0].exists()


def test_audio_files_are_cleaned_even_when_transcription_fails():
    temporary_paths = []
    def fake_download(video_id, directory, callback):
        temporary_paths.append(directory)
        media = directory / "audio.m4a"
        media.write_bytes(b"audio")
        return media, {}
    with patch.object(service, "_download_audio", side_effect=fake_download), \
            patch.object(service, "_transcribe", side_effect=service.ServiceError("no_speech", "无语音")):
        with pytest.raises(service.ServiceError):
            service.run_youtube(VIDEO, mode="whisper")
    assert not temporary_paths[0].exists()


@pytest.mark.parametrize("mode", ["auto", "whisper"])
def test_missing_optional_whisper_never_downloads_audio_or_models(mode):
    with patch.object(service, "YouTubeTranscriptApi") as api, \
            patch.object(service.importlib.util, "find_spec", return_value=None) as find_spec, \
            patch.object(service, "_download_audio") as download, \
            patch.object(service, "_load_whisper_model") as load_model:
        api.return_value.list.side_effect = _errors.TranscriptsDisabled(VIDEO)
        with pytest.raises(service.ServiceError) as caught:
            service.run_youtube(VIDEO, mode=mode)
    assert caught.value.code == "whisper_not_installed"
    find_spec.assert_called_once_with("faster_whisper")
    download.assert_not_called()
    load_model.assert_not_called()


def test_ytt_proxy_takes_precedence_over_standard_environment_proxies(monkeypatch):
    monkeypatch.setenv("YTT_PROXY", "http://127.0.0.1:7890")
    monkeypatch.setenv("HTTPS_PROXY", "http://127.0.0.1:9999")
    with service._session() as session:
        assert session.proxies == {"http": "http://127.0.0.1:7890", "https": "http://127.0.0.1:7890"}
        assert session.trust_env is False


def test_system_proxy_is_explicit_for_requests():
    with patch.object(service.network, "resolve_proxy", return_value="http://127.0.0.1:7890"):
        with service._session() as session:
            assert session.proxies["https"] == "http://127.0.0.1:7890"
            assert session.trust_env is False
            assert session.verify is not False


def test_direct_mode_does_not_reenable_environment_proxy(monkeypatch):
    monkeypatch.setenv("YTT_PROXY", "direct")
    monkeypatch.setenv("HTTPS_PROXY", "http://127.0.0.1:9999")
    with service._session() as session:
        assert session.trust_env is False
        assert session.proxies == {}


def test_blocked_error_knows_proxy_is_configured_without_exposing_credentials(monkeypatch):
    monkeypatch.setenv("YTT_PROXY", "http://private-user:private-password@127.0.0.1:7890")
    with pytest.raises(service.ServiceError) as caught:
        service._raise_caption_error(_errors.RequestBlocked(VIDEO))
    error = caught.value
    assert "已使用本机代理" in error.hint
    assert "private-user" not in str(error.to_dict())
    assert "private-password" not in str(error.to_dict())


def test_blocked_error_without_proxy_does_not_claim_proxy_is_active(monkeypatch):
    with patch.object(service.network, "get_proxy_info", return_value={"url": None, "source": "direct"}):
        assert "已使用本机代理" not in service._blocked_hint()


def test_invalid_explicit_proxy_is_actionable_without_echoing_secret(monkeypatch):
    monkeypatch.setenv("YTT_PROXY", "http://private-user:private-password@127.0.0.1:bad")
    with pytest.raises(service.ServiceError) as caught:
        service._session()
    assert caught.value.code == "invalid_proxy"
    assert "private-password" not in str(caught.value.to_dict())


@pytest.mark.parametrize("info,code", [
    ({"is_live": True}, "live_not_supported"),
    ({"live_status": "is_upcoming"}, "live_not_supported"),
    ({"duration": 10801}, "media_too_long"),
    ({"filesize": 250 * 1024 * 1024 + 1}, "media_too_large"),
])
def test_media_limits_before_download(info, code):
    with pytest.raises(service.ServiceError) as caught:
        service._check_media_info(info)
    assert caught.value.code == code


def test_download_uses_only_canonical_video_url_and_enforces_streaming_limit(tmp_path):
    observed = {}
    class FakeYDL:
        def __init__(self, options):
            observed.update(options)
        def __enter__(self):
            return self
        def __exit__(self, *args):
            pass
        def extract_info(self, url, download):
            assert url == f"https://www.youtube.com/watch?v={VIDEO}"
            assert download is True
            observed["progress_hooks"][0]({"downloaded_bytes": service.MAX_MEDIA_BYTES + 1})
    with patch.object(service.yt_dlp, "YoutubeDL", FakeYDL):
        with pytest.raises(service.ServiceError) as caught:
            service._download_audio(VIDEO, tmp_path, None)
    assert caught.value.code == "media_too_large"
    assert "cookiesfrombrowser" not in observed
    assert observed["postprocessors"] == []
    assert observed["fixup"] == "never"


def test_local_transcription_consumes_lazy_segments_and_reports_progress(tmp_path):
    media = tmp_path / "voice.wav"
    media.write_bytes(b"audio")
    model = Mock()
    model.transcribe.return_value = (
        iter([SimpleNamespace(start=0, end=2.5, text=" One "), SimpleNamespace(start=3, end=4, text="Two")]),
        SimpleNamespace(language="en", duration=5),
    )
    progress = Mock()
    with patch.object(service, "_probe_media", return_value=5), patch.object(service, "_load_whisper_model", return_value=model):
        result = service.run_upload(media, "../../unsafe\\voice.wav", progress_callback=progress)
    assert result["title"] == "voice.wav"
    assert result["video_id"] is None
    assert result["language_code"] == "en"
    assert [segment["text"] for segment in result["segments"]] == ["One", "Two"]
    assert result["segments"][0]["duration"] == 2.5
    assert model.transcribe.call_args.kwargs["language"] is None
    assert progress.call_args.args[0] == 100


def test_unknown_speech_and_generator_failures_are_actionable(tmp_path):
    media = tmp_path / "voice.wav"
    media.write_bytes(b"audio")
    model = Mock()
    model.transcribe.return_value = (iter([]), SimpleNamespace(language="en", duration=5))
    with patch.object(service, "_probe_media", return_value=5), patch.object(service, "_load_whisper_model", return_value=model):
        with pytest.raises(service.ServiceError) as caught:
            service.run_upload(media, "voice.wav")
    assert caught.value.code == "no_speech"

    def failing_generator():
        raise ValueError("decode failed during generator iteration")
        yield  # pragma: no cover
    model.transcribe.return_value = (failing_generator(), SimpleNamespace(language="en", duration=5))
    with patch.object(service, "_probe_media", return_value=5), patch.object(service, "_load_whisper_model", return_value=model):
        with pytest.raises(service.ServiceError) as caught:
            service.run_upload(media, "voice.wav")
    assert caught.value.code == "transcription_failed"


def test_timeout_session_always_supplies_bounded_network_timeout():
    with patch.object(requests.Session, "request", return_value=Mock()) as request:
        with service._TimeoutSession() as session:
            session.get("https://www.youtube.com/")
    assert request.call_args.kwargs["timeout"] == (8, 18)

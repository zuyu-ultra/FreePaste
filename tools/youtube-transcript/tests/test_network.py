from unittest.mock import patch

import pytest

import network


@pytest.fixture(autouse=True)
def clean_proxy_environment(monkeypatch):
    for key in network._ENVIRONMENT_KEYS:
        monkeypatch.delenv(key, raising=False)
    with patch.object(network.urllib.request, "getproxies", return_value={}) as discover, \
            patch.object(network.urllib.request, "getproxies_macosx_sysconf", return_value={}, create=True):
        yield discover


def test_ytt_proxy_overrides_environment_and_system(monkeypatch, clean_proxy_environment):
    monkeypatch.setenv("YTT_PROXY", "http://127.0.0.1:7890")
    monkeypatch.setenv("HTTPS_PROXY", "http://other.test:8080")
    assert network.get_proxy_info() == {"url": "http://127.0.0.1:7890", "source": "environment"}
    clean_proxy_environment.assert_not_called()


@pytest.mark.parametrize("key", network._ENVIRONMENT_KEYS[1:])
def test_standard_environment_proxy_is_supported(key, monkeypatch):
    monkeypatch.setenv(key, "http://proxy.test:8080")
    assert network.resolve_proxy() == "http://proxy.test:8080"
    assert network.proxy_source() == "environment"


def test_environment_priority_is_stable(monkeypatch):
    for index, key in enumerate(reversed(network._ENVIRONMENT_KEYS[1:])):
        monkeypatch.setenv(key, f"http://proxy.test:{8000 + index}")
    assert network.resolve_proxy() == "http://proxy.test:8005"


def test_system_https_proxy_is_used_when_environment_is_empty(clean_proxy_environment):
    clean_proxy_environment.return_value = {"https": "http://127.0.0.1:7890", "http": "http://other.test:8080"}
    assert network.get_proxy_info() == {"url": "http://127.0.0.1:7890", "source": "system"}


def test_system_http_proxy_and_bare_host_port_are_supported(clean_proxy_environment):
    clean_proxy_environment.return_value = {"http": "127.0.0.1:7890"}
    assert network.resolve_proxy() == "http://127.0.0.1:7890"


def test_no_proxy_returns_direct_connection():
    assert network.get_proxy_info() == {"url": None, "source": "none"}


def test_empty_explicit_value_does_not_hide_system_proxy(monkeypatch, clean_proxy_environment):
    monkeypatch.setenv("YTT_PROXY", "  ")
    clean_proxy_environment.return_value = {"http": "http://127.0.0.1:7890"}
    assert network.proxy_source() == "system"


def test_explicit_direct_bypasses_environment_and_system(monkeypatch, clean_proxy_environment):
    monkeypatch.setenv("YTT_PROXY", " Direct ")
    monkeypatch.setenv("HTTPS_PROXY", "http://proxy.test:8080")
    assert network.get_proxy_info() == {"url": None, "source": "direct"}
    clean_proxy_environment.assert_not_called()


@pytest.mark.parametrize("value", [
    "http://proxy.test:8080/", "https://proxy.test:8443", "socks5://127.0.0.1:1080",
    "socks5h://127.0.0.1:1080", "http://user:secret@proxy.test:8080", "http://[::1]:7890",
])
def test_supported_proxy_urls(value, monkeypatch):
    monkeypatch.setenv("YTT_PROXY", value)
    assert network.resolve_proxy() == value.rstrip("/")


@pytest.mark.parametrize("value", [
    "ftp://user:secret@proxy.test:8080", "http://user:secret@", "http://user:secret@proxy.test:bad",
    "http://user:secret@proxy.test:65536", "http://proxy.test:0", "http://proxy.test/path",
    "http://proxy.test?secret=value", "http://proxy.test#secret", "http://proxy.test\nsecret",
    "http://proxy.test\\secret", "http://[::1",
])
def test_invalid_environment_proxy_raises_without_leaking_credentials(value, monkeypatch):
    monkeypatch.setenv("YTT_PROXY", value)
    with pytest.raises(ValueError) as caught:
        network.resolve_proxy()
    assert str(caught.value) == network._INVALID_PROXY
    assert "secret" not in str(caught.value)


def test_invalid_system_proxy_is_skipped(clean_proxy_environment):
    clean_proxy_environment.return_value = {"https": "ftp://proxy.test:21", "http": "http://127.0.0.1:7890"}
    assert network.get_proxy_info() == {"url": "http://127.0.0.1:7890", "source": "system"}


def test_system_lookup_failure_does_not_prevent_direct_connection(clean_proxy_environment):
    clean_proxy_environment.side_effect = OSError("System settings unavailable")
    assert network.get_proxy_info() == {"url": None, "source": "none"}


def test_no_proxy_environment_does_not_hide_macos_system_proxy(clean_proxy_environment):
    clean_proxy_environment.return_value = {"no": "localhost,127.0.0.1"}
    with patch.object(network.urllib.request, "getproxies_macosx_sysconf", return_value={"https": "http://127.0.0.1:7890"}):
        assert network.get_proxy_info() == {"url": "http://127.0.0.1:7890", "source": "system"}


def test_settings_are_resolved_fresh_without_saving_credentials(monkeypatch):
    monkeypatch.setenv("YTT_PROXY", "http://user:secret@proxy.test:8080")
    assert network.resolve_proxy() == "http://user:secret@proxy.test:8080"
    monkeypatch.setenv("YTT_PROXY", "direct")
    assert network.resolve_proxy() is None

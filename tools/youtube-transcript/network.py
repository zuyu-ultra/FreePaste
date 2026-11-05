"""Resolve one proxy consistently for captions, metadata and audio downloads.

``urllib.request.getproxies`` also reads the macOS network proxy settings.  Its
result is consulted after the explicit environment settings so an app launched
from Finder can use the same local proxy as the user's browser.
"""

from __future__ import annotations

import os
from typing import Literal, TypedDict
from urllib.parse import urlsplit, urlunsplit
import urllib.request


ProxySource = Literal["environment", "system", "none", "direct"]


class ProxyInfo(TypedDict):
    url: str | None
    source: ProxySource


_ENVIRONMENT_KEYS = (
    "YTT_PROXY", "HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy",
    "ALL_PROXY", "all_proxy",
)
_SUPPORTED_SCHEMES = {"http", "https", "socks5", "socks5h"}
_INVALID_PROXY = "代理地址无效，请使用 http://、https://、socks5:// 或 socks5h:// 地址。"


def _normalize_proxy(value: str) -> str:
    """Validate a proxy without ever including its credentials in errors."""
    candidate = value.strip()
    if not candidate or any(character.isspace() or ord(character) < 32 for character in candidate):
        raise ValueError(_INVALID_PROXY)
    if "\\" in candidate:
        raise ValueError(_INVALID_PROXY)
    # macOS normally returns a URL; host:port is also a common environment value.
    if "://" not in candidate:
        candidate = "http://" + candidate
    try:
        parsed = urlsplit(candidate)
        if (
            parsed.scheme not in _SUPPORTED_SCHEMES
            or not parsed.hostname
            or parsed.path not in {"", "/"}
            or parsed.query
            or parsed.fragment
            or parsed.port == 0
        ):
            raise ValueError(_INVALID_PROXY)
        return urlunsplit((parsed.scheme, parsed.netloc, "", "", ""))
    except ValueError:
        # urlsplit can include the original URL in a validation error.
        raise ValueError(_INVALID_PROXY) from None


def get_proxy_info() -> ProxyInfo:
    """Return the effective proxy and its origin, without caching credentials.

    YTT_PROXY has precedence over conventional environment settings.  Set it to
    ``direct`` to disable all proxies explicitly.  Invalid explicit settings
    raise a safe ValueError; unusable system settings are ignored.
    """
    for key in _ENVIRONMENT_KEYS:
        value = os.environ.get(key, "").strip()
        if not value:
            continue
        if key == "YTT_PROXY" and value.casefold() == "direct":
            return {"url": None, "source": "direct"}
        return {"url": _normalize_proxy(value), "source": "environment"}

    try:
        discovered = urllib.request.getproxies()
    except (OSError, ValueError):
        discovered = {}
    # On macOS getproxies() returns environmental NO_PROXY by itself instead of
    # consulting SystemConfiguration.  Try its native reader as a fallback so
    # a bypass list cannot accidentally hide an otherwise active system proxy.
    native_lookup = getattr(urllib.request, "getproxies_macosx_sysconf", None)
    for lookup in (lambda: discovered, native_lookup):
        if lookup is None:
            continue
        try:
            candidates = lookup()
        except (OSError, ValueError):
            continue
        for key in ("https", "http", "all", "socks"):
            value = candidates.get(key)
            if not isinstance(value, str) or not value.strip():
                continue
            try:
                return {"url": _normalize_proxy(value), "source": "system"}
            except ValueError:
                continue
    return {"url": None, "source": "none"}


def resolve_proxy() -> str | None:
    """Return the effective proxy URL, or None for a direct connection."""
    return get_proxy_info()["url"]


def proxy_source() -> ProxySource:
    """Return the effective proxy's origin without exposing its address."""
    return get_proxy_info()["source"]

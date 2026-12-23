"""The entry a tunnel on the host uses: loopback only, and trusted only there."""

from __future__ import annotations

import re
from pathlib import Path

_INFRA = Path(__file__).resolve().parents[3] / "infra" / "docker"


def _caddyfile() -> str:
    lines = (_INFRA / "Caddyfile").read_text(encoding="utf-8").splitlines()
    return "\n".join(line for line in lines if not line.strip().startswith("#"))


def test_the_tunnel_port_is_published_on_loopback_only() -> None:
    compose = (_INFRA / "compose.yaml").read_text(encoding="utf-8")

    published = re.findall(r'^\s+- "([^"\s]*\d+:\d+)"$', compose, flags=re.MULTILINE)

    # A tunnel already holds 443 on its own address, so these can be narrowed.
    assert "${MFA_PUBLIC_BIND:-}80:80" in published
    assert "${MFA_PUBLIC_BIND:-}443:443" in published
    assert [entry for entry in published if "8088" in entry] == ["127.0.0.1:8088:8088"]


def test_a_forwarded_address_is_believed_on_the_tunnel_port_only() -> None:
    config = _caddyfile()

    listeners = re.findall(r"servers([^{\n]*)\{([^}]*)\}", config)

    assert [name.strip() for name, _ in listeners] == [":8088"]
    assert config.count("trusted_proxies ") == 1
    assert "trusted_proxies " in listeners[0][1]


def test_the_api_is_told_one_address_that_caddy_settled_on() -> None:
    assert "header_up X-Forwarded-For {client_ip}" in _caddyfile()


def test_both_entries_share_the_same_rules() -> None:
    config = _caddyfile()

    for entry in (r"\{\$MFA_DOMAIN\}", r"http://:8088"):
        assert re.search(entry + r" \{\s*import api\s*\}", config)

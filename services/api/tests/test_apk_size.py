"""What stops a package that is too big, or built for the wrong processors.

`tool/check_apk_size.py` is run on synthetic packages, and the publishing
script is run whole with its commands replaced by stand-ins, because what has
to hold is that nothing leaves the machine.
"""

from __future__ import annotations

import os
import shutil
import stat
import subprocess
import sys
import zipfile
from pathlib import Path

import pytest

_TOOL = Path(__file__).resolve().parents[3] / "tool"
_CHECK = _TOOL / "check_apk_size.py"
_PHONES = ("arm64-v8a", "armeabi-v7a")
_SIGNER = "5d8f1fcc84ac318442a4b09b1898d18ac1cd4625b12d1a691ecc291deaa74668"


def _package(
    path: Path, *, megabytes: float = 1, processors: tuple[str, ...] = _PHONES
) -> Path:
    each = int(megabytes * 1_000_000 / max(len(processors), 1))
    with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as package:
        package.writestr("AndroidManifest.xml", b"synthetic")
        for processor in processors:
            package.writestr(f"lib/{processor}/libapp.so", bytes(each))
    return path


def _check(package: Path, **environment: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(  # noqa: S603
        [sys.executable, str(_CHECK), str(package)],
        env={"PATH": os.environ["PATH"], **environment},
        capture_output=True,
        text=True,
        check=False,
        timeout=60,
    )


def test_a_package_within_the_limit_passes_and_says_what_it_weighs(
    tmp_path: Path,
) -> None:
    result = _check(_package(tmp_path / "app.apk", megabytes=4))

    assert result.returncode == 0, result.stderr
    assert "4.0 MB" in result.stdout
    assert "arm64-v8a" in result.stdout
    assert "2.0 MB" in result.stdout


def test_a_package_over_fifty_megabytes_stops_and_says_how_to_go_on(
    tmp_path: Path,
) -> None:
    result = _check(_package(tmp_path / "app.apk", megabytes=50.5))

    assert result.returncode != 0
    assert "50.5 MB" in result.stderr
    assert "MFA_APK_LIMIT_MB" in result.stderr


def test_the_limit_can_be_raised_on_purpose(tmp_path: Path) -> None:
    package = _package(tmp_path / "app.apk", megabytes=50.5)

    assert _check(package, MFA_APK_LIMIT_MB="51").returncode == 0
    assert _check(package, MFA_APK_LIMIT_MB="50").returncode != 0


@pytest.mark.parametrize("limit", ["many", "", "0", "-5", "nan", "inf"])
def test_a_limit_that_is_not_a_size_is_refused(tmp_path: Path, limit: str) -> None:
    result = _check(_package(tmp_path / "app.apk"), MFA_APK_LIMIT_MB=limit)

    assert result.returncode != 0
    assert "MFA_APK_LIMIT_MB" in result.stderr


def test_code_for_an_emulator_is_refused(tmp_path: Path) -> None:
    result = _check(
        _package(tmp_path / "app.apk", processors=(*_PHONES, "x86_64")),
        MFA_APK_LIMIT_MB="500",
    )

    assert result.returncode != 0
    assert "x86_64" in result.stderr


@pytest.mark.parametrize("missing", _PHONES)
def test_a_package_that_leaves_phones_out_is_refused(
    tmp_path: Path, missing: str
) -> None:
    kept = tuple(name for name in _PHONES if name != missing)

    result = _check(_package(tmp_path / "app.apk", processors=kept))

    assert result.returncode != 0
    assert missing in result.stderr


def test_a_missing_or_broken_file_is_named(tmp_path: Path) -> None:
    broken = tmp_path / "broken.apk"
    broken.write_bytes(b"not a package")

    for package in (tmp_path / "absent.apk", broken):
        result = _check(package)
        assert result.returncode != 0
        assert package.name in result.stderr
        assert "Traceback" not in result.stderr


_ANALYZER = """#!/usr/bin/env bash
case "$2" in
  debuggable) echo false ;;
  version-name) echo 0.1.36.3000320 ;;
  version-code) echo 3000320 ;;
esac
"""
_APKSIGNER = f"""#!/usr/bin/env bash
echo "Signer #1 certificate SHA-256 digest: {_SIGNER}"
"""
_REMOTE = """#!/usr/bin/env bash
echo "$(basename "$0")" >> "$STUB_LOG"
"""


def _publish(tmp_path: Path, package: Path) -> tuple[int, str, list[str]]:
    stubs = tmp_path / "bin"
    stubs.mkdir()
    for name, body in {
        "apkanalyzer": _ANALYZER,
        "apksigner": _APKSIGNER,
        "ssh": _REMOTE,
        "scp": _REMOTE,
    }.items():
        stub = stubs / name
        stub.write_text(body, encoding="utf-8")
        stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
    log = tmp_path / "remote.log"
    result = subprocess.run(  # noqa: S603
        ["bash", str(_TOOL / "publish_android_release.sh"), "--apk", str(package)],  # noqa: S607
        env={
            "PATH": f"{stubs}:{os.environ['PATH']}",
            "APKANALYZER_BIN": str(stubs / "apkanalyzer"),
            "APKSIGNER_BIN": str(stubs / "apksigner"),
            "MFA_RELEASE_HOST": "nobody@releases.example.test",
            "MFA_RELEASE_PATH": "/synthetic/releases",
            "STUB_LOG": str(log),
        },
        capture_output=True,
        text=True,
        check=False,
        timeout=60,
    )
    calls = log.read_text(encoding="utf-8").split() if log.exists() else []
    return result.returncode, result.stderr, calls


@pytest.mark.skipif(
    shutil.which("bash") is None or shutil.which("unzip") is None,
    reason="the publishing script needs bash and unzip",
)
@pytest.mark.parametrize("megabytes, published", [(2, True), (50.5, False)])
def test_publishing_sends_nothing_when_the_package_is_too_big(
    tmp_path: Path, megabytes: float, published: bool
) -> None:
    package = _package(tmp_path / "app.apk", megabytes=megabytes)

    code, error, calls = _publish(tmp_path, package)

    assert (code == 0) is published, error
    assert bool(calls) is published

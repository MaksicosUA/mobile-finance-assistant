"""The answers the app is held to are the ones these rules give.

`tool/port/expected_answers.py` asks the production functions and writes the
files the Flutter suite reads. A file edited by hand, or left behind by a change
here, must not go unnoticed: then the app would be held to nobody's answer.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

import pytest

_ROOT = Path(__file__).resolve().parents[3]
_SCRIPT = _ROOT / "tool" / "port" / "expected_answers.py"
_FILES = (
    "test/fixtures/port/decimals.json",
    "test/fixtures/port/dates.json",
    "test/fixtures/port/zones.json",
    "test/fixtures/port/text.json",
    "lib/core/text/case_folding_table.dart",
)


def _run(*arguments: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(  # noqa: S603 - the repository's own script
        [sys.executable, str(_SCRIPT), *arguments],
        capture_output=True,
        text=True,
        check=False,
        timeout=120,
    )


@pytest.fixture(scope="module")
def written(tmp_path_factory: pytest.TempPathFactory) -> Path:
    folder = tmp_path_factory.mktemp("answers")
    result = _run("--into", str(folder))
    assert result.returncode == 0, result.stderr
    return folder


@pytest.mark.parametrize("name", _FILES)
def test_a_committed_file_is_what_the_rules_answer(written: Path, name: str) -> None:
    committed = _ROOT / name

    assert committed.exists()
    assert committed.read_bytes() == (written / name).read_bytes(), (
        "Run tool/port/expected_answers.py instead of editing the file."
    )


def test_one_changed_number_is_noticed(written: Path, tmp_path: Path) -> None:
    copy = tmp_path / "copy"
    shutil.copytree(written, copy)
    edited = copy / _FILES[0]
    text = edited.read_text(encoding="utf-8")
    edited.write_text(text.replace('"12.50"', '"12.51"', 1), encoding="utf-8")

    result = _run("--check", "--into", str(copy))

    assert result.returncode != 0
    assert _FILES[0] in result.stderr
    assert _FILES[1] not in result.stderr

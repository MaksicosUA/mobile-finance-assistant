#!/usr/bin/env python3
"""Says what a package weighs, and stops one that is too big to hand out.

    tool/check_apk_size.py PATH_TO_APK

A phone runs code for its own processor only, so a package carries the two kinds
phones have and nothing for emulators. The limit is a wish, not a wall:
MFA_APK_LIMIT_MB raises it, and having to write that down is the point.
"""

from __future__ import annotations

import math
import os
import sys
import zipfile
from collections import Counter
from pathlib import Path

PHONES = ("arm64-v8a", "armeabi-v7a")
DEFAULT_LIMIT_MB = "50"
MEGABYTE = 1_000_000


def _limit() -> float:
    written = os.environ.get("MFA_APK_LIMIT_MB", DEFAULT_LIMIT_MB)
    try:
        limit = float(written)
    except ValueError:
        limit = math.nan
    if not math.isfinite(limit) or limit <= 0:
        raise SystemExit(
            f"MFA_APK_LIMIT_MB must be a size in megabytes, not {written!r}."
        )
    return limit


def _parts(apk: Path) -> Counter[str]:
    parts: Counter[str] = Counter()
    try:
        with zipfile.ZipFile(apk) as package:
            for entry in package.infolist():
                folders = entry.filename.split("/")
                native = folders[0] == "lib" and len(folders) > 2
                parts[folders[1] if native else "everything else"] += (
                    entry.compress_size
                )
    except (OSError, zipfile.BadZipFile) as error:
        raise SystemExit(f"{apk.name} cannot be read as a package: {error}") from error
    return parts


def main(arguments: list[str]) -> None:
    if len(arguments) != 1:
        raise SystemExit("Usage: check_apk_size.py PATH_TO_APK")
    apk = Path(arguments[0])
    limit = _limit()
    parts = _parts(apk)
    size = apk.stat().st_size / MEGABYTE

    print(f"{apk.name}: {size:.1f} MB, limit {limit:g} MB")
    for name, weight in parts.most_common():
        print(f"  {name}: {weight / MEGABYTE:.1f} MB")

    processors = set(parts) - {"everything else"}
    if missing := [name for name in PHONES if name not in processors]:
        raise SystemExit(f"No code for {', '.join(missing)}: some phones are left out.")
    if extra := sorted(processors - set(PHONES)):
        raise SystemExit(f"Code for {', '.join(extra)}: no phone runs it.")
    if size > limit:
        raise SystemExit(
            f"{size:.1f} MB is over the limit of {limit:g} MB. Find what grew, or "
            "raise MFA_APK_LIMIT_MB on purpose."
        )


if __name__ == "__main__":
    main(sys.argv[1:])

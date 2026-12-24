#!/usr/bin/env python3
"""Writes down what the Python rules answer, for the Dart ones to be held to.

    python tool/port/expected_answers.py           write the files
    python tool/port/expected_answers.py --check   fail if a file is not current

The rules are moving into the app (ADR 0037, ADR 0040). Until the server is off
it is the judge: the answers below come from the functions it runs, over made-up
input, and never from whoever writes the Dart. Needs the backend's own packages.

One difference is on purpose. Python keeps the sign of a zero, "-0.00"; the app
does not, so a zero is written here without one.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import random
import re
import sys
import unicodedata
import zoneinfo
from collections.abc import Callable, Iterable, Iterator
from datetime import UTC, date, datetime, timedelta
from decimal import ROUND_DOWN, ROUND_HALF_EVEN, Decimal
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "services" / "api" / "src"))

from mobile_finance_api.decimal_math import wide_decimal_context  # noqa: E402
from mobile_finance_api.models import DECIMAL_PATTERN, _decimal_string  # noqa: E402
from mobile_finance_api.planned_cost_contracts import local_today  # noqa: E402
from mobile_finance_api.planned_cost_recurrence import add_months  # noqa: E402
from mobile_finance_api.postgres_home_repository import (  # noqa: E402
    _empty_snapshot_time,
)
from mobile_finance_api.timezones import validated_iana_timezone_key  # noqa: E402

FIXTURES = "test/fixtures/port"
FOLDING_TABLE = "lib/core/text/case_folding_table.dart"
FIRST_YEAR, LAST_YEAR = 1970, 2037
EPOCH = datetime(1970, 1, 1, tzinfo=UTC)

# The pinned `tzdata` package and nothing from the machine this runs on.
zoneinfo.reset_tzpath(to=[])


# --- numbers -----------------------------------------------------------------


def _text(value: Decimal) -> str:
    return _decimal_string(abs(value) if value.is_zero() else value)


def _rounded(value: Decimal, scale: int, rounding: str) -> str:
    return _text(value.quantize(Decimal(1).scaleb(-scale), rounding=rounding))


def _random_decimal(source: random.Random) -> str:
    # Mostly amounts people write, and one in five as wide as a column holds.
    whole, scale = (15, 18) if source.randrange(5) == 0 else (6, 4)
    digits = str(source.randrange(10 ** source.randint(1, whole)))
    places = source.randint(0, scale)
    fraction = "".join(str(source.randrange(10)) for _ in range(places))
    sign = "-" if source.randrange(4) == 0 else ""
    text = f"{digits}.{fraction}" if places else digits
    return text if Decimal(text).is_zero() else sign + text


def decimals() -> dict[str, object]:
    source = random.Random(20261224)  # noqa: S311 - made-up numbers, not secrets
    written = [
        *("0", "0.00", "100", "12.50", "0.000000000000000001", "-0.5", "-0", "-0.00"),
        "999999999999999.999999999999999999",
        "-999999999999999.999999999999999999",
    ]
    candidates = [
        *("1,5", "1e3", "+5", "", " 5", "5 ", ".5", "5.", "007", "00", "-", "--1"),
        *("NaN", "Infinity", "-Infinity", "1_000", "1 000", "0x10", "1.2.3", "٣"),
        *("−5", "5\n", "-.5", "1.", "01.5", "-01"),
    ]
    refused = [text for text in candidates if not re.fullmatch(DECIMAL_PATTERN, text)]
    with wide_decimal_context():
        pairs = []
        while len(pairs) < 2000:
            left, right = _random_decimal(source), _random_decimal(source)
            a, b = Decimal(left), Decimal(right)
            quotient = None if b.is_zero() else a / b
            pairs.append(
                [
                    left,
                    right,
                    _text(a + b),
                    _text(a - b),
                    _text(a * b),
                    int(a.compare(b)),
                    quotient
                    if quotient is None
                    else _rounded(quotient, 18, ROUND_DOWN),
                    quotient
                    if quotient is None
                    else _rounded(quotient, 18, ROUND_HALF_EVEN),
                ]
            )
        rounded = [
            [
                text,
                scale,
                _rounded(Decimal(text), scale, ROUND_DOWN),
                _rounded(Decimal(text), scale, ROUND_HALF_EVEN),
            ]
            for text in (
                *("2.5", "3.5", "-2.5", "-3.5", "-2.55", "2.45", "0.05", "-0.05"),
                *("0.5", "1.5", "-0.001", "0.999", "-0.999", "12.5", "0", "1000"),
                *("2.500000000000000001", "2.499999999999999999", "99.995"),
            )
            for scale in (0, 1, 2, 3)
        ]
    return {
        "written": [[text, _text(Decimal(text))] for text in written],
        "refused": refused,
        "rounded": rounded,
        "pairs": pairs,
    }


# --- dates -------------------------------------------------------------------


def _date_or_none(text: str) -> str | None:
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", text):
        return None
    try:
        return date.fromisoformat(text).isoformat()
    except ValueError:
        return None


def dates() -> dict[str, object]:
    texts = [
        *("2027-01-31", "2028-02-29", "1900-01-01", "2100-12-31", "2000-02-29"),
        *("2027-02-29", "1900-02-29", "2100-02-29", "2027-13-01", "2027-00-10"),
        *("2027-04-31", "2027-01-00", "27-1-1", "2027-1-1", "20270101", ""),
        *("2027-W01-1", "2027-01-01T00:00:00", " 2027-01-01", "2027-01-01\n"),
        *("0000-01-01", "-2027-01-01", "2027/01/01", "٢٠٢٧-٠١-٠١"),
    ]
    anchors = [
        *(date(2027, 1, 31), date(2028, 1, 31), date(2027, 3, 30), date(2028, 2, 29)),
        *(date(2027, 12, 15), date(2027, 8, 31), date(1999, 11, 30)),
    ]
    months = [*range(-14, 15), -120, 120, 1200]
    days = [-1000, -366, -31, -1, 0, 1, 28, 31, 365, 366, 1461, 40000]
    starts = [
        *(date(2027, 3, 27), date(2027, 3, 28), date(2027, 10, 30), date(2027, 10, 31)),
        *(date(2028, 2, 28), date(2027, 12, 31), date(1970, 1, 1)),
    ]
    return {
        "parsed": [[text, _date_or_none(text)] for text in texts],
        "months": [
            [str(anchor), count, str(add_months(anchor=anchor, months=count))]
            for anchor in anchors
            for count in months
        ],
        "days": [
            [str(start), count, str(start + timedelta(days=count))]
            for start in starts
            for count in days
        ],
    }


# --- timezones ---------------------------------------------------------------


def _offset(zone: ZoneInfo, seconds: int) -> int:
    local = (EPOCH + timedelta(seconds=seconds)).astimezone(zone)
    offset = local.utcoffset()
    if offset is None:
        raise ValueError("an aware moment has an offset")
    return int(offset.total_seconds())


def _changes(zone: ZoneInfo) -> Iterator[tuple[int, int]]:
    """Every moment the offset changes, to the second, and what it becomes."""

    step = 86_400
    start = int((datetime(FIRST_YEAR, 1, 1, tzinfo=UTC) - EPOCH).total_seconds())
    end = int((datetime(LAST_YEAR + 1, 1, 1, tzinfo=UTC) - EPOCH).total_seconds())
    known = _offset(zone, start)
    yield start, known
    for day in range(start + step, end, step):
        current = _offset(zone, day)
        if current == known:
            continue
        low, high = day - step, day
        while high - low > 1:
            middle = (low + high) // 2
            low, high = (
                (middle, high) if _offset(zone, middle) == known else (low, middle)
            )
        known = current
        yield high, known


def _offered_zones() -> list[str]:
    source = ROOT / "lib/features/timezone/domain/timezone_options.dart"
    names = re.findall(r"TimezoneOption\('([^']+)'\)", source.read_text("utf-8"))
    if len(names) < 50:
        raise SystemExit("The app's list of timezones was not found where it was.")
    return names


def _season_digest(name: str) -> str:
    zone = ZoneInfo(name)
    offsets = (
        _offset(
            zone,
            int((datetime(year, month, 15, 12, tzinfo=UTC) - EPOCH).total_seconds()),
        )
        for year in range(FIRST_YEAR, LAST_YEAR + 1)
        for month in (1, 4, 7, 10)
    )
    return hashlib.sha256(",".join(map(str, offsets)).encode()).hexdigest()[:16]


def _accepted(name: str) -> bool:
    try:
        return validated_iana_timezone_key(name) == name
    except (ValueError, OSError):
        # A folder of the database, "Europe", is an OSError the backend does not
        # expect. The app refuses it like any other name it does not know.
        return False


def _day_starts() -> Iterator[list[str]]:
    names = (
        *("America/Havana", "Asia/Beirut", "Africa/Cairo", "America/Santiago"),
        *("America/Sao_Paulo", "America/Asuncion", "Asia/Tehran", "Asia/Gaza"),
        *("Europe/Berlin", "Europe/Kyiv", "America/New_York", "Pacific/Apia"),
    )
    long_ago = datetime(1900, 1, 1, tzinfo=UTC)
    for name in names:
        zone = ZoneInfo(name)
        around: set[date] = {date(2027, 1, 1), date(2027, 7, 1)}
        for moment, _ in list(_changes(zone))[1:]:
            day = (EPOCH + timedelta(seconds=moment)).astimezone(zone).date()
            around |= {day - timedelta(days=1), day, day + timedelta(days=1)}
        for day in sorted(around):
            start = _empty_snapshot_time(
                profile_updated_at=long_ago, month_start=day, timezone=zone
            )
            yield [name, str(day), start.isoformat().replace("+00:00", "Z")]


def zones() -> dict[str, object]:
    offered = _offered_zones()
    candidates = [
        *("Mars/Base", "localtime", "Factory", "posixrules", "", " Europe/Berlin"),
        *("Europe/Berlin ", "europe/berlin", "Europe", "Europe/", "../etc/passwd"),
        *("Europe/Berlin\n", "/Europe/Berlin", "A" * 200, "CEST", "+02:00"),
    ]
    refused = [name for name in candidates if not _accepted(name)]
    accepted = sorted(filter(_accepted, zoneinfo.available_timezones()))
    moments = [
        *(datetime(2026, 12, 31, 22, 30, tzinfo=UTC), datetime(2027, 1, 1, tzinfo=UTC)),
        *(datetime(2027, 3, 28, 0, 59, 59, tzinfo=UTC),),
        *(datetime(2027, 6, 30, 21, tzinfo=UTC), datetime(2028, 2, 29, 11, tzinfo=UTC)),
        *(datetime(2027, 6, 30, 20, 59, 59, 999_000, tzinfo=UTC),),
    ]
    return {
        "refused": refused,
        "seasons": [[name, _season_digest(name)] for name in accepted],
        "changes": [
            [name, [value for change in _changes(ZoneInfo(name)) for value in change]]
            for name in offered
        ],
        "dates": [
            [
                name,
                moment.isoformat().replace("+00:00", "Z"),
                str(local_today(now_utc=moment, timezone=ZoneInfo(name))),
            ]
            for name in offered
            for moment in moments
        ],
        "dayStarts": list(_day_starts()),
    }


# --- text --------------------------------------------------------------------


def _characters() -> Iterator[str]:
    return (chr(code) for code in range(0x110000) if not 0xD800 <= code < 0xE000)


def _ranges(holds: Callable[[str], bool]) -> list[list[int]]:
    ranges: list[list[int]] = []
    for character in _characters():
        if not holds(character):
            continue
        code = ord(character)
        if ranges and ranges[-1][1] == code - 1:
            ranges[-1][1] = code
        else:
            ranges.append([code, code])
    return ranges


def _changed(change: Callable[[str], str]) -> list[list[str]]:
    return [
        [character, change(character)]
        for character in _characters()
        if change(character) != character
    ]


def _nfc(text: str) -> str:
    return unicodedata.normalize("NFC", text)


def text() -> dict[str, object]:
    word = re.compile(r"\w")
    boundary = re.compile(r"\b")
    phrases = [
        *("и\u0306", "Кофе с моло\u0301ком", "і\u0308жа", "u\u0308ber", "ё", "е\u0308"),
        *("Straße", "STRASSE", "ПРОДУКТЫ", "продукты", "Ёлка", "елка", "ЇЖАК"),
        *("Œuvre", "İstanbul", "ΣΊΣΥΦΟΣ", "ﬁnanzen", "Ǆ", "ŉ", "Ⅷ", "ẞ"),
        *("Кофе за 40 грн.", "m'aidez", "п'ять", "за заправку", "a_b", "x²", "½"),
        *("", " ", "…", "кофе,чай", "(кофе)", "10€", "Größe: 5", "가\u11a8"),
        *("\U0001f600Кофе", "Чай \U0001f600 и Кофе"),
    ]
    return {
        "nfc": _changed(_nfc),
        "folded": _changed(str.casefold),
        "wordCharacters": _ranges(lambda character: word.match(character) is not None),
        "unassigned": _ranges(
            lambda character: unicodedata.category(character) == "Cn"
        ),
        "phrases": [
            [
                phrase,
                _nfc(phrase),
                phrase.casefold(),
                # Where \b falls, counted the way Dart counts: in UTF-16 units.
                [
                    len(phrase[: found.start()].encode("utf-16-le")) // 2
                    for found in boundary.finditer(phrase)
                ],
            ]
            for phrase in phrases
        ],
    }


def _folding_runs() -> Iterator[str]:
    """Single letters as runs: `first-last+distance`, every second one as `/`."""

    single = [
        (ord(character), ord(folded))
        for character, folded in _changed(str.casefold)
        if len(folded) == 1
    ]
    index = 0
    while index < len(single):
        first, target = single[index]
        distance = target - first
        last, step = first, 0
        while index + 1 < len(single):
            code, folded = single[index + 1]
            gap = code - last
            if folded - code != distance or gap > 2 or (step and gap != step):
                break
            step, last, index = gap, code, index + 1
        index += 1
        yield f"{first:x}{'/' if step == 2 else '-'}{last:x}{distance:+d}"


def _dart_string(name: str, parts: Iterable[str]) -> str:
    lines, line = [], ""
    for part in parts:
        if len(line) + len(part) + 1 > 72:
            lines.append(line)
            line = ""
        line += part + ";"
    lines.append(line)
    body = "\n".join(f"    '{line}'" for line in lines)
    return f"const String {name} =\n{body};\n"


def folding_table() -> str:
    several = (
        f"{ord(character):x}=" + ",".join(f"{ord(letter):x}" for letter in folded)
        for character, folded in _changed(str.casefold)
        if len(folded) > 1
    )
    return (
        "// Written by tool/port/expected_answers.py from Python's `str.casefold`,\n"
        f"// Unicode {unicodedata.unidata_version}. Do not edit it by hand.\n\n"
        "/// Runs of letters and the distance to their folded form: `first-last+n`,\n"
        "/// or `first/last+n` where only every second letter folds.\n"
        + _dart_string("caseFoldingRuns", _folding_runs())
        + "\n/// Letters that fold into several.\n"
        + _dart_string("caseFoldingExpansions", several)
    )


# --- files -------------------------------------------------------------------


def _json(sections: dict[str, object]) -> str:
    """One entry to a line, so a change shows as the lines that changed."""

    parts = []
    for name, entries in sections.items():
        if not isinstance(entries, list) or not entries:
            raise SystemExit(f"{name} came out empty")
        rows = ",\n".join(json.dumps(entry, separators=(",", ":")) for entry in entries)
        parts.append(f"{json.dumps(name)}:[\n{rows}\n]")
    return "{" + ",\n".join(parts) + "}\n"


def files() -> dict[str, str]:
    return {
        f"{FIXTURES}/decimals.json": _json(decimals()),
        f"{FIXTURES}/dates.json": _json(dates()),
        f"{FIXTURES}/zones.json": _json(zones()),
        f"{FIXTURES}/text.json": _json(text()),
        FOLDING_TABLE: folding_table(),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Expected answers for the app.")
    parser.add_argument("--check", action="store_true", help="compare, write nothing")
    parser.add_argument("--into", type=Path, default=ROOT, help="another folder")
    options = parser.parse_args()
    stale = []
    for name, content in files().items():
        path = options.into / name
        if options.check:
            if not path.exists() or path.read_bytes() != content.encode():
                stale.append(name)
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content.encode())
    if stale:
        raise SystemExit(
            "Not what the Python rules answer: " + ", ".join(stale) + ".\n"
            "Run tool/port/expected_answers.py instead of editing them."
        )


if __name__ == "__main__":
    main()

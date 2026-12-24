"""The words the app suggests, read by the parser that has to find them.

The dictionary lives in the app (ADR 0038) and the matching lives here, so
neither suite alone can say whether a suggested word catches a sentence. The
Flutter suite holds the app to the same fixture; this one holds the fixture to
the parser.
"""

from __future__ import annotations

import json
from datetime import date
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
from pydantic import TypeAdapter

import mobile_finance_api.text_entry as parser
import mobile_finance_api.text_entry_languages as languages
from mobile_finance_api.category_contracts import (
    CatalogueLanguage,
    CategoryKeyword,
    seeded_category_keywords,
)
from mobile_finance_api.text_entry import (
    CategoryOption,
    ParsedOperation,
    parse_operation_text,
)

_REPOSITORY_ROOT = Path(__file__).resolve().parents[3]
_FIXTURE: dict[str, Any] = json.loads(
    (_REPOSITORY_ROOT / "test" / "fixtures" / "category_words.json").read_text(
        encoding="utf-8"
    )
)
_LANGUAGES: tuple[CatalogueLanguage, ...] = ("ru", "uk", "en", "de")
_SEEDED_INCOME = {"salary", "freelance", "gifts_in", "interest"}
_TODAY = date(2026, 12, 24)


def _words(topic: dict[str, Any], language: str) -> tuple[str, ...]:
    return tuple(topic["words"][language]) + tuple(topic["common"])


def _catalogue(language: CatalogueLanguage) -> dict[str, CategoryOption]:
    """Every topic at once, beside the seeded set: the hardest case.

    Names start with a sign no sentence has, so only words can match.
    """

    options = {
        f"seeded:{key}": CategoryOption(
            category_id=uuid4(),
            name=f"~{key}",
            direction="income" if key in _SEEDED_INCOME else "expense",
            keywords=words,
        )
        for key, words in seeded_category_keywords(language).items()
    }
    for topic in _FIXTURE["topics"]:
        options[topic["id"]] = CategoryOption(
            category_id=uuid4(),
            name=f"~{topic['id']}",
            direction=topic["direction"],
            keywords=_words(topic, language),
        )
    return options


def _read(
    phrase: str, options: dict[str, CategoryOption]
) -> tuple[ParsedOperation, str | None, str | None]:
    parsed = parse_operation_text(
        text=phrase, today=_TODAY, categories=tuple(options.values())
    )
    names = {option.category_id: key for key, option in options.items()}
    return (
        parsed,
        names.get(parsed.category_id) if parsed.category_id else None,
        names.get(parsed.other_category_id) if parsed.other_category_id else None,
    )


@pytest.mark.parametrize(
    ("language", "topic", "phrase"),
    [
        (language, topic["id"], phrase)
        for language in _LANGUAGES
        for topic in _FIXTURE["topics"]
        for phrase in topic["phrases"][language]
    ],
)
def test_p09_a_sentence_reaches_its_topic(
    language: CatalogueLanguage, topic: str, phrase: str
) -> None:
    parsed, reached, other = _read(phrase, _catalogue(language))

    # A sentence with no direction asks first, and the answer brings the topic.
    assert reached == topic or ("DIRECTION_NOT_CLEAR" in parsed.gaps and other == topic)


def test_p10_the_sentence_this_began_with() -> None:
    parsed, reached, _ = _read(
        "Получил доход от криптовалюты 100 евро", _catalogue("ru")
    )

    assert parsed.operation_type == "income"
    assert parsed.amount == 100
    assert reached == "crypto"
    assert parsed.gaps == ()


@pytest.mark.parametrize("language", _LANGUAGES)
def test_p11_no_suggested_word_begins_a_number_a_currency_or_a_date(
    language: CatalogueLanguage,
) -> None:
    kinds = ("numerals", "currencies", "dates")
    for topic in _FIXTURE["topics"]:
        for word in _words(topic, language):
            caught = [
                known
                for kind in kinds
                for known in _FIXTURE["neverOffered"][kind]
                if known.startswith(parser._folded(word))
            ]
            assert not caught, (topic["id"], word, caught[:3])


@pytest.mark.parametrize("case", _FIXTURE["mustNotReach"], ids=lambda c: c["phrase"])
def test_p12_a_short_word_does_not_catch_a_stranger(case: dict[str, str]) -> None:
    language: Any = case["language"]
    _, reached, _ = _read(case["phrase"], _catalogue(language))

    assert reached != case["topic"]


@pytest.mark.parametrize("case", _FIXTURE["knownMisses"], ids=lambda c: c["phrase"])
def test_the_longer_word_still_wins(case: dict[str, str]) -> None:
    """Written down as a limit, so that a change to it is noticed."""

    language: Any = case["language"]
    _, reached, _ = _read(case["phrase"], _catalogue(language))

    assert reached in (case["reached"], f"seeded:{case['reached']}")


def test_p04_a_family_is_not_seventy() -> None:
    kept = tuple(_FIXTURE["wordForms"]["Семья"])
    family = {
        "family": CategoryOption(
            category_id=uuid4(), name="~", direction="expense", keywords=kept
        )
    }

    assert _read("семьдесят евро за билет", family)[1] is None
    # The control: cut to its stem, it does catch the numeral.
    cut = {
        "family": CategoryOption(
            category_id=uuid4(), name="~", direction="expense", keywords=("семь",)
        )
    }
    assert _read("семьдесят евро за билет", cut)[1] == "family"


@pytest.mark.parametrize(
    ("word", "phrase"),
    [
        ("криптовалюта", "доход от криптовалюты 100"),
        ("подгузники", "пачка подгузников 15"),
        ("ребёнок", "ребенок 15"),
        ("ребёнок", "ребёнок 15"),
        ("аквапарк", "в аквапарке 40"),
    ],
)
def test_z03_a_kept_word_finds_its_other_forms(word: str, phrase: str) -> None:
    kept = tuple(_FIXTURE["wordForms"][word])
    options = {
        direction: CategoryOption(
            category_id=uuid4(), name="~", direction=direction, keywords=kept
        )
        for direction in ("expense", "income")
    }

    assert _read(phrase, options)[1] is not None


@pytest.mark.parametrize("language", _LANGUAGES)
def test_every_suggested_word_is_one_the_server_accepts(
    language: CatalogueLanguage,
) -> None:
    keyword = TypeAdapter[str](CategoryKeyword)
    for topic in _FIXTURE["topics"]:
        for word in _words(topic, language):
            assert keyword.validate_python(word) == word


def test_the_words_never_offered_are_the_parsers_own() -> None:
    """The app cannot see these tables, so the fixture must not fall behind."""

    listed = _FIXTURE["neverOffered"]
    numerals = {
        *parser._SPOKEN_UNITS,
        *parser._SPOKEN_MULTIPLIERS,
        *languages._GERMAN_BELOW_HUNDRED,
        *languages.HUNDRED_WORDS,
    }
    dates = {
        *parser._MONTHS,
        *parser._WEEKDAYS,
        *parser._TIME_UNITS,
        *parser._ORDINAL_DAYS,
    }
    verbs = {
        word
        for word in (*parser._INCOME_WORDS, *parser._EXPENSE_WORDS)
        if " " not in word
    }

    def long_enough(words: set[str]) -> set[str]:
        return {word for word in words if len(word) > 2}

    assert long_enough(numerals) <= set(listed["numerals"])
    assert long_enough(set(parser._CURRENCY_WORDS)) <= set(listed["currencies"])
    assert long_enough(dates) <= set(listed["dates"])
    # «Зарплата» and «премия» state a direction and are also what a category is
    # about, so they may be remembered; the rest only say that money moved.
    assert long_enough(verbs) <= {*listed["verbs"], *_FIXTURE["moneyNouns"]}


@pytest.mark.parametrize("language", _LANGUAGES)
def test_p08_no_word_belongs_to_two_categories(language: CatalogueLanguage) -> None:
    """A word has one owner per direction, so a clash would be a refusal."""

    owners: dict[tuple[str, str], str] = {}
    for key, option in _catalogue(language).items():
        for word in option.keywords:
            place = (option.direction, word)
            assert place not in owners, (word, key, owners.get(place))
            owners[place] = key

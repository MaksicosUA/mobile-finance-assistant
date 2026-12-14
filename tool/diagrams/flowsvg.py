"""Primitives for README flow diagrams in the SeekRelay style.

One drawing function is rendered twice, into ``<name>-light.svg`` and ``<name>-dark.svg``.
Plain SVG only (no CSS, scripts, foreignObject or web fonts), so GitHub and PyPI show it
through ``<img>``. Python 3.8+, standard library only.

    from flowsvg import BLUE, RED, Canvas, col, render

    def draw(c: Canvas) -> None:
        c.heading("How a request flows", "M1 → M3 is the happy path. Red: the call stops.")
        ...

    render(draw, "docs/assets", "pipeline", height=600, title="Request pipeline")
"""

from __future__ import annotations

import re
import textwrap
from html import escape
from pathlib import Path
from typing import Callable, Iterable, Optional, Sequence, Tuple

FONT = "-apple-system, BlinkMacSystemFont, 'Segoe UI', Helvetica, Arial, sans-serif"

# GitHub Primer colours, so the picture sits naturally on a GitHub page in either theme.
THEMES = {
    "light": dict(bg="#f6f8fa", card="#ffffff", border="#d0d7de", text="#1f2328", muted="#59636e",
                  line="#8c959f", frame="#afb8c1", shadow="#1f232822"),
    "dark": dict(bg="#0d1117", card="#161b22", border="#30363d", text="#e6edf3", muted="#9198a1",
                 line="#6e7681", frame="#3d444d", shadow="#00000066"),
}

# Accents are the same in both themes. Each one has a single meaning in the whole picture.
BLUE = "#2f81f7"    # an ordinary step
GREEN = "#2da44e"   # a shortcut that ends well (cache hit, skip)
AMBER = "#d29922"   # recovery: retry, fallback, something failed but the call goes on
RED = "#e5534b"     # the call stops: a refusal or a final error
VIOLET = "#8957e5"  # information: limits, budgets, event names

CARD_W, CARD_H, GAP = 210, 138, 37.5   # five cards fill a 1200 px row
WRAP = 27                              # characters per description line in a card
PAD = 40                               # left and right margin of the canvas

Point = Tuple[float, float]

# A number stays on the same line as its unit ("20 s", "32 MiB").
_UNIT = re.compile(r"(\d) (?=(?:ms|s|min|h|KB|MB|GB|KiB|MiB|GiB)\b|%)")


def wrap(desc: str, width: int = WRAP) -> list:
    """Card description lines; never splits a number from its unit."""
    return [line.replace("\u00a0", " ") for line in textwrap.wrap(_UNIT.sub("\\1\u00a0", desc), width)]


def col(i: float) -> float:
    """Left edge of card column ``i`` (0-based)."""
    return i * (CARD_W + GAP)


def pill_width(label: str) -> float:
    """Estimated width of a pill: SVG cannot measure text, so check the rendered picture."""
    return 24 + 7.6 * len(label)


class Canvas:
    """Collects SVG elements for one theme. ``self.t`` holds the theme's colours."""

    def __init__(self, theme: str, width: float = 1200):
        self.theme = theme
        self.t = THEMES[theme]
        self.width = width
        self.out: list = []

    def add(self, s: str) -> None:
        self.out.append(s)

    # Text -----------------------------------------------------------------------------

    def heading(self, title: str, subtitle: str = "") -> None:
        """Title at the top; the subtitle names the happy path and explains every colour."""
        self.add(f'<text x="0" y="52" font-size="26" font-weight="700" fill="{self.t["text"]}">{escape(title)}</text>')
        if subtitle:
            self.add(f'<text x="0" y="80" font-size="15" fill="{self.t["muted"]}">{escape(subtitle)}</text>')

    def section(self, x: float, y: float, label: str) -> None:
        """Small capitals over a row or inside a frame: the phase the row belongs to."""
        self.add(f'<text x="{x}" y="{y}" font-size="13" font-weight="700" letter-spacing="1.2" fill="{self.t["muted"]}">{escape(label.upper())}</text>')

    def text(self, x: float, y: float, s: str, color: Optional[str] = None, size: float = 14,
             weight: Optional[str] = None) -> None:
        """Free text: arrow labels (size 13, arrow colour) or notes (size 14, muted)."""
        w = f' font-weight="{weight}"' if weight else ""
        self.add(f'<text x="{x}" y="{y}" font-size="{size}"{w} fill="{color or self.t["muted"]}">{escape(s)}</text>')

    # Shapes ---------------------------------------------------------------------------

    def card(self, x: float, y: float, code: str, title: str, desc: str, accent: str = BLUE,
             w: float = CARD_W, h: float = CARD_H) -> None:
        """A step: shadowed card, accent bar, code badge, title and up to three lines of text."""
        t = self.t
        lines = wrap(desc)
        if len(lines) > 3:
            raise ValueError(f"{code}: description needs {len(lines)} lines, a card holds 3")
        self.add(f'<g filter="url(#s)"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="14" fill="{t["card"]}" stroke="{t["border"]}"/></g>')
        self.add(f'<rect x="{x}" y="{y + 14}" width="4" height="{h - 28}" rx="2" fill="{accent}"/>')
        bw = 14 + 9 * len(code)
        self.add(f'<rect x="{x + 16}" y="{y + 14}" width="{bw}" height="24" rx="12" fill="{accent}22"/>')
        self.add(f'<text x="{x + 16 + bw / 2}" y="{y + 31}" font-size="13" font-weight="700" text-anchor="middle" fill="{accent}">{escape(code)}</text>')
        self.add(f'<text x="{x + 16 + bw + 10}" y="{y + 32}" font-size="17" font-weight="650" fill="{t["text"]}">{escape(title)}</text>')
        for i, line in enumerate(lines):
            self.add(f'<text x="{x + 16}" y="{y + 64 + i * 20}" font-size="14" fill="{t["muted"]}">{escape(line)}</text>')

    def pill(self, x: float, y: float, label: str, color: str, w: Optional[float] = None) -> float:
        """A rounded tag: an outcome (red), a limit or event name (violet). Returns its width."""
        w = w or pill_width(label)
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="30" rx="15" fill="{color}1f" stroke="{color}"/>')
        self.add(f'<text x="{x + w / 2}" y="{y + 20}" font-size="13.5" font-weight="600" text-anchor="middle" fill="{color}">{escape(label)}</text>')
        return w

    def frame(self, x: float, y: float, w: float, h: float) -> None:
        """Dashed box around the steps of one phase (for example a retry loop)."""
        self.add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="18" fill="none" stroke="{self.t["frame"]}" stroke-dasharray="7 7"/>')

    # Arrows ---------------------------------------------------------------------------

    def path(self, d: str, color: Optional[str] = None, dashed: bool = False, width: float = 2) -> None:
        """An arrow along SVG path ``d``; the head takes the line's colour."""
        color = color or self.t["line"]
        dash = ' stroke-dasharray="6 6"' if dashed else ""
        self.add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}"{dash} stroke-linejoin="round" marker-end="url(#a{self._marker(color)})"/>')

    def arrow(self, points: Sequence[Point], color: Optional[str] = None, dashed: bool = False,
              width: float = 2) -> None:
        """An arrow through right-angled corners: ``[(x1, y1), (x1, y2), (x2, y2)]``."""
        self.path(" L".join(f"{x},{y}" for x, y in points).join(("M", "")), color, dashed, width)

    def chain(self, y: float, first: int, last: int) -> None:
        """Grey arrows between neighbouring cards of a row, from column ``first`` to ``last``."""
        for i in range(first, last):
            self.path(f"M{col(i) + CARD_W + 2},{y + CARD_H / 2} L{col(i + 1) - 4},{y + CARD_H / 2}")

    def stop_under(self, i: int, y: float, label: str) -> None:
        """A short red arrow from the bottom of card ``i`` in the row at ``y`` to a red pill."""
        ry = y + CARD_H + 26
        w = pill_width(label)
        cx = col(i) + CARD_W / 2
        self.path(f"M{cx},{y + CARD_H + 2} L{cx},{ry - 3}", RED, width=1.6)
        self.pill(cx - w / 2, ry, label, RED, w)

    def pills(self, x: float, y: float, labels: Iterable[str], color_of: Callable[[str], str],
              right: Optional[float] = None) -> float:
        """Pills in lines that wrap at ``right``; returns the y of the last line."""
        right = self.width - 10 if right is None else right
        cx = x
        for label in labels:
            w = 22 + 7.4 * len(label)
            if cx + w > right:
                cx, y = x, y + 38
            self.pill(cx, y, label, color_of(label), w)
            cx += w + 8
        return y

    def _marker(self, color: str) -> str:
        return {self.t["line"]: "g", BLUE: "b", AMBER: "y", RED: "r", GREEN: "e", VIOLET: "v"}[color]

    def defs(self) -> str:
        heads = (("g", self.t["line"]), ("b", BLUE), ("y", AMBER), ("r", RED), ("e", GREEN), ("v", VIOLET))
        return ('<defs>'
                f'<filter id="s" x="-10%" y="-10%" width="120%" height="140%"><feDropShadow dx="0" dy="2" stdDeviation="3" flood-color="{self.t["shadow"]}"/></filter>'
                + "".join(f'<marker id="a{n}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="{c}"/></marker>'
                          for n, c in heads)
                + '</defs>')


def render(draw: Callable[[Canvas], None], out_dir: str, name: str, height: float,
           title: str, width: float = 1200) -> list:
    """Write ``<name>-light.svg`` and ``<name>-dark.svg``; returns their paths."""
    paths = []
    for theme in THEMES:
        c = Canvas(theme, width)
        draw(c)
        full = width + 2 * PAD
        svg = "\n".join([
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {full} {height}" width="{full}" height="{height}" font-family="{FONT}">',
            f"<title>{escape(title)}</title>",
            c.defs(),
            f'<rect x="0" y="0" width="{full}" height="{height}" rx="20" fill="{c.t["bg"]}"/>',
            f'<g transform="translate({PAD},0)">',
            *c.out,
            "</g></svg>",
        ])
        path = Path(out_dir) / f"{name}-{theme}.svg"
        path.write_text(svg, encoding="utf-8")
        paths.append(str(path))
    return paths

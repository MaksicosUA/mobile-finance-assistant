"""The README diagram: how a sentence becomes a recorded operation and reaches Home.

Writes docs/assets/operation-flow-{light,dark}.svg. Never edit those files by hand:
change this script and run it again from the repository root:

    python3 tool/diagrams/operation_flow.py docs/assets

Every number below is a default in the code. When one changes, change it here too:
  M1    SpeechSession.kt                  SILENCE_LIMIT_MS, SESSION_LIMIT_MS
  M2.1  voice_entry/domain/waiting_phrase.dart  maximumWaitingPhrases, waitingPhraseLifetime
  M5.1  sqlite_operation_outbox_store.dart      _maximumPersistedRetryDelay
  M7    projector_runtime.py              --poll-seconds
  M8.1  projector_runtime.py              --event-backoff-initial-seconds, --event-max-attempts
  note  postgres_home_projector.py        _FIRST_PAUSE, _LONGEST_PAUSE
The event names are the outbox event types the Home projector consumes.
"""

import sys

from flowsvg import AMBER, BLUE, CARD_H, CARD_W, GREEN, RED, VIOLET, Canvas, col, pill_width, render

W = 1200
R1, R2, R3, R4 = 160, 398, 658, 886   # phone, phone recovery, server, server recovery
BOTTOM = R4 + 286                      # the event list under row 4 is taller than a card

PHONE = [
    ("M1", "Speak or type", "The phone's recogniser returns text only, until Done or 15 s of silence."),
    ("M2", "Read", "The server reads the sentence into a proposal: gaps, never guesses."),
    ("M3", "Review", "The person checks amount, date, wallet and category."),
    ("M4", "Evaluate", "Finance Core checks the draft and returns a hash. Nothing is written."),
    ("M5", "Queue", "The confirmed command is encrypted on the phone before it is sent."),
]
SERVER = [
    ("M6", "Commit", "Checked again; operation, audit row and event in one transaction."),
    ("M7", "Leader", "One projector holds a PostgreSQL lease and polls every 2 s."),
    ("M8", "Rebuild", "Home is rebuilt from the stored facts, never from the event."),
    ("M9", "Publish", "A new immutable revision and the event's ack, in one transaction."),
    ("M10", "Home", "GET /api/v2/home with an ETag; the snapshot is cached encrypted."),
]
VOICE = ("M1.1", "Voice screen", "Microphone refused: Android's voice input screen, no permission.")
OFFLINE = ("M2.1", "Waits offline", "No connection: the words wait encrypted, at most 50 for 30 days.")
RETRY = ("M5.1", "Send again", "Timeout or a server error: the same command id, backing off up to 5 min.")
EVENT_RETRY = ("M8.1", "Retry event", "A failing event waits from 2 s and is tried up to 8 times.")
EVENTS = ["operation.accepted", "operation.reversed", "transfer.accepted", "account.opened",
          "account.baseline_corrected", "account.timezone_corrected", "category.renamed",
          "goal.created", "goal.contributed", "goal.cancelled", "planned_cost.created",
          "planned_cost.transitioned"]


def down_up(c: Canvas, i: int, top: float, bottom: float, down: str, up: str) -> None:
    """An amber branch from the card in column i to the card under it, and back."""
    x = col(i) + CARD_W / 2
    c.arrow([(x + 30, top + CARD_H + 2), (x + 30, bottom - 4)], AMBER)
    c.arrow([(x - 30, bottom - 2), (x - 30, top + CARD_H + 4)], AMBER)
    c.text(x + 40, top + CARD_H + 44, down, AMBER, size=13)
    c.text(x - 38 - 7 * len(up), top + CARD_H + 64, up, AMBER, size=13)


def good_under(c: Canvas, i: int, y: float, label: str) -> None:
    """A dashed green arrow from card i to a green pill: a shortcut that ends well."""
    w = pill_width(label)
    cx = col(i) + CARD_W / 2
    ry = y + CARD_H + 26
    c.arrow([(cx, y + CARD_H + 2), (cx, ry - 3)], GREEN, dashed=True, width=1.6)
    c.pill(cx - w / 2, ry, label, GREEN, w)


def draw(c: Canvas) -> None:
    c.heading("How a sentence becomes a recorded operation",
              "M1 → M10 is the happy path. Amber: something failed and the flow goes on. "
              "Red: it stops. Green: a shortcut that ends well.")

    # Row 1: everything before the server writes anything.
    c.section(0, R1 - 14, "On the phone · nothing is written yet")
    for i, step in enumerate(PHONE):
        c.card(col(i), R1, *step, BLUE)
    c.chain(R1, 0, 4)
    c.stop_under(3, R1, "Refused · nothing written")

    # Row 2: recovery on the phone, each under the step it leaves.
    c.card(col(0), R2, *VOICE, AMBER)
    c.card(col(1), R2, *OFFLINE, AMBER)
    c.card(col(4), R2, *RETRY, AMBER)
    down_up(c, 0, R1, R2, "refused", "text")
    down_up(c, 1, R1, R2, "offline", "online")
    down_up(c, 4, R1, R2, "transient", "again")

    # Dashed frame around the server.
    fy = R3 - 66
    c.frame(-14, fy, W + 28, BOTTOM - fy)
    lx = col(0) + CARD_W / 2 + 16
    c.section(lx, fy + 30, "On the server")
    c.pill(lx + 150, fy + 11, "Events carry identifiers only, never amounts", VIOLET)

    # Row 1 → row 3: out of M5's right edge, down the margin, across above the frame.
    ya = fy - 22
    xr = col(4) + CARD_W + 22
    c.arrow([(col(4) + CARD_W + 2, R1 + CARD_H / 2), (xr, R1 + CARD_H / 2), (xr, ya),
             (col(0) + CARD_W / 2, ya), (col(0) + CARD_W / 2, R3 - 4)])

    # Row 3: commit, project, publish, read.
    for i, step in enumerate(SERVER):
        c.card(col(i), R3, *step, BLUE)
    c.chain(R3, 0, 4)
    c.stop_under(1, R3, "Content changed · conflict")
    good_under(c, 0, R3, "Same id · same answer")
    good_under(c, 4, R3, "304 · cached copy stays")

    # Row 4: a failing event, under the step that rebuilds.
    c.card(col(2), R4, *EVENT_RETRY, AMBER)
    x = col(2) + CARD_W / 2
    c.arrow([(x + 30, R3 + CARD_H + 2), (x + 30, R4 - 4)], AMBER)
    c.arrow([(x - 30, R4 - 2), (x - 30, R3 + CARD_H + 4)], AMBER)
    c.text(x + 40, R3 + CARD_H + 44, "fails", AMBER, size=13)
    stop = "Dead letter"
    sx = col(3) + 20
    c.arrow([(col(2) + CARD_W + 2, R4 + CARD_H / 2), (sx - 4, R4 + CARD_H / 2)], RED, width=1.6)
    c.pill(sx, R4 + CARD_H / 2 - 15, stop, RED, pill_width(stop))
    c.text(col(2) + CARD_W + 10, R4 + CARD_H / 2 - 10, "8th", RED, size=13)

    # Left of the retry card: what the projector listens to.
    nx = col(0) + 6
    c.text(nx, R4 + 18, "It wakes on finance.<name>.v1:", c.t["text"], weight="650")
    c.pills(nx, R4 + 32, EVENTS, lambda k: VIOLET, right=col(2) - 24)

    # Right of it: isolation between accounts.
    tx = col(3) + 20
    c.text(tx, R4 + CARD_H / 2 + 46, "An account whose rebuild keeps failing pauses", c.t["muted"])
    c.text(tx, R4 + CARD_H / 2 + 66, "alone, 1 min doubling to 1 h; the others go on.", c.t["muted"])


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    for p in render(draw, out, "operation-flow", height=BOTTOM + 30,
                    title="Mobile Finance Assistant operation flow", width=W):
        print(p)

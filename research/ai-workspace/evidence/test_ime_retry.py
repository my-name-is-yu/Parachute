import unittest
from unittest.mock import patch

from ime_retry import compose_a, debugger_page_events, marked_a


def event(kind, received, **fields):
    return dict(role="A", kind=kind, received=received, **fields)


class RetryTest(unittest.TestCase):
    def setUp(self):
        self.page = [event("state", 0, human="")]
        self.attempts = []
        self.clears = 0
        self.now = 0

    def clear(self):
        self.clears += 1
        self.page.append(event("input", self.now, human=""))

    def run_gate(self, marked_attempt, japanese_selected=None):
        def tick():
            self.now += 1
            return self.now

        def post():
            if len(self.attempts) + 1 == marked_attempt:
                self.page.append(event("compositionupdate", self.now, compositionData="か"))
            else:
                self.page.append(event("input", self.now, human="ka"))
            return 0

        with patch("ime_retry.time.sleep"), patch("ime_retry.time.monotonic", side_effect=iter(range(100))):
            return compose_a(events=lambda: self.page, focused=lambda: True, focus=lambda: None,
                             select_abc=lambda: None, clear=self.clear, select_japanese=lambda: None,
                             japanese_selected=japanese_selected,
                             post_keys=post, emit=lambda **record: self.attempts.append(record), clock=tick)

    def test_plain_text_is_cleared_before_retry(self):
        self.assertEqual(self.run_gate(marked_attempt=2), 2)
        self.assertEqual([attempt["usable"] for attempt in self.attempts], [False, True])
        self.assertEqual(self.clears, 1)

    def test_five_failed_attempts_do_not_pass(self):
        with self.assertRaisesRegex(RuntimeError, "five setup attempts"):
            self.run_gate(marked_attempt=None)
        self.assertEqual([attempt["usable"] for attempt in self.attempts], [False] * 5)
        self.assertEqual(self.clears, 4)

    def test_keys_wait_for_japanese_source_on_retry(self):
        readback = iter([False] * 4 + [True])
        self.assertEqual(self.run_gate(marked_attempt=2, japanese_selected=lambda: next(readback)), 1)
        self.assertEqual(self.attempts[0]["reason"], "Japanese input source did not become current")
        self.assertTrue(self.attempts[1]["usable"])

    def test_stale_or_ended_mark_does_not_pass(self):
        update = event("compositionupdate", 1, compositionData="か")
        self.assertFalse(marked_a([update], 2))
        for stop in ("blur", "compositionend"):
            self.assertFalse(marked_a([update, event(stop, 2)], 1))

    def test_chrome_fixture_requires_a_fresh_focused_mark(self):
        a = dict(role="A", kind="compositionupdate", ns=10, value="か", marked="か", focused=True)
        rows = [dict(a, role="B"), dict(a, ns=9), dict(a, ns=11, focused=False)]
        self.assertFalse(marked_a(list(debugger_page_events(rows)), 10))
        rows.append(dict(a, ns=12))
        events = list(debugger_page_events(rows))
        self.assertTrue(marked_a(events, 10))
        self.assertEqual(events[-1]["human"], "か")

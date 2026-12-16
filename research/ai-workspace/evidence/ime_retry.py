import time


def marked_a(events, started):
    recent = [e for e in events if e["role"] == "A" and e["received"] >= started]
    updates = [e for e in recent if e["kind"] == "compositionupdate"]
    return (bool(updates) and updates[-1].get("compositionData") == "か"
            and updates[-1].get("focused") is not False
            and not any(e["kind"] in ("blur", "compositionend") for e in recent))


def debugger_page_events(rows):
    for row in rows:
        if row.get("role") == "A" and "ns" in row and "kind" in row:
            normalized = dict(row, received=row["ns"], compositionData=row.get("marked"))
            if "value" in row:
                normalized["human"] = row["value"]
            yield normalized


def compose_a(*, events, focused, focus, select_abc, clear, select_japanese, post_keys, emit,
              japanese_selected=None,
              clock=lambda: time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)):
    def poll(condition, seconds):
        deadline = time.monotonic() + seconds
        while True:
            if condition():
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(.12)

    def empty():
        human = [e["human"] for e in events() if e["role"] == "A" and "human" in e]
        return human[-1:] == [""]

    for attempt in range(1, 6):
        try:
            focus()
            if not poll(focused, 3):
                raise RuntimeError("A is not focused")
            select_abc()
            for _ in range(2):
                if empty():
                    break
                clear()
                poll(empty, .4)
            if not empty():
                raise RuntimeError("A field did not clear")
            focus()
            if not poll(focused, 3):
                raise RuntimeError("A is not focused before selecting Japanese")
            select_japanese()
            if japanese_selected is None:
                time.sleep(1)
            elif not poll(japanese_selected, 3):
                raise RuntimeError("Japanese input source did not become current")
            if not focused():
                raise RuntimeError("A lost focus while selecting Japanese")
            started = clock()
            exit_code = post_keys()
            if exit_code == 0:
                poll(lambda: marked_a(events(), started), 1.5)
            snapshot = events()
            usable = exit_code == 0 and marked_a(snapshot, started)
            emit(imeAttempt=attempt, usable=usable, helperExit=exit_code,
                 input=[[e["kind"], e.get("compositionData"), e.get("human")] for e in snapshot
                        if e["role"] == "A" and e["received"] >= started
                        and e["kind"] in ("compositionupdate", "compositionend", "input")])
            if usable:
                return started
        except RuntimeError as error:
            emit(imeAttempt=attempt, usable=False, reason=str(error))
    raise RuntimeError("no marked A composition in five setup attempts")

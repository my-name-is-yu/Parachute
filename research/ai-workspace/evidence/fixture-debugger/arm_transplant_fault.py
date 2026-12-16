import argparse
from pathlib import Path


FAULT = """    const fixtureURL = new URL(source.tabs[0].url);
    const fault = fixtureURL.origin === "http://127.0.0.1:49317" &&
      fixtureURL.pathname === "/auth/page" && fixtureURL.searchParams.get("fault");
    if (["partial", "closed", "worker", "quit"].includes(fault)) {
      await chrome.tabs.move(ids[0], {windowId:destination.id, index:-1});
      if (fault === "closed") await chrome.windows.remove(destination.id);
      await fetch("http://127.0.0.1:49317/page-result", {
        method:"POST", body:JSON.stringify({kind:"injected-transplant-fault", fault,
          source:source.id, destination:destination.id, moved:ids[0]})
      });
      if (fault === "worker" || fault === "quit")
        await new Promise(resolve => setTimeout(resolve, 9000));
      throw new Error("Injected test fixture fault: " + fault);
    }
"""

TRACE = """    const fixture = source?.tabs?.[0]?.url?.startsWith("http://127.0.0.1:49317/auth/page?");
    if (fixture) await fetch("http://127.0.0.1:49317/page-result", {
      method:"POST", body:JSON.stringify({kind:"transplant-fixture-error", error:String(error),
        source:source?.id, destination:destination?.id, target:job.destination, attemptedMove})
    }).catch(() => {});
"""

DISPATCH = """  if (job.source[0] === 850 && job.source[1] === 110)
    await fetch("http://127.0.0.1:49317/page-result", {
      method:"POST", body:JSON.stringify({kind:"transplant-fixture-dispatch",
        source:job.source, destination:job.destination})
    }).catch(() => {});
"""


def instrument(text):
    move = "    await chrome.tabs.move(ids, {windowId:destination.id, index:-1});"
    failure = "  } catch (error) {\n    const existing = attemptedMove"
    entry = "  let checkpoint = job.checkpoint;"
    if any(text.count(hook) != 1 for hook in (move, failure, entry)):
        raise ValueError("production transplant hooks did not match uniquely")
    return text.replace(entry, DISPATCH + entry).replace(move, FAULT + move).replace(
        failure, "  } catch (error) {\n" + TRACE + "    const existing = attemptedMove"
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("production", type=Path)
    parser.add_argument("unpacked_fixture", type=Path)
    args = parser.parse_args()
    if args.production.resolve() == args.unpacked_fixture.resolve() or "Contents" in args.unpacked_fixture.parts:
        parser.error("use a separate unpacked test extension, not the app bundle")
    args.unpacked_fixture.write_text(instrument(args.production.read_text()))


if __name__ == "__main__":
    main()

"""Print what /jq capture recorded.

In game: /jq capture (stays on until switched off), play, /reload. Then:

    python tools/read_capture.py              # newest session of each client
    python tools/read_capture.py --list       # what is saved
    python tools/read_capture.py --session 2  # the second newest
    python tools/read_capture.py --all        # every saved session, as one report
    python tools/read_capture.py --rows       # every row, not just the ones worth reading
    python tools/read_capture.py <JustQuest.lua> ...

The client writes the file only on /reload or logout. Needs `pip install lupa`.
"""
import argparse
import collections
import glob
import os
import re
import sys

try:
    import lupa.lua51 as lua51
except ImportError:
    sys.exit("needs Lua bindings: pip install lupa")

WOW_ROOT = r"C:\Blizzard\World of Warcraft"
ROW = re.compile(r"^(\S+) (\S+) (.*)$", re.S)
TALK = re.compile(r'^#(\d+) \[([^\]]*)\] "(.*?)" (.*?), ([\d.]+)s: (.*)$', re.S)
AUTO_OPTION = re.compile(r'JustQuest option (\S+) "([^"]*)"')


def load(path):
    """The saved JustQuestCapture table. The chunk runs with no globals of its own to reach."""
    lua = lua51.LuaRuntime(register_eval=False, register_builtins=False, unpack_returned_tuples=True)
    with open(path, encoding="utf-8", errors="replace") as handle:
        text = handle.read()
    run = lua.eval("""function(text)
        local chunk, problem = loadstring(text, "saved")
        if not chunk then return nil, problem end
        local env = {}
        setfenv(chunk, env)
        chunk()
        return env.JustQuestCapture or {}
    end""")
    result = run(text)
    if isinstance(result, tuple):
        sys.exit(f"{path}: {result[1]}")
    return result


def sessions_of(path):
    saved = load(path)["sessions"]
    out = []
    for s in (saved.values() if saved else []):
        session = {key: value for key, value in s.items() if key not in ("rows", "counts")}
        session["rows"] = [s["rows"][i] for i in range(1, len(s["rows"]) + 1)] if s["rows"] else []
        session["counts"] = dict(s["counts"].items()) if s["counts"] else {}
        out.append(session)
    return out


def title(s):
    minutes = f"{s['seconds'] / 60:.0f} min" if s.get("seconds") is not None else "not closed"
    return f"{s.get('id')}  {s.get('client')}  JustQuest {s.get('addon')}  {s.get('class')} {s.get('level')}  {minutes}"


def report(s, every_row):
    print("=" * 100)
    print(title(s))
    print("settings changed:", s.get("settings") or "none")
    print("totals:", ", ".join(f"{k} {v}" for k, v in sorted(s["counts"].items())) or "nothing recorded")
    print(f"recorder cost: {s.get('ms') or 0:.1f} ms in total, {s.get('maxMs') or 0:.2f} ms at most")
    if s.get("dropped"):
        print(f"WARNING: the {s['dropped']} oldest rows were dropped (size limit)")

    rows = [m.groups() for m in map(ROW.match, s["rows"]) if m]
    if every_row:
        for at, kind, text in rows:
            print(f"{at:>9} {kind:<5} {text}")
        return

    reasons, options, repeats = collections.Counter(), collections.Counter(), collections.Counter()
    shown = 0
    print("\nWorth reading:")
    for at, kind, text in rows:
        if kind == "TALK":
            match = TALK.match(text)
            if match:
                steps = match.group(6)
                for step in steps.split(" > "):
                    # The reason a step by hand or an unanswered window ends with.
                    why = re.search(r"\(([^()]*)\)(?: \(next window [\d.]+s\))?(?: =>|$)", step)
                    if why and not step.startswith(("JustQuest ", "game ")):
                        reasons[why.group(1)] += 1
                    picked = AUTO_OPTION.search(step)
                    if picked:
                        after = step.split(" => ", 1)[1] if " => " in step else ""
                        options[f'{picked.group(1)} "{picked.group(2)}"' + (f"  => {after}" if after else "")] += 1
                if match.group(2) == "ok":
                    continue
        elif kind == "SAME":
            repeats[text.split(" as ")[-1]] += 1
            continue
        elif kind == "OTHER":
            continue  # listed by count below; --rows has them in order
        shown += 1
        print(f"{at:>9} {kind:<5} {text}")
    if not shown:
        print("  nothing: automation handled every conversation")
    others = collections.Counter(text for _, kind, text in rows if kind == "OTHER")
    if others:
        print("\nOutside dialogs (boxes, tracker popups, powers, delve tiers, movies, Quick Exit):")
        for text, n in others.most_common():
            print(f"  {n:>4}  {text}")
    if repeats:
        print("\nHappened again:", ", ".join(f"{talk} x{n}" for talk, n in repeats.most_common()))
    if reasons:
        print("\nWhy steps were left to you:")
        for why, n in reasons.most_common():
            print(f"  {n:>4}  {why}")
    if options:
        print("\nDialog options JustQuest picked (check for any it should not have):")
        for option, n in options.most_common():
            print(f"  {n:>4}  {option}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("files", nargs="*")
    parser.add_argument("--wow-root", default=WOW_ROOT)
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--rows", action="store_true")
    parser.add_argument("--session", type=int, default=1, help="1 is the newest")
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding="utf-8")

    files = args.files or sorted(glob.glob(os.path.join(
        args.wow_root, "_*_", "WTF", "Account", "*", "SavedVariables", "JustQuest.lua")))
    if not files:
        sys.exit("no JustQuest.lua found; pass its path")
    found = False
    for path in files:
        saved = sessions_of(path)
        if not saved:
            continue
        found = True
        if args.list:
            client = re.search(r"_[a-z]+_", path)
            print(client.group(0) if client else path)
            for number, s in enumerate(reversed(saved), 1):
                print(f"  {number}. {title(s)}  {len(s['rows'])} rows")
        elif args.all:
            for s in saved:
                report(s, args.rows)
        elif args.session <= len(saved):
            report(saved[-args.session], args.rows)
    if not found:
        print("No capture saved yet: /jq capture in game, play, then /reload.")


if __name__ == "__main__":
    main()

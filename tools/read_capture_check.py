"""Checks tools/read_capture.py on a small saved file, including text that looks like code."""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SAVED = r'''
JustQuestDB = { ["profile"] = {} }
JustQuestCapture = { ["on"] = true, ["sessions"] = { {
  ["id"] = "20260101-120000", ["client"] = "Forever 1.60.1", ["addon"] = "4.2.2", ["class"] = "MAGE", ["level"] = 20,
  ["seconds"] = 600, ["ms"] = 3.5, ["maxMs"] = 0.4, ["dropped"] = 0, ["settings"] = "", ["counts"] = { ["talks"] = 3 },
  ["rows"] = {
    "1.00 TALK #1 [ok] \"Vendor (old)\" Zone, 1.0s: JustQuest option 5 \"Browse\" 0.02s => opened Merchant",
    "9.00 TALK #2 [hand] \"Emissary\" Zone, 4.0s: you option 7 \"Join (now)\" 3.00s (no_safe_options) => opened BattleMaster",
    "9.00 MENU #2 option 7 \"Join (now)\": action-skip",
    "20.00 SAME #3 as #2", -- [1]
    "30.00 OTHER Container: Opened item 8",
    "95.00 OTHER Container: Opened item 8",
  } } } }
'''


def run(path, *args):
    done = subprocess.run([sys.executable, os.path.join(HERE, "read_capture.py"), path, *args],
                          capture_output=True, text=True, encoding="utf-8")
    assert done.returncode == 0, done.stderr
    return done.stdout


with tempfile.TemporaryDirectory() as folder:
    path = os.path.join(folder, "JustQuest.lua")
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(SAVED)
    text = run(path)
    assert "TALK  #1" not in text and "TALK  #2" in text, "only talks worth reading are listed"
    assert "1  no_safe_options" in text, "the reason is counted"
    assert '1  5 "Browse"  => opened Merchant' in text, "picked options are listed with what they opened"
    assert "2  Container: Opened item 8" in text, "events outside dialogs are counted"
    assert "#2 x1" in text, "repeats are counted"
    assert "TALK  #1" in run(path, "--rows"), "--rows prints everything"
    assert "10 min" in run(path, "--list"), "--list names the session"
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("JustQuestDB = {}\n")
    assert "No capture saved yet" in run(path), "no capture is not an error"
print("PASS read_capture")

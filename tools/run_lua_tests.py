"""Run every JustQuest check: Tests/*.lua (Lua 5.1) plus tools/*_check.py. Needs `pip install lupa`.

Client coverage: the Tests build their own WoW stubs and run each client-dependent
case as Retail and as WoW Forever themselves (WOW_PROJECT_ID / IS_FOREVER per case), so each
file runs once here.

Run: python tools/run_lua_tests.py
"""
import glob
import os
import subprocess
import sys

try:
    import lupa.lua51 as lua51
except ImportError:
    sys.exit("needs Lua bindings: pip install lupa")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def first_line(err):
    return (str(err).splitlines() or [""])[0][:400]


def main():
    os.chdir(ROOT)
    failures = 0
    for test in sorted(glob.glob(os.path.join("Tests", "*.lua"))):
        lua, printed = lua51.LuaRuntime(), []
        lua.globals().print = lambda *args, out=printed: out.append("\t".join(map(str, args)))
        run = lua.eval("function(path, ...) return assert(loadfile(path))(...) end")
        try:
            run(test, ROOT)
            print(f"PASS {test}")
        except Exception as err:  # noqa: BLE001 - report every Lua error
            failures += 1
            for line in printed:
                if not line.startswith("PASS"):
                    print(f"    {line}")
            print(f"FAIL {test}: {first_line(err)}")
    for check in sorted(glob.glob(os.path.join("tools", "*_check.py"))):
        done = subprocess.run([sys.executable, check], capture_output=True, text=True)
        if done.returncode == 0:
            print(f"PASS {check}")
        else:
            failures += 1
            tail = (done.stdout + done.stderr).strip().splitlines()[-1:] or [""]
            print(f"FAIL {check}: {tail[0][:400]}")
    print(f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

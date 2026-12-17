"""Run the VI Katana offline Luau tests with VISE's vise-mod-test runner.

Finds a vise-mod-test.exe next to a VISE bundle (../VISE/build/hosts/mod-test/Release,
$VISE_MOD_TEST, or --runner) and runs scripts/vi_katana/tests against scripts/.

    python -I tools/run_katana_tests.py --runner C:\\path\\to\\vise-mod-test.exe --lib C:\\path\\to\\VISE\\scripts\\lib --natives C:\\path\\to\\VISE\\profiles\\natives.1.0.2.1.json
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def first_existing(paths):
    for p in paths:
        if p and os.path.isfile(p):
            return p
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--runner", default=os.environ.get("VISE_MOD_TEST"))
    ap.add_argument("--lib", default=os.environ.get("VISE_LIB"))
    ap.add_argument("--natives", default=os.environ.get("VISE_NATIVES"))
    ap.add_argument("--vise", default=os.environ.get("VISE_ROOT", os.path.normpath(os.path.join(ROOT, "..", "VISE"))))
    a = ap.parse_args()
    runner = first_existing([
        a.runner,
        os.path.join(a.vise, "build", "hosts", "mod-test", "Release", "vise-mod-test.exe"),
        os.path.join(a.vise, "build", "hosts", "mod-test", "vise-mod-test.exe"),
    ])
    lib = a.lib or os.path.join(a.vise, "scripts", "lib")
    natives = a.natives or os.path.join(a.vise, "profiles", "natives.1.0.2.1.json")
    if not runner:
        raise SystemExit("vise-mod-test.exe not found; build VISE with VISE_BUILD_LUAU_TESTS=ON or pass --runner")
    cmd = [
        runner, os.path.join(ROOT, "scripts"),
        "--tests", os.path.join(ROOT, "scripts", "vi_katana", "tests"),
        "--lib", lib, "--natives", natives,
    ]
    print(" ".join(cmd))
    raise SystemExit(subprocess.run(cmd).returncode)


if __name__ == "__main__":
    main()

import argparse
import json
import pathlib
import shutil
import statistics
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "check"
ENGINES = {
    "images": {
        "tests": [("package tests", ["swift", "test", "--filter", "RiverImagesTests"], "RiverKit")],
        "bench": ["images"],
    },
    "editor": {
        "tests": [
            ("package tests", ["swift", "test", "--filter", "RiverEditorTests|EditorPictureTests"], "RiverKit"),
            ("editor page tests", ["npm", "test"], "editor"),
            ("editor page fuzzer", ["swift", "script/fuzz_editor.swift"], "."),
        ],
        "bench": ["editor", "Shared/Editor"],
    },
    "grid": {
        "tests": [("package tests", ["swift", "test", "--filter", "RiverGridTests|EntryCardsTests"], "RiverKit")],
        "bench": ["grid"],
        "looks": "grid-looks",
    },
}
UNKNOWN_BENCH = 2
CHECKS = [
    "RiverKit/Tests", "RiverKit/Bench", "iOS/Tests", "editor/test",
    "script/check_engine.py", "script/fuzz_editor.swift", "script/fuzz_ios_editor.sh", "script/check_editor_video.py",
]


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args], text=True).strip()


def changed_checks(base):
    changed = git("diff", "--name-only", base, "--", *CHECKS).splitlines()
    added = git("ls-files", "--others", "--exclude-standard", "--", *CHECKS).splitlines()
    return sorted(set(changed + added))


def run_tests(tests):
    WORK.mkdir(parents=True, exist_ok=True)
    running = []
    for name, command, folder in tests:
        log = WORK / f"{name.replace(' ', '-')}.log"
        with log.open("w") as out:
            running.append((name, log, time.monotonic(), subprocess.Popen(command, cwd=ROOT / folder, stdout=out, stderr=out)))
    passed = True
    for name, log, started, process in running:
        ok = process.wait() == 0
        passed = passed and ok
        print(f"{'pass' if ok else 'FAIL'}  {name}" + ("" if ok else f"  see {log}"))
    return passed


def build(source, scratch):
    command = ["swift", "build", "-c", "release", "--product", "RiverBench", "--scratch-path", str(scratch)]
    built = subprocess.run(command, cwd=source / "RiverKit", capture_output=True, text=True)
    if built.returncode:
        sys.exit(f"the benchmark did not build in {source}\n{built.stdout[-3000:]}{built.stderr[-3000:]}")
    return scratch / "release" / "RiverBench"


def export(base):
    source = WORK / "base" / "River"
    shutil.rmtree(source, ignore_errors=True)
    source.mkdir(parents=True)
    archive = subprocess.Popen(["git", "-C", str(ROOT), "archive", base], stdout=subprocess.PIPE)
    subprocess.run(["tar", "-x", "-C", str(source)], stdin=archive.stdout, check=True)
    if archive.wait():
        sys.exit(f"could not read {base}")
    sibling = ROOT.parent / "Gemmbeddings"
    link = source.parent / "Gemmbeddings"
    if sibling.exists() and not link.is_symlink():
        link.symlink_to(sibling)
    return source


def run_bench(binary, source, arguments):
    return subprocess.run([str(binary), *arguments], cwd=source, capture_output=True, text=True, timeout=120)


def score(binary, source, arguments):
    done = run_bench(binary, source, arguments)
    if done.returncode:
        sys.exit(f"the benchmark failed in {source}\n{done.stderr}")
    return json.loads(done.stdout)


def draw(binary, source, command, folder):
    shutil.rmtree(folder, ignore_errors=True)
    done = run_bench(binary, source, [command, str(folder)])
    if done.returncode:
        sys.exit(f"the pictures could not be drawn in {source}\n{done.stderr}")
    return {file.name: file.read_bytes() for file in folder.glob("*.png")}


def looks_same(command, old, new, source):
    before = draw(old, source, command, WORK / "looks-before")
    after = draw(new, ROOT, command, WORK / "looks-after")
    changed = sorted(name for name in before.keys() | after.keys() if before.get(name) != after.get(name))
    if not changed:
        print(f"pass  looks the same in {len(after)} pictures")
        return True
    print("CHANGED  these pictures look different:")
    for name in changed:
        print(f"  {WORK / 'looks-before' / name}\n  {WORK / 'looks-after' / name}")
    return False


def compare(old, new):
    worse = False
    print(f"\n{'lower is better':<24}{'before':>10}{'after':>10}{'change':>9}")
    for name in sorted(new[0]):
        after = [run[name] for run in new]
        if not old or name not in old[0]:
            print(f"{name:<24}{'':>10}{statistics.median(after):>10.1f}")
            continue
        before = [run[name] for run in old]
        middle_before, middle_after = statistics.median(before), statistics.median(after)
        change = (middle_after - middle_before) / middle_before * 100 if middle_before else 0
        verdict = "same"
        if max(after) < min(before) and change <= -3:
            verdict = "better"
        elif min(after) > max(before) and change >= 3:
            verdict = "WORSE"
            worse = True
        print(f"{name:<24}{middle_before:>10.1f}{middle_after:>10.1f}{change:>+8.1f}%  {verdict}")
    return worse


def main():
    parser = argparse.ArgumentParser(description="Test an engine and compare its speed with an earlier commit.")
    parser.add_argument("engine", choices=ENGINES)
    parser.add_argument("--base", default="HEAD", help="the commit to compare with")
    parser.add_argument("--rounds", type=int, default=7)
    parser.add_argument("--allow-changed-checks", action="store_true")
    parser.add_argument("--allow-changed-looks", action="store_true")
    options = parser.parse_args()
    engine = ENGINES[options.engine]
    base = git("rev-parse", "--verify", f"{options.base}^{{commit}}")

    changed = changed_checks(base)
    if changed:
        print("These checks differ from the base commit:\n  " + "\n  ".join(changed))
        if not options.allow_changed_checks:
            sys.exit("Undo them, or pass --allow-changed-checks if you meant to change them.")

    if not run_tests(engine["tests"]):
        sys.exit(1)

    new = build(ROOT, WORK / "new-build")
    source = None
    if subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", f"{base}:RiverKit/Bench"], capture_output=True).returncode == 0:
        source = export(base)
        old = build(source, WORK / "base-build")
        if run_bench(old, source, engine["bench"]).returncode == UNKNOWN_BENCH:
            source = None
    if not source:
        print(f"\n{base[:7]} has no benchmark for this, so there is nothing to compare with.")
    elif "looks" in engine and not looks_same(engine["looks"], old, new, source) and not options.allow_changed_looks:
        sys.exit("Undo that, or pass --allow-changed-looks if you meant to change how it looks.")

    before, after = [], []
    for round in range(options.rounds):
        turns = [(new, ROOT, after)] + ([(old, source, before)] if source else [])
        for binary, folder, scores in turns if round % 2 else reversed(turns):
            scores.append(score(binary, folder, engine["bench"]))
    if compare(before, after):
        sys.exit(1)


if __name__ == "__main__":
    main()

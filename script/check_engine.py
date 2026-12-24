import argparse
import json
import os
import pathlib
import plistlib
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
    "ios-grid": {
        "tests": [
            ("package tests", ["swift", "test", "--filter", "RiverGridTests|EntryCardsTests"], "RiverKit"),
            ("iOS grid tests", [
                "xcodebuild", "test", "-project", "River.xcodeproj", "-scheme", "River", "-destination", "id={phone}",
                "-derivedDataPath", "build/check/ios-tests", "CODE_SIGNING_ALLOWED=NO", "-only-testing:RiverTests/PhoneGridTests",
            ], "."),
        ],
        "bench": ["ios-grid"],
        "looks": "ios-grid-looks",
        "phone": True,
    },
    "panes": {
        "tests": [("package tests", ["swift", "test", "--filter", "RiverPanesTests"], "RiverKit")],
        "bench": ["panes"],
        "looks": "panes-looks",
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


def pick_phone():
    listed = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"], text=True))["devices"]
    phones = [
        phone for runtime in sorted(listed, reverse=True) if "iOS" in runtime for phone in listed[runtime] if "iPhone" in phone["name"]
    ]
    wanted = os.environ.get("SIMULATOR_UDID")
    if wanted:
        phones = [phone for phone in phones if phone["udid"] == wanted]
    if not phones:
        sys.exit("No iPhone simulator found")
    phone = next((phone for phone in phones if phone["state"] == "Booted"), phones[0])
    subprocess.run(["xcrun", "simctl", "bootstatus", phone["udid"], "-b"], check=True, stdout=subprocess.DEVNULL)
    print(f"using the {phone['name']} simulator")
    return phone["udid"]


def run_tests(tests, phone):
    WORK.mkdir(parents=True, exist_ok=True)
    running = []
    for name, command, folder in tests:
        log = WORK / f"{name.replace(' ', '-')}.log"
        command = [part.format(phone=phone) for part in command]
        with log.open("w") as out:
            running.append((name, log, time.monotonic(), subprocess.Popen(command, cwd=ROOT / folder, stdout=out, stderr=out)))
    passed = True
    for name, log, started, process in running:
        ok = process.wait() == 0
        passed = passed and ok
        print(f"{'pass' if ok else 'FAIL'}  {name}" + ("" if ok else f"  see {log}"))
    return passed


def on_mac(binary, source):
    def run(arguments):
        return subprocess.run([str(binary), *arguments], cwd=source, capture_output=True, text=True, timeout=120)
    return run


def on_phone(binary, phone):
    name = f"app.syncedvector.river.bench.{binary.parents[1].name}"
    app = binary.parents[1] / "RiverBench.app"
    app.mkdir(exist_ok=True)
    shutil.copy2(binary, app / "RiverBench")
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": name, "CFBundleExecutable": "RiverBench", "CFBundleName": "RiverBench", "CFBundlePackageType": "APPL",
        "CFBundleVersion": "1", "CFBundleShortVersionString": "1", "CFBundleDevelopmentRegion": "en", "MinimumOSVersion": "18.0",
        "UILaunchScreen": {}, "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
    }))
    subprocess.run(["xcrun", "simctl", "install", phone, str(app)], check=True)

    def run(arguments):
        command = ["xcrun", "simctl", "launch", "--console", "--terminate-running-process", phone, name, *arguments]
        done = subprocess.run(command, capture_output=True, text=True, timeout=120)
        answers = [line for line in done.stdout.splitlines() if line.startswith("{")]
        return subprocess.CompletedProcess(command, 0 if answers else 1, "".join(answers[-1:]), done.stdout + done.stderr)
    return run


def build(source, scratch, phone):
    command = ["swift", "build", "-c", "release", "--product", "RiverBench", "--scratch-path", str(scratch)]
    if phone:
        kit = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        command += ["--triple", "arm64-apple-ios18.0-simulator", "--sdk", kit]
    built = subprocess.run(command, cwd=source / "RiverKit", capture_output=True, text=True)
    if built.returncode:
        sys.exit(f"the benchmark did not build in {source}\n{built.stdout[-3000:]}{built.stderr[-3000:]}")
    binary = scratch / "release" / "RiverBench"
    return on_phone(binary, phone) if phone else on_mac(binary, source)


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


def score(bench, arguments):
    done = bench(arguments)
    if done.returncode:
        sys.exit(f"the benchmark failed\n{done.stderr}")
    return json.loads(done.stdout)


def draw(bench, command, folder):
    shutil.rmtree(folder, ignore_errors=True)
    done = bench([command, str(folder)])
    if done.returncode:
        sys.exit(f"the pictures could not be drawn\n{done.stderr}")
    return {file.name: file.read_bytes() for file in folder.glob("*.png")}


def looks_same(command, old, new):
    before = draw(old, command, WORK / "looks-before")
    after = draw(new, command, WORK / "looks-after")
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
    print(f"\n{'lower is better':<28}{'before':>10}{'after':>10}{'change':>9}")
    for name in sorted(new[0]):
        after = [run[name] for run in new]
        if not old or name not in old[0]:
            print(f"{name:<28}{'':>10}{statistics.median(after):>10.1f}")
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
        print(f"{name:<28}{middle_before:>10.1f}{middle_after:>10.1f}{change:>+8.1f}%  {verdict}")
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

    phone = pick_phone() if engine.get("phone") else None
    if not run_tests(engine["tests"], phone):
        sys.exit(1)

    kind = "ios-" if phone else ""
    new = build(ROOT, WORK / f"{kind}new-build", phone)
    old = None
    home = "RiverKit/Bench/iOS" if phone else "RiverKit/Bench"
    if subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", f"{base}:{home}"], capture_output=True).returncode == 0:
        old = build(export(base), WORK / f"{kind}base-build", phone)
        if old(engine["bench"]).returncode == UNKNOWN_BENCH:
            old = None
    if not old:
        print(f"\n{base[:7]} has no benchmark for this, so there is nothing to compare with.")
    elif "looks" in engine and not looks_same(engine["looks"], old, new) and not options.allow_changed_looks:
        sys.exit("Undo that, or pass --allow-changed-looks if you meant to change how it looks.")

    before, after = [], []
    for round in range(options.rounds):
        turns = [(new, after)] + ([(old, before)] if old else [])
        for bench, scores in turns if round % 2 else reversed(turns):
            scores.append(score(bench, engine["bench"]))
    if compare(before, after):
        sys.exit(1)


if __name__ == "__main__":
    main()

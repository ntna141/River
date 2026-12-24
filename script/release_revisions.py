import json
import os
import subprocess


def git(*args):
    return subprocess.check_output(["git", *args]).decode(errors="surrogateescape")


def platforms(path):
    if path.endswith(".md") or "/Tests/" in path or "/test/" in path:
        return ()
    if path.startswith(("iOS/", "RiverKit/Sources/RiverWeb/")) or path == "script/testflight.sh":
        return ("ios",)
    if path.startswith(("macOS/", "RiverKit/Sources/RiverMacCapture/", "RiverKit/Sources/RiverHelperLink/", "RiverKit/Sources/RiverCLI/")) or path == "script/release.sh":
        return ("mac",)
    if path.startswith(("Shared/", "RiverKit/Sources/")) or path in (
        "RiverKit/Package.swift", "RiverKit/Package.resolved", "Config.xcconfig", "project.yml", "script/release-version.sh"
    ):
        return ("ios", "mac")
    return ()


def releases():
    head = git("rev-parse", "HEAD").strip()
    if os.environ["GITHUB_EVENT_NAME"] == "workflow_dispatch":
        target = os.environ["PLATFORM"]
        yield head, {"mac", "ios"} if target == "both" else {target.removesuffix("-check")}
        return

    before = os.environ["BEFORE"]
    if os.environ["GITHUB_REF"] != "refs/heads/main" or not before.strip("0"):
        yield head, {"mac", "ios"}
        return

    if subprocess.run(["git", "merge-base", "--is-ancestor", before, head]).returncode:
        yield head, {"mac", "ios"}
        return

    for revision in git("rev-list", "--first-parent", "--reverse", f"{before}..{head}").splitlines():
        paths = git("diff", "--no-renames", "--name-only", "-z", before, revision).split("\0")
        targets = {target for path in paths for target in platforms(path)}
        if targets:
            yield revision, targets
        before = revision


if __name__ == "__main__":
    jobs = {"ios": [], "mac": []}
    for index, (revision, targets) in enumerate(releases()):
        for target in targets:
            jobs[target].append({"revision": revision, "index": index})
    for target, revisions in jobs.items():
        print(f"{target}={json.dumps(revisions)}")

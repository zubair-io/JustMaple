"""Tags main's version and pushes a branch with the next one (.github/workflows/release.yml).

Usage: release.py <commit> [next version]. Prints version=, next= and branch= lines.
Running it again after a failure on the same commit picks up where it stopped. A tag is
never moved.
"""

import re
import subprocess
import sys
from pathlib import Path

PROJECT = "apple/JustMaple.xcodeproj/project.pbxproj"
SETTING = re.compile(r"MARKETING_VERSION = ([^;]+);")
VERSION = re.compile(r"\d+\.\d+(\.\d+)?")


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()


def numbers(version):
    if not VERSION.fullmatch(version):
        sys.exit(f"error: {version!r} is not a version like 1.2 or 1.2.3")
    parts = [int(part) for part in version.split(".")]
    return parts + [0] * (3 - len(parts))


def remote(ref):
    line = git("ls-remote", "origin", ref)
    return line.split()[0] if line else None


def main(commit, requested):
    found = set(SETTING.findall(Path(PROJECT).read_text()))
    if len(found) != 1:
        sys.exit(f"error: the project must have one MARKETING_VERSION, found {sorted(found)}")
    version = found.pop()
    major, minor, patch = numbers(version)
    following = requested or f"{major}.{minor}.{patch + 1}"
    if numbers(following) <= [major, minor, patch]:
        sys.exit(f"error: the next version {following} must be higher than {version}")

    tag, branch = f"v{version}", f"release/next-v{following}"
    tagged = remote(f"refs/tags/{tag}^{{}}")
    if tagged not in (None, commit):
        sys.exit(f"error: {tag} is already released from {tagged[:8]}; merge the next version's pull request first")
    if tagged is None and remote("refs/heads/main") != commit:
        sys.exit("error: main has moved since this run started; run release again")

    if remote(f"refs/heads/{branch}") is None:
        git("checkout", "-q", "-B", branch, commit)
        text = Path(PROJECT).read_text()
        Path(PROJECT).write_text(SETTING.sub(f"MARKETING_VERSION = {following};", text))
        git("commit", "-q", "-m", f"Start version {following}", "--", PROJECT)
        git("push", "-q", "origin", f"HEAD:refs/heads/{branch}")
    if tagged is None:
        git("tag", "-f", "-a", tag, commit, "-m", f"Just Maple {version}")
        git("push", "-q", "origin", f"refs/tags/{tag}")
    print(f"version={version}\nnext={following}\nbranch={branch}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "")

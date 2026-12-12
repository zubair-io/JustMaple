#!/bin/sh
# Xcode Cloud post-clone hook for Just Maple.
#
# The app links MapleUI from the vendor/maple submodule (public GitHub
# zubair-io/Maple). Xcode Cloud normally clones submodules itself; this makes
# sure the pinned commit is there before packages resolve, and fails with a
# readable message if it is not.
set -eu

REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/../.." && pwd)}"

echo "==> Checking out the pinned Maple (vendor/maple)"
git -C "$REPO_ROOT" submodule sync vendor/maple
n=1
until git -C "$REPO_ROOT" submodule update --init vendor/maple; do
    [ "$n" -ge 4 ] && { echo "ERROR: could not check out vendor/maple" >&2; exit 1; }
    echo "==> retrying submodule checkout ($n)" >&2
    sleep $((n * 5)); n=$((n + 1))
done
git -C "$REPO_ROOT" submodule status vendor/maple

if [ ! -f "$REPO_ROOT/vendor/maple/src/apple/Packages/MapleUI/Package.swift" ]; then
    echo "ERROR: vendor/maple has no src/apple/Packages/MapleUI; the app cannot resolve MapleUI" >&2
    exit 1
fi


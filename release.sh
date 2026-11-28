#!/usr/bin/env bash
# Cut a release: ./release.sh <version> "<what changed>"
#
# Tests first, then the changelog entry, the commit and the tag. Apps pick a new minor up with
# File → Packages → Update; nothing reaches them until the tag exists.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:?usage: ./release.sh 1.5.0 \"what changed\"}"
SUMMARY="${2:?say what changed, one line — it goes in the changelog}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must look like 1.5.0"; exit 1; }
git rev-parse "$VERSION" >/dev/null 2>&1 && { echo "$VERSION already exists"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "commit your changes first:"; git status --short; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "release from main"; exit 1; }

echo "Testing…"
swift build
swift test

# The entry is written here unless this version already has one: a release worth more than a
# one-line summary gets its changelog written by hand, and a second heading for the same version
# would be the first thing anyone reads.
python3 - "$VERSION" "$SUMMARY" <<'PY'
import sys, datetime, pathlib
version, summary = sys.argv[1], sys.argv[2]
p = pathlib.Path("CHANGELOG.md")
text = p.read_text()
if f"## {version} —" in text:
    print(f"CHANGELOG.md already describes {version}; keeping it")
    raise SystemExit(0)
entry = f"## {version} — {datetime.date.today()}\n\n- {summary}\n\n"
i = text.index("## ")
p.write_text(text[:i] + entry + text[i:])
PY

git add CHANGELOG.md
git diff --cached --quiet || git commit -m "$VERSION: $SUMMARY"
git tag -a "$VERSION" -m "$VERSION: $SUMMARY"
git push origin main
git push origin "$VERSION"
echo
echo "Released $VERSION. In an app: File → Packages → Update to Latest Package Versions."

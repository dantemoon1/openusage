#!/usr/bin/env bash
# Brings upstream changes into the fork's branch, then builds and tests. It never installs: an update
# this script has not proven is never put on the Mac.
#
# Usage: script/fork/update_from_upstream.sh [branch]
#        branch defaults to the current branch (antigravity-cli)

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
BRANCH="${1:-$(git rev-parse --abbrev-ref HEAD)}"

git remote get-url upstream >/dev/null 2>&1 || {
  echo "error: no 'upstream' remote; add it with:" >&2
  echo "  git remote add upstream https://github.com/robinebers/openusage.git" >&2
  exit 1
}

echo "==> fetching upstream"
git fetch upstream --tags

BEFORE="$(git rev-parse HEAD)"
if git merge-base --is-ancestor upstream/main HEAD; then
  echo "==> already contains upstream/main; nothing to merge"
else
  echo "==> upstream commits not in this branch:"
  git log --oneline "HEAD..upstream/main" | sed 's/^/    /'
  echo "==> files this branch changed that upstream also touched:"
  git diff --name-only "$(git merge-base HEAD upstream/main)" HEAD >/tmp/fork_changed.txt
  git diff --name-only "$(git merge-base HEAD upstream/main)" upstream/main >/tmp/upstream_changed.txt
  comm -12 <(sort /tmp/fork_changed.txt) <(sort /tmp/upstream_changed.txt) | sed 's/^/    /' || true

  echo "==> merging upstream/main into $BRANCH"
  if ! git merge --no-edit upstream/main; then
    echo >&2
    echo "==> merge stopped on conflicts. Resolve them, then re-run this script." >&2
    echo "    The fork's own files are:" >&2
    sed 's/^/      /' /tmp/fork_changed.txt >&2
    exit 1
  fi
fi

echo "==> swift build"
swift build

echo "==> tests"
script/test_quiet.sh

echo "==> staging the fork build"
script/fork/build_release.sh

echo
echo "==> updated and tested: $(git rev-parse --short HEAD) (was $(git rev-parse --short "$BEFORE"))"
echo "    Nothing was installed. Review the build, then install it with:"
echo "      script/fork/backup_existing.sh && script/fork/install.sh --yes"

#!/bin/bash
# Commit with UTC timestamps (a local time zone narrows down where the author lives) after the privacy check.
#   tools/commit.sh -m "message"   (any git commit arguments)
set -e
cd "$(git rev-parse --show-toplevel)"
tools/privacy_check.sh --staged
TZ=UTC GIT_AUTHOR_DATE="$(TZ=UTC date -u +%Y-%m-%dT%H:%M:%S+0000)" GIT_COMMITTER_DATE="$(TZ=UTC date -u +%Y-%m-%dT%H:%M:%S+0000)" git commit "$@"

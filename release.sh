#!/bin/bash
# Builds on this Mac and publishes a GitHub release: ./release.sh 1.1.4
set -euo pipefail
cd "$(dirname "$0")"
V=${1:?usage: ./release.sh <version>}
VERSION=$V ./build.sh
git tag "v$V" 2>/dev/null || true
git push -q origin main "v$V"
gh release create "v$V" "dist/ClaudeUsage-$V.dmg" -R krist7599555/claude-usage --title "Claude Usage $V" --notes "![screenshot](https://github.com/krist7599555/claude-usage/blob/v$V/docs/screenshot.png?raw=true)

Not notarized: after dragging the app to Applications, right-click it and choose Open, or run \`xattr -dr com.apple.quarantine /Applications/ClaudeUsage.app\`."

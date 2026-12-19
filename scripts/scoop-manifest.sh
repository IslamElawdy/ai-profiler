#!/bin/bash
# Prints the Scoop manifest for a release of the standalone build, for the
# bucket at github.com/<owner>/scoop-bucket:
#
#   scripts/scoop-manifest.sh 0.2.0 checksums.txt > bucket/ai-profiler.json
#
# `checksums.txt` is the release's: "<sha256>  ai-profiler-cli-<os>-<arch>.<ext>"
# per line, as `sha256sum` writes it.
set -euo pipefail

version="${1:?usage: $0 <version> <checksums.txt>}"
checksums="${2:?usage: $0 <version> <checksums.txt>}"
repo="${AIPROF_REPOSITORY:-${GITHUB_REPOSITORY:?Set AIPROF_REPOSITORY to owner/repo}}"
base="https://github.com/$repo/releases/download/v$version"

sha() {
  local sum
  sum="$(awk -v f="ai-profiler-cli-$1.zip" '$2 == f || $2 == "*" f { print $1 }' "$checksums")"
  if [[ -z "$sum" ]]; then
    echo "error: ai-profiler-cli-$1.zip is not in $checksums" >&2
    exit 1
  fi
  echo "$sum"
}

# Looked up before the heredoc: a failure inside its $(...) would not stop the
# script, and a manifest with an empty hash would go out.
windows_x64="$(sha windows-x64)"
windows_arm64="$(sha windows-arm64)"

cat <<EOF
{
  "version": "$version",
  "description": "Profile Claude Code, Codex, ChatGPT and other AI sessions",
  "homepage": "https://github.com/$repo",
  "license": "MIT",
  "architecture": {
    "64bit": {
      "url": "$base/ai-profiler-cli-windows-x64.zip",
      "hash": "$windows_x64"
    },
    "arm64": {
      "url": "$base/ai-profiler-cli-windows-arm64.zip",
      "hash": "$windows_arm64"
    }
  },
  "bin": [
    "ai-profiler.exe",
    ["ai-profiler.exe", "aiprof"]
  ]
}
EOF

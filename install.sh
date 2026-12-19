#!/bin/sh
# Installs the standalone ai-profiler, which needs no Node:
#
#   AIPROF_REPOSITORY=owner/ai-profiler sh install.sh
#
# Environment:
#   AIPROF_VERSION      a release to install, e.g. 0.2.0 (default: the latest)
#   AIPROF_INSTALL_DIR  where to put it (default: ~/.local/bin)
#   AIPROF_DOWNLOAD_BASE  where the archives are, instead of the GitHub release
#                        (CI points it at the build it just made)
#
# Re-running it upgrades in place, so hooks registered by `install-hooks`,
# which point at the installed path, keep working.
set -eu

repo="${AIPROF_REPOSITORY:-}"
if [ -z "$repo" ] && [ -z "${AIPROF_DOWNLOAD_BASE:-}" ]; then
  echo "Set AIPROF_REPOSITORY to owner/repo or set AIPROF_DOWNLOAD_BASE" >&2
  exit 1
fi
install_dir="${AIPROF_INSTALL_DIR:-$HOME/.local/bin}"

fail() {
  echo "error: $*" >&2
  exit 1
}

case "$(uname -s)" in
  Darwin) os=macos; legacy_os=darwin ;;
  Linux) os=linux; legacy_os=linux ;;
  *) fail "no prebuilt binary for $(uname -s); build from source with Node 22+" ;;
esac
case "$(uname -m)" in
  arm64 | aarch64) arch=arm64 ;;
  x86_64 | amd64) arch=x64 ;;
  *) fail "no prebuilt binary for $(uname -m); build from source with Node 22+" ;;
esac

if [ -n "${AIPROF_DOWNLOAD_BASE:-}" ]; then
  base="$AIPROF_DOWNLOAD_BASE"
elif [ -n "${AIPROF_VERSION:-}" ]; then
  base="https://github.com/$repo/releases/download/v${AIPROF_VERSION#v}"
else
  base="https://github.com/$repo/releases/latest/download"
fi
archive="ai-profiler-cli-$os-$arch.tar.gz"
# Releases before the cli- rename, for a AIPROF_VERSION pinned to one of them.
legacy_archive="ai-profiler-$legacy_os-$arch.tar.gz"

if command -v curl >/dev/null 2>&1; then
  fetch() { curl -fsSL "$1" -o "$2"; }
elif command -v wget >/dev/null 2>&1; then
  fetch() { wget -q "$1" -O "$2"; }
else
  fail "needs curl or wget"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fetch "$base/checksums.txt" "$tmp/checksums.txt" || fail "could not download $base/checksums.txt"

# A `*` before the name is sha256sum's binary-mode marker.
lookup() { awk -v f="$1" '$2 == f || $2 == "*" f { print $1 }' "$tmp/checksums.txt"; }
expected="$(lookup "$archive")"
if [ -z "$expected" ]; then
  archive="$legacy_archive"
  expected="$(lookup "$archive")"
fi
[ -n "$expected" ] || fail "no $os $arch build is listed in checksums.txt"

echo "Downloading $archive..."
fetch "$base/$archive" "$tmp/$archive" || fail "could not download $base/$archive"
if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$tmp/$archive" | awk '{ print $1 }')"
else
  actual="$(shasum -a 256 "$tmp/$archive" | awk '{ print $1 }')"
fi
[ "$actual" = "$expected" ] || fail "checksum mismatch for $archive"

tar -xzf "$tmp/$archive" -C "$tmp"
mkdir -p "$install_dir"
# Moved into place rather than written over: a hook may be running the old
# binary at this very moment.
mv -f "$tmp/ai-profiler" "$install_dir/ai-profiler"
ln -sf ai-profiler "$install_dir/aiprof"

echo "Installed ai-profiler $("$install_dir/ai-profiler" --version) to $install_dir"
case ":$PATH:" in
  *":$install_dir:"*) ;;
  *) echo "Add $install_dir to your PATH to run it as 'ai-profiler' or 'aiprof'." ;;
esac

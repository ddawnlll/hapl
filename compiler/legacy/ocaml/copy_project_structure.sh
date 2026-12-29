#!/usr/bin/env bash
set -euo pipefail

# Copy:
#  1) `tree -I _build ./` output (project layout)
#  2) all Dune config files (dune, dune-project) with filenames
# into the X11 clipboard via xclip. [web:280][web:291]
#
# Usage:
#   ./copy_dune_files_to_clipboard.sh [root_dir]
#
# Dependencies:
#   - tree
#   - xclip

ROOT="${1:-.}"

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "error: '$1' not found. Please install it." >&2
    exit 1
  fi
}

need_cmd xclip
need_cmd tree

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

{
  echo "===== tree -I _build ./ ====="
  (cd "$ROOT" && tree -I _build ./)
  echo
} >> "$tmp"

mapfile -d '' files < <(
  find "$ROOT" -type f \( -name dune -o -name dune-project \) -print0 | sort -z
)

if ((${#files[@]} == 0)); then
  echo "error: no dune or dune-project files found under: $ROOT" >&2
  exit 1
fi

for f in "${files[@]}"; do
  {
    echo "===== $f ====="
    cat "$f"
    echo
  } >> "$tmp"
done

xclip -selection clipboard < "$tmp"  # copies stdin to clipboard [web:280]
echo "Copied tree output + ${#files[@]} file(s) to clipboard."


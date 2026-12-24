#!/usr/bin/env bash
# After Claude edits a .lean file: elaborate it with Lean (building its imports
# first) and, if Lean reports errors or failed #guards, hand them back to Claude.
# Set LEAN_CHECKPOINT_HOOK=off to turn it off.
set -uo pipefail
[ "${LEAN_CHECKPOINT_HOOK:-on}" = off ] && exit 0
input="$(cat)"
file="$(printf '%s' "$input" | tr '\n' ' ' | sed -n 's/.*"file_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
case "$file" in *.lean) ;; *) exit 0 ;; esac
[ -f "$file" ] || exit 0
command -v lake >/dev/null || exit 0
dir="$(cd "$(dirname "$file")" && pwd)"
pkg=""
while [ "$dir" != / ]; do
  if [ -f "$dir/lakefile.toml" ] || [ -f "$dir/lakefile.lean" ]; then pkg="$dir"; break; fi
  dir="$(dirname "$dir")"
done
[ -n "$pkg" ] || exit 0
abs="$(cd "$(dirname "$file")" && pwd)/$(basename "$file")"
rel="${abs#"$pkg"/}"
# A first run would download dependencies, or compile Mathlib from source, inside
# this hook with nothing on screen. Say what is missing instead.
why="$("$(dirname "${BASH_SOURCE[0]}")/../bin/lean-checkpoint" ready "$abs" 2>/dev/null)"
if [ $? = 3 ]; then
  echo "Lean did not check $rel: $why. Tell the user it can take a few minutes, run it, then check the file." >&2
  exit 2
fi
out="$(cd "$pkg" && lake lean "$rel" -- --json 2>&1)"
code=$?
[ "$code" = 0 ] && exit 0
# One line per error: "line L: first line of the message".
errs="$(printf '%s\n' "$out" | grep '"severity":"error"' \
  | sed -n 's/.*"data":"\([^"]\{0,255\}\)[^"]*".*"pos":{"column":[0-9]*,"line":\([0-9]*\)}.*/  line \2: \1/p' \
  | sed 's/\\n/ /g; s/  */ /g' | head -20)"
if [ -z "$errs" ]; then
  # Not elaboration errors: the imports did not build.
  errs="$(printf '%s\n' "$out" | grep -E '^error|error:' | head -20)"
fi
{
  echo "Lean reports errors in $rel (package $pkg):"
  echo "$errs"
  echo "Fix them, or use the lean-lsp tools (lean_diagnostic_messages, lean_goal) to inspect the goals."
} >&2
exit 2

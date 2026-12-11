#!/usr/bin/env bash
# Keep tmux-resurrect from ever restoring an empty save.
#
#   resurrect-guard.sh <save-file>   post-save-layout hook (server is alive)
#   resurrect-guard.sh --restore     pre-restore-all hook, also safe to run by hand
#
# Why both: when WSL shuts down (or the server is killed) during a continuum
# autosave, resurrect writes a 0-byte save and points `last` at it. The
# post-save hook can't catch that case: resurrect reads the hook from the dying
# server, gets nothing, and never runs it. Restoring that empty file then
# restores nothing (and its session-0 handling can kill the only session).
# So the restore side is the reliable place: right before restoring, if `last`
# has no panes, point it at the newest save that does and drop empty saves.

resurrect_dir() {
  local d
  d="$(tmux show -gqv @resurrect-dir 2>/dev/null)"
  d="${d/#\~/$HOME}"; d="${d//\$HOME/$HOME}"
  if [[ -n "$d" ]]; then echo "$d"; return; fi
  if [[ -d "$HOME/.tmux/resurrect" ]]; then echo "$HOME/.tmux/resurrect"
  else echo "${XDG_DATA_HOME:-$HOME/.local/share}/tmux/resurrect"; fi
}

has_panes() { [[ -s "$1" ]] && grep -q '^pane' "$1"; }

if [[ "${1:-}" == "--restore" ]]; then
  dir="$(resurrect_dir)"
  [[ -d "$dir" ]] || exit 0
  last="$dir/last"
  has_panes "$(readlink -f "$last" 2>/dev/null)" && exit 0
  good=""
  for f in $(ls -1 "$dir"/tmux_resurrect_*.txt 2>/dev/null | sort -r); do
    if has_panes "$f"; then good="$f"; break; fi
  done
  [[ -n "$good" ]] || exit 0
  ln -fs "$(basename "$good")" "$last"
  for f in "$dir"/tmux_resurrect_*.txt; do has_panes "$f" || rm -f "$f"; done
  tmux display-message "resurrect-guard: last save was empty, restoring $(basename "$good")" 2>/dev/null
  exit 0
fi

# post-save-layout: $1 is the save just written. If it has no panes, or it was
# taken while the machine is shutting down (systemd is killing panes, so the
# save is partial), copy the previous save over it; resurrect then sees
# "no change", deletes it and keeps `last` as is.
shutting_down() {
  local s
  for s in "$(systemctl --user is-system-running 2>/dev/null)" "$(systemctl is-system-running 2>/dev/null)"; do
    [[ "$s" == stopping ]] && return 0
  done
  return 1
}
save_file="$1"
[[ -f "$save_file" ]] || exit 0
has_panes "$save_file" && ! shutting_down && exit 0
prev="$(readlink -f "$(dirname "$save_file")/last" 2>/dev/null)"
if [[ -n "$prev" && "$prev" != "$(readlink -f "$save_file")" ]] && has_panes "$prev"; then
  cat "$prev" > "$save_file"
fi

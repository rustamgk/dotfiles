#!/usr/bin/env bash
# =============================================================================
# sync.sh - One command to bring this machine in line with the repo (and back)
#
# Usage:
#   ./scripts/sync.sh pull     # git pull, then import kube + zoxide (+ claude, asks)
#   ./scripts/sync.sh push     # export kube + zoxide (+ claude, asks), commit, push
#
#   make pull / make push      # same thing
#
# Every step is skipped when there is nothing new, so pull/push only ask for a
# passphrase when a snapshot actually changed. Passphrases can come from
# $KUBE_SYNC_PASSPHRASE / $CLAUDE_SYNC_PASSPHRASE (e.g. via `op read` in
# ~/.zshrc.local); otherwise they are asked on the terminal.
# Set SYNC_CLAUDE=yes|no to answer the Claude question non-interactively.
# =============================================================================
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$DOTFILES_DIR/scripts"
cd "$DOTFILES_DIR"

BLUE='\033[0;34m'; YELLOW='\033[1;33m'; NC='\033[0m'
step() { echo -e "\n${BLUE}==> $*${NC}"; }
warn() { echo -e "${YELLOW}WARN:${NC} $*" >&2; }
has_tty() { { : </dev/tty; } 2>/dev/null; }

sha() { if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
CLAUDE_STATE="$HOME/.claude/.dotfiles-sync"   # written by claude-sync.sh
claude_parts_sha() { if compgen -G "secrets/claude.part*.gpg" >/dev/null; then cat secrets/claude.part*.gpg | sha; else echo none; fi; }
SYNC_PATHS=(secrets history/zoxide.txt)

ask_yn() {  # $1=prompt, $2=env override value
  case "${2:-}" in yes|y|1|true) return 0 ;; no|n|0|false) return 1 ;; esac
  has_tty || return 1
  local a; read -rp "$1 [y/N] " a </dev/tty || a=""; [[ "$a" == [yY]* ]]
}

do_pull() {
  if [[ "${SYNC_PULLED:-}" != 1 ]]; then
    step "git pull"
    git pull --ff-only --autostash
    # re-run the freshly pulled version of this script
    SYNC_PULLED=1 exec "$S/sync.sh" pull
  fi

  step "kubeconfigs"
  if [[ -f secrets/kube.tar.gpg ]]; then
    bash "$S/kube-sync.sh" import || warn "kube import failed - retry: ./scripts/kube-sync.sh import -f"
  else
    echo "no secrets/kube.tar.gpg"
  fi

  step "zoxide"
  if command -v zoxide >/dev/null && [[ -f history/zoxide.txt ]]; then
    bash "$S/zoxide-sync.sh" import || warn "zoxide import failed"
  else
    echo "skipped (no zoxide or no history/zoxide.txt)"
  fi

  step "Claude sessions"
  local cur; cur="$(claude_parts_sha)"
  if [[ "$cur" == none ]]; then
    echo "no snapshot"
  elif [[ -f "$CLAUDE_STATE" && "$(cat "$CLAUDE_STATE")" == "$cur" ]]; then
    echo "already have this snapshot"
  elif ask_yn "New Claude sessions snapshot in the repo. Import it now?" "${SYNC_CLAUDE:-}"; then
    bash "$S/claude-sync.sh" import || warn "claude import failed - retry: make claude-import"
  else
    echo "skipped (later: make claude-import)"
  fi
}

do_push() {
  step "git pull (so the push doesn't conflict)"
  git pull --ff-only --autostash

  step "kubeconfigs"
  bash "$S/kube-sync.sh" export || warn "kube export failed"

  step "zoxide"
  if command -v zoxide >/dev/null; then bash "$S/zoxide-sync.sh" export || warn "zoxide export failed"; fi

  step "Claude sessions"
  if ask_yn "Take a fresh Claude sessions snapshot (~tens of MB in git history)?" "${SYNC_CLAUDE:-}"; then
    bash "$S/claude-sync.sh" export || warn "claude export failed"
  else
    echo "skipped"
  fi

  step "commit + push"
  git add -A -- "${SYNC_PATHS[@]}"
  if git diff --cached --quiet -- "${SYNC_PATHS[@]}"; then
    echo "nothing changed"; return 0
  fi
  git diff --cached --stat -- "${SYNC_PATHS[@]}"
  local what=(); local f
  for f in $(git diff --cached --name-only -- "${SYNC_PATHS[@]}"); do
    case "$f" in
      secrets/kube*)    what+=(kubeconfigs) ;;
      secrets/claude*)  what+=("claude sessions") ;;
      history/zoxide*)  what+=(zoxide) ;;
    esac
  done
  local msg; msg="sync: $(printf '%s\n' "${what[@]}" | awk '!s[$0]++' | paste -sd, - | sed 's/,/, /g') from $(hostname -s 2>/dev/null || hostname)"
  git commit -m "$msg" -- "${SYNC_PATHS[@]}"
  git push
}

case "${1:-}" in
  pull) do_pull ;;
  push) do_push ;;
  *) sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1 ;;
esac

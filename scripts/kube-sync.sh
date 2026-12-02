#!/usr/bin/env bash
# =============================================================================
# kube-sync.sh - Move ~/.kube configs between machines, ENCRYPTED
#
# Usage:
#   ./scripts/kube-sync.sh export [-f]   # ~/.kube/{config,*.yml,...} -> secrets/kube.tar.gpg
#   ./scripts/kube-sync.sh import [-f]   # secrets/kube.tar.gpg -> ~/.kube (backs up first)
#   ./scripts/kube-sync.sh status        # does anything need exporting / importing?
#
# Both directions are skipped when there is nothing new (no passphrase asked):
#   import: the blob is the one this machine last imported/exported
#   export: the kubeconfigs are byte-identical to what the blob holds
# -f forces it. State lives in ~/.kube/.dotfiles-sync (not synced).
#
# The kubeconfigs contain client private keys (client-key-data) and this repo
# is PUBLIC, so only the gpg-encrypted archive (AES256, passphrase) is ever
# written into the repo. Use a long, unique passphrase and keep it in
# 1Password - anyone with the passphrase gets cluster access.
#
# Passphrase: asked on the terminal, or taken from $KUBE_SYNC_PASSPHRASE.
# =============================================================================
set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BLOB="$DOTFILES_DIR/secrets/kube.tar.gpg"
KUBE_DIR="$HOME/.kube"
STATE="$KUBE_DIR/.dotfiles-sync"

die()  { echo "ERROR: $*" >&2; exit 1; }
has_tty() { { : </dev/tty; } 2>/dev/null; }
command -v gpg >/dev/null || die "gpg not installed (brew install gnupg / apt install gnupg)"
export GPG_TTY="${GPG_TTY:-$(tty 2>/dev/null || true)}"

sha() { if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
state_get() { [[ -f "$STATE" ]] && sed -n "s/^$1=//p" "$STATE" || true; }
state_set() {  # blob_sha plain_sha
  mkdir -p "$KUBE_DIR"
  printf 'blob=%s\nplain=%s\n' "$1" "$2" > "$STATE"; chmod 600 "$STATE"
}
blob_sha() { [[ -f "$BLOB" ]] && sha < "$BLOB" || echo none; }

# Kubeconfig files directly in ~/.kube (skip caches, kubectx state, backups, junk).
list_files() {
  [[ -d "$KUBE_DIR" ]] || return 0
  (cd "$KUBE_DIR" && find . -maxdepth 1 -type f \
      ! -name '.*' ! -name 'kubectx' ! -name 'out.txt' \
      -exec grep -lq '^kind: Config' {} \; -print | sed 's#^\./##' | LC_ALL=C sort)
}
# Hash of names + contents of the given files under directory $1.
plain_sha() {
  local d="$1"; shift
  local f; for f in "$@"; do printf '%s\0' "$f"; cat "$d/$f"; printf '\0'; done | sha
}

ask_pass() {  # $1=confirm|once -> PASS
  if [[ -n "${KUBE_SYNC_PASSPHRASE:-}" ]]; then PASS="$KUBE_SYNC_PASSPHRASE"; return; fi
  has_tty || die "No terminal for the passphrase; set KUBE_SYNC_PASSPHRASE"
  read -rsp "kube-sync passphrase: " PASS </dev/tty; echo >/dev/tty
  if [[ "$1" == confirm ]]; then
    local p2; read -rsp "Repeat passphrase: " p2 </dev/tty; echo >/dev/tty
    [[ "$PASS" == "$p2" ]] || die "Passphrases don't match"
  fi
  [[ -n "$PASS" ]] || die "Empty passphrase"
}

# Warn about exec-auth tools the imported contexts need but this machine lacks.
check_auth_tools() {
  command -v kubectl >/dev/null || return 0
  local cmds c; cmds="$(kubectl config view -o jsonpath='{range .users[*]}{.user.exec.command}{"\n"}{end}' 2>/dev/null | sort -u)"
  for c in $cmds; do
    command -v "$c" >/dev/null || echo "  WARN: some contexts need '$c' (not installed)"
  done
  if grep -qx kubelogin <<<"$cmds" && command -v az >/dev/null \
     && ! az account show -o none 2>/dev/null; then
    echo "  NOTE: AKS contexts use 'kubelogin --login azurecli' - run: az login"
  fi
}

force=false; [[ "${2:-}" == "-f" || "${2:-}" == "--force" ]] && force=true

case "${1:-}" in
  export)
    files=(); while IFS= read -r f; do files+=("$f"); done < <(list_files)
    [[ ${#files[@]} -gt 0 ]] || die "No kubeconfig files found in $KUBE_DIR"
    cur="$(plain_sha "$KUBE_DIR" "${files[@]}")"
    if ! $force && [[ "$cur" == "$(state_get plain)" && "$(blob_sha)" == "$(state_get blob)" ]]; then
      echo "kube: unchanged since last sync, nothing to export (-f to force)"; exit 0
    fi
    echo "Encrypting ${#files[@]} kubeconfig file(s): ${files[*]}"
    ask_pass confirm
    mkdir -p "$(dirname "$BLOB")"
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    COPYFILE_DISABLE=1 tar -C "$KUBE_DIR" -czf "$tmp/kube.tgz" "${files[@]}"
    gpg --batch --yes --pinentry-mode loopback --symmetric \
        --cipher-algo AES256 --s2k-digest-algo SHA512 --s2k-count 65011712 \
        --passphrase-fd 3 -o "$tmp/kube.tgz.gpg" "$tmp/kube.tgz" 3< <(printf '%s' "$PASS")
    [[ -s "$tmp/kube.tgz.gpg" ]] || die "Encryption failed, repo blob unchanged"
    mv "$tmp/kube.tgz.gpg" "$BLOB"
    state_set "$(blob_sha)" "$cur"
    echo "Wrote $BLOB ($(wc -c < "$BLOB" | tr -d ' ') bytes)"
    ;;

  import)
    [[ -f "$BLOB" ]] || die "No encrypted kube archive at $BLOB"
    bsha="$(blob_sha)"
    if ! $force && [[ "$bsha" == "$(state_get blob)" ]]; then
      echo "kube: already have this snapshot, nothing to import (-f to force)"; exit 0
    fi
    ask_pass once
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    gpg --batch --quiet --pinentry-mode loopback --decrypt --passphrase-fd 3 \
        -o "$tmp/kube.tgz" "$BLOB" 3< <(printf '%s' "$PASS") \
      || die "Decrypt failed (wrong passphrase?) - nothing changed"
    mkdir -p "$tmp/x" && tar -C "$tmp/x" -xzf "$tmp/kube.tgz"
    mkdir -p "$KUBE_DIR"; chmod 700 "$KUBE_DIR"
    backup="$KUBE_DIR/bak/$(date +%Y%m%d_%H%M%S)"
    names=(); changed=0
    for f in "$tmp/x"/*; do
      name="$(basename "$f")"; names+=("$name")
      cmp -s "$f" "$KUBE_DIR/$name" 2>/dev/null && continue
      if [[ -f "$KUBE_DIR/$name" ]]; then mkdir -p "$backup"; cp -p "$KUBE_DIR/$name" "$backup/"; fi
      install -m 600 "$f" "$KUBE_DIR/$name"
      echo "  updated $KUBE_DIR/$name"; changed=$((changed + 1))
    done
    sorted=(); while IFS= read -r n; do sorted+=("$n"); done < <(printf '%s\n' "${names[@]}" | LC_ALL=C sort)
    state_set "$bsha" "$(plain_sha "$tmp/x" "${sorted[@]}")"
    echo "kube: $changed of ${#names[@]} file(s) changed"
    [[ -d "$backup" ]] && echo "Previous versions backed up to $backup"
    echo "Current context: $(kubectl config current-context 2>/dev/null || echo '-')"
    check_auth_tools
    ;;

  status)
    files=(); while IFS= read -r f; do files+=("$f"); done < <(list_files)
    local_changed=no; blob_changed=no
    [[ ${#files[@]} -gt 0 && "$(plain_sha "$KUBE_DIR" "${files[@]}")" != "$(state_get plain)" ]] && local_changed=yes
    [[ "$(blob_sha)" != "$(state_get blob)" ]] && blob_changed=yes
    echo "kube: local kubeconfigs changed since last sync: $local_changed; repo snapshot is new: $blob_changed"
    ;;

  *)
    sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1 ;;
esac

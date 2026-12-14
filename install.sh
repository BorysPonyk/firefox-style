#!/usr/bin/env bash
# Firefox style installer for macOS and Linux.
#
#   Install:    curl -fsSL https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.sh | bash
#   Uninstall:  curl -fsSL https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.sh | bash -s -- --uninstall
#
# Also works from a cloned repo:  ./install.sh  [--uninstall]
set -euo pipefail

REPO="BorysPonyk/firefox-style"
BRANCH="main"
# Set by resolve_base(). FFSTYLE_RAW overrides the download location.
RAW_BASE="${FFSTYLE_RAW:-}"
MARK_BEGIN="// >>> firefox-style >>>"
MARK_END="// <<< firefox-style <<<"

MODE="install"
for arg in "$@"; do
  case "$arg" in
    --uninstall|-u) MODE="uninstall" ;;
    -h|--help) sed -n '2,8p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m  %s\n' "$*"; }
die()  { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------- where Firefox keeps its profiles ----------
case "$(uname -s)" in
  Darwin)
    ROOTS=("$HOME/Library/Application Support/Firefox")
    ;;
  Linux)
    ROOTS=(
      "${XDG_CONFIG_HOME:-$HOME/.config}/mozilla/firefox"
      "$HOME/.mozilla/firefox"
      "$HOME/snap/firefox/common/.mozilla/firefox"
      "$HOME/.var/app/org.mozilla.firefox/config/mozilla/firefox"
      "$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox"
    )
    ;;
  *) die "Unsupported OS: $(uname -s). On Windows use install.ps1." ;;
esac

find_root() {
  local r
  for r in "${ROOTS[@]}"; do
    [ -f "$r/profiles.ini" ] && { printf '%s' "$r"; return 0; }
  done
  return 1
}

firefox_running() {
  if [ "$(uname -s)" = "Darwin" ]; then
    pgrep -f 'Firefox.app/Contents/MacOS/firefox' >/dev/null 2>&1
  else
    pgrep -x firefox >/dev/null 2>&1 || pgrep -x firefox-bin >/dev/null 2>&1
  fi
}

# Start Firefox once in the background so it creates its first profile.
create_profile() {
  local cmd=()
  if [ "$(uname -s)" = "Darwin" ]; then
    local app
    for app in "/Applications/Firefox.app" "$HOME/Applications/Firefox.app"; do
      [ -x "$app/Contents/MacOS/firefox" ] && { cmd=("$app/Contents/MacOS/firefox"); break; }
    done
  else
    if command -v firefox >/dev/null 2>&1; then
      cmd=(firefox)
    elif command -v flatpak >/dev/null 2>&1 && flatpak info org.mozilla.firefox >/dev/null 2>&1; then
      cmd=(flatpak run org.mozilla.firefox)
    fi
  fi
  [ ${#cmd[@]} -gt 0 ] || die "Firefox is not installed. Install it first, then run this command again."

  say "No Firefox profile yet - starting Firefox once in the background to create it..."
  "${cmd[@]}" --headless about:blank >/dev/null 2>&1 &
  local pid=$! i
  for i in $(seq 1 30); do
    sleep 1
    find_root >/dev/null && [ -n "$(default_profile "$(find_root)" 2>/dev/null)" ] && break
  done
  sleep 2
  kill "$pid" >/dev/null 2>&1 || true
  wait "$pid" 2>/dev/null || true
}

# Profile Firefox actually uses: [Install...] Default=, else [Profile] with Default=1, else the first one.
default_profile() {
  local root="$1" rel
  rel="$(tr -d '\r' < "$root/profiles.ini" | awk -F= '
    /^\[/ { sec = $0; next }
    sec ~ /^\[Install/ && $1 == "Default" && inst == "" { inst = $2 }
    sec ~ /^\[Profile/ {
      if ($1 == "Path") { path[sec] = $2; if (first == "") first = sec }
      if ($1 == "Default" && $2 == "1") def = sec
    }
    END {
      if (inst != "") print inst
      else if (def != "") print path[def]
      else if (first != "") print path[first]
    }')"
  [ -n "$rel" ] || return 1
  case "$rel" in
    /*) printf '%s' "$rel" ;;
    *)  printf '%s' "$root/$rel" ;;
  esac
}

# ---------- source files: local clone or GitHub ----------
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

http_get() { # http_get <url> [extra curl header]
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL ${2:+-H "$2"} "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO- ${2:+--header="$2"} "$1"
  else
    return 1
  fi
}

# raw.githubusercontent.com caches files per branch for several minutes,
# so a fresh install could get an old version. Download from the latest
# commit SHA instead: URLs pinned to a commit are never stale.
resolve_base() {
  [ -n "$RAW_BASE" ] && return 0
  local sha
  sha="$(http_get "https://api.github.com/repos/$REPO/commits/$BRANCH" \
         "Accept: application/vnd.github.sha" 2>/dev/null || true)"
  if printf '%s' "$sha" | grep -Eq '^[0-9a-f]{40}$'; then
    RAW_BASE="https://raw.githubusercontent.com/$REPO/$sha"
    say "Version: ${sha:0:7}"
  else
    RAW_BASE="https://raw.githubusercontent.com/$REPO/$BRANCH"
    warn "Could not look up the latest commit; files may be up to a few minutes old."
  fi
}

fetch() { # fetch <repo-relative-path> <dest>
  if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/$1" ]; then
    cp "$SCRIPT_DIR/$1" "$2"
  elif command -v curl >/dev/null 2>&1; then
    curl -fsSL "$RAW_BASE/$1" -o "$2" || die "Could not download $1"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$2" "$RAW_BASE/$1" || die "Could not download $1"
  else
    die "Need curl or wget to download files."
  fi
}

strip_block() { # remove our marked block from user.js
  local f="$1"
  [ -f "$f" ] || return 0
  awk -v b="$MARK_BEGIN" -v e="$MARK_END" '$0 == b { skip = 1; next } $0 == e { skip = 0; next } !skip' "$f" > "$f.tmp"
  mv "$f.tmp" "$f"
}

# ---------- main ----------
ROOT="$(find_root || true)"
if [ -z "$ROOT" ] || [ -z "$(default_profile "$ROOT" 2>/dev/null)" ]; then
  [ "$MODE" = "uninstall" ] && die "No Firefox profile found - nothing to uninstall."
  create_profile
  ROOT="$(find_root || true)"
fi
[ -n "$ROOT" ] || die "Could not find a Firefox profile. Open Firefox once, close it, and run this again."
PROFILE="$(default_profile "$ROOT")" || die "Could not read $ROOT/profiles.ini"
[ -d "$PROFILE" ] || die "Profile folder does not exist: $PROFILE"
say "Firefox profile: $PROFILE"

CSS="$PROFILE/chrome/userChrome.css"
USERJS="$PROFILE/user.js"

if [ "$MODE" = "uninstall" ]; then
  if [ -f "$CSS" ]; then
    rm -f "$CSS"
    say "Removed chrome/userChrome.css"
    latest_bak="$(ls -1t "$PROFILE/chrome/"userChrome.css.bak-* 2>/dev/null | head -n1 || true)"
    if [ -n "$latest_bak" ]; then
      cp "$latest_bak" "$CSS"
      say "Restored your previous userChrome.css from $(basename "$latest_bak")"
    fi
  fi
  strip_block "$USERJS"
  say "Removed style settings from user.js"
else
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  if [ -z "$SCRIPT_DIR" ] || [ ! -f "$SCRIPT_DIR/chrome/userChrome.css" ]; then
    resolve_base
  fi
  fetch "chrome/userChrome.css" "$TMP/userChrome.css"
  fetch "user.js" "$TMP/user.js"

  mkdir -p "$PROFILE/chrome"
  if [ -f "$CSS" ] && ! cmp -s "$CSS" "$TMP/userChrome.css"; then
    if ! grep -q 'firefox-style' "$CSS" 2>/dev/null; then
      bak="$CSS.bak-$(date +%Y%m%d-%H%M%S)"
      cp "$CSS" "$bak"
      say "Backed up your existing userChrome.css to $(basename "$bak")"
    fi
  fi
  cp "$TMP/userChrome.css" "$CSS"
  say "Installed chrome/userChrome.css"

  strip_block "$USERJS"
  {
    [ -s "$USERJS" ] && [ -n "$(tail -c1 "$USERJS")" ] && echo
    echo "$MARK_BEGIN"
    tr -d '\r' < "$TMP/user.js"
    echo "$MARK_END"
  } >> "$USERJS"
  say "Updated user.js"
fi

if firefox_running; then
  warn "Firefox is running. Quit it completely and start it again to apply the changes."
else
  say "Done. Start Firefox to see the result."
fi

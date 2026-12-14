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

# ---------- Firefox settings in prefs.js ----------
# Two settings live in prefs.js, which can only be edited while Firefox is
# closed:
# 1. Toolbar layout (browser.uiCustomization.state). The style puts the tab
#    strip right after the address bar, so buttons that sit after the
#    address bar move to the end of the tab strip (into the right corner).
#    "unified-extensions-button" cannot leave the nav bar; the style
#    positions it itself.
# 2. Sidebar (sidebar.backupState): open the Tree Style Tab panel, if that
#    extension is installed, so the auto-hiding sidebar shows the tab tree.
#    Firefox uses this when it starts without restoring a previous session.
TST_ID="treestyletab@piro.sakura.ne.jp"
TST_PANEL="treestyletab_piro_sakura_ne_jp-sidebar-action"

# JavaScript used on macOS through JXA (osascript), which every Mac has.
# Prints "<buttons moved> <sidebar changed 0/1>".
PREFS_JS='
ObjC.import("Foundation");
function prefRe(name) {
  return new RegExp("^user_pref\\(\"" + name.replace(/\./g, "\\.") + "\", \"((?:[^\"\\\\]|\\\\.)*)\"\\);$", "m");
}
function readPref(text, name) {
  var m = text.match(prefRe(name));
  if (!m) return null;
  try { return JSON.parse(JSON.parse("\"" + m[1] + "\"")); } catch (e) { return null; }
}
function writePref(text, name, obj) {
  var line = "user_pref(\"" + name + "\", " + JSON.stringify(JSON.stringify(obj)) + ");";
  var re = prefRe(name);
  if (re.test(text)) return text.replace(re, function () { return line; });
  return text.replace(/\n*$/, "\n") + line + "\n";
}
function moveButtons(text) {
  var state = readPref(text, "browser.uiCustomization.state");
  if (!state || !state.placements) return [text, 0];
  var p = state.placements, nav = p["nav-bar"] || [], tabs = p["TabsToolbar"] || [];
  var i = nav.indexOf("urlbar-container");
  if (i < 0) return [text, 0];
  var move = nav.slice(i + 1).filter(function (id) {
    return id !== "unified-extensions-button" && id.indexOf("customizableui-special-") !== 0;
  });
  if (!move.length) return [text, 0];
  p["nav-bar"] = nav.filter(function (id) { return move.indexOf(id) < 0; });
  p["TabsToolbar"] = tabs.concat(move.filter(function (id) { return tabs.indexOf(id) < 0; }));
  return [writePref(text, "browser.uiCustomization.state", state), move.length];
}
function openSidebar(text, panel) {
  var st = readPref(text, "sidebar.backupState") || {};
  if (st.command === panel && st.panelOpen === true) return [text, 0];
  st.command = panel;
  st.panelOpen = true;
  return [writePref(text, "sidebar.backupState", st), 1];
}
function run(argv) {
  var path = argv[0], panel = argv[1] || "";
  var text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null).js;
  var a = moveButtons(text), b = panel ? openSidebar(a[0], panel) : [a[0], 0];
  if (a[1] || b[1]) $(b[0]).writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null);
  return a[1] + " " + b[1];
}'

# The same in Python, used on Linux.
PREFS_PY='
import json, re, sys
path, panel = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else "")
text = open(path, encoding="utf-8").read()

def pref_re(name):
    return re.compile(r"^user_pref\(\"" + re.escape(name) + r"\", \"((?:[^\"\\]|\\.)*)\"\);$", re.M)

def read_pref(text, name):
    m = pref_re(name).search(text)
    if not m:
        return None
    try:
        return json.loads(json.loads("\"" + m.group(1) + "\""))
    except ValueError:
        return None

def write_pref(text, name, obj):
    value = json.dumps(json.dumps(obj, separators=(",", ":"), ensure_ascii=False), ensure_ascii=False)
    line = "user_pref(\"" + name + "\", " + value + ");"
    m = pref_re(name).search(text)
    if m:
        return text[:m.start()] + line + text[m.end():]
    return text.rstrip("\n") + "\n" + line + "\n"

moved = 0
state = read_pref(text, "browser.uiCustomization.state")
if state and "placements" in state:
    p = state["placements"]
    nav, tabs = p.get("nav-bar", []), p.get("TabsToolbar", [])
    if "urlbar-container" in nav:
        i = nav.index("urlbar-container")
        move = [x for x in nav[i + 1:] if x != "unified-extensions-button" and not x.startswith("customizableui-special-")]
        if move:
            p["nav-bar"] = [x for x in nav if x not in move]
            p["TabsToolbar"] = tabs + [x for x in move if x not in tabs]
            text = write_pref(text, "browser.uiCustomization.state", state)
            moved = len(move)

sidebar = 0
if panel:
    st = read_pref(text, "sidebar.backupState")
    st = st if isinstance(st, dict) else {}
    if not (st.get("command") == panel and st.get("panelOpen") is True):
        st["command"], st["panelOpen"] = panel, True
        text = write_pref(text, "sidebar.backupState", st)
        sidebar = 1

if moved or sidebar:
    open(path, "w", encoding="utf-8").write(text)
print(moved, sidebar)'

tst_installed() {
  [ -f "$PROFILE/extensions.json" ] && grep -q "\"id\":\"$TST_ID\"" "$PROFILE/extensions.json"
}

has_tty() {
  [ -t 1 ] && (exec < /dev/tty) 2>/dev/null
}

open_in_firefox() { # open a URL in Firefox (starts it if needed)
  if [ "$(uname -s)" = "Darwin" ]; then
    open -a Firefox "$1"
  elif command -v firefox >/dev/null 2>&1; then
    (firefox "$1" >/dev/null 2>&1 &)
  elif command -v flatpak >/dev/null 2>&1 && flatpak info org.mozilla.firefox >/dev/null 2>&1; then
    (flatpak run org.mozilla.firefox "$1" >/dev/null 2>&1 &)
  else
    return 1
  fi
}

# Install Tree Style Tab from addons.mozilla.org. Firefox only installs
# extensions after the user confirms, so open the add-on's download link:
# Firefox shows its "Add Tree Style Tab?" prompt, and we wait for the
# extension to appear in the profile. Set FFSTYLE_NO_TST=1 to skip.
TST_XPI_URL="https://addons.mozilla.org/firefox/downloads/latest/tree-style-tab/latest.xpi"
ensure_tst() {
  local ans i
  tst_installed && return 0
  [ "${FFSTYLE_NO_TST:-}" = "1" ] && return 0
  if ! has_tty; then
    say "Tree Style Tab: not installed; run the installer in a terminal to add it."
    return 0
  fi
  printf '    Install the Tree Style Tab extension for the tab sidebar? [Y/n] '
  read -r ans < /dev/tty || ans="n"
  case "$ans" in
    [nN]*) say "Tree Style Tab: skipped."; return 0 ;;
  esac
  if ! open_in_firefox "$TST_XPI_URL"; then
    warn "Tree Style Tab: could not start Firefox; install it from addons.mozilla.org."
    return 0
  fi
  say "Firefox asks to add Tree Style Tab: click Add there. Waiting (up to 3 minutes)..."
  for i in $(seq 1 180); do
    if tst_installed; then
      say "Tree Style Tab: installed."
      return 0
    fi
    sleep 1
  done
  warn "Tree Style Tab: not installed (timed out). Run this again to retry."
}

update_prefs() {
  local prefs="$PROFILE/prefs.js" result ans i panel="" moved sidebar
  if [ ! -f "$prefs" ]; then
    say "Firefox settings: no prefs.js yet - run this again after using Firefox a bit."
    return 0
  fi
  if tst_installed; then panel="$TST_PANEL"; fi
  if firefox_running; then
    if has_tty; then
      warn "To arrange toolbar buttons and open the tab sidebar, Firefox must be closed."
      printf '    Quit Firefox completely, then press Enter (or type s and Enter to skip): '
      read -r ans < /dev/tty || ans="s"
      [ "$ans" = "s" ] && { say "Firefox settings: skipped."; return 0; }
      for i in $(seq 1 20); do firefox_running || break; sleep 1; done
    fi
    if firefox_running; then
      warn "Firefox settings: skipped because Firefox is running. Close it and run this again."
      return 0
    fi
  fi
  cp "$prefs" "$prefs.bak-firefox-style"
  if [ "$(uname -s)" = "Darwin" ]; then
    printf '%s\n' "$PREFS_JS" > "$TMP/prefs-update.js"
    result="$(osascript -l JavaScript "$TMP/prefs-update.js" "$prefs" "$panel" 2>/dev/null || echo err)"
  elif command -v python3 >/dev/null 2>&1; then
    result="$(python3 -c "$PREFS_PY" "$prefs" "$panel" 2>/dev/null || echo err)"
  else
    warn "Firefox settings: skipped (needs python3)."
    return 0
  fi
  case "$result" in
    [0-9]*" "[01]) ;;
    *) cp "$prefs.bak-firefox-style" "$prefs"
       warn "Firefox settings: could not update prefs.js; left unchanged."
       return 0 ;;
  esac
  moved="${result%% *}"; sidebar="${result##* }"
  if [ "$moved" -gt 0 ]; then
    say "Toolbar layout: moved $moved button(s) to the right corner."
  else
    say "Toolbar layout: already fine."
  fi
  if [ -z "$panel" ]; then
    say "Tab sidebar: Tree Style Tab is not installed, skipped."
  elif [ "$sidebar" = "1" ]; then
    say "Tab sidebar: Tree Style Tab will open in the sidebar."
    if grep -q '^user_pref("browser.startup.page", 3);' "$prefs"; then
      warn "Firefox restores your previous session, which keeps the sidebar as it was."
      warn "If it does not appear, open it once: View > Sidebar > Tree Style Tab."
    fi
  else
    say "Tab sidebar: already set."
  fi
  [ "$moved" -gt 0 ] || [ "$sidebar" = "1" ] && say "Previous prefs.js saved as prefs.js.bak-firefox-style."
  return 0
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

  ensure_tst
  update_prefs
fi

if firefox_running; then
  warn "Firefox is running. Quit it completely and start it again to apply the changes."
else
  say "Done. Start Firefox to see the result."
fi

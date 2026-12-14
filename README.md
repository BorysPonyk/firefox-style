# Firefox Style

A compact Firefox interface:

- **a single top row**: navigation, a fixed-width address bar, tabs, and
  the extensions, menu and window buttons on the right;
- **an auto-hiding sidebar** on the left: it hides as a thin strip at the
  window edge and slides out over the page on hover (bookmark tree —
  `Ctrl+B` / `Cmd+B`);
- compact UI density.

Tested on Firefox 161 (Windows). Includes separate rules for macOS
(window controls on the left).

## One-command install

Firefox must be installed. If it has never been started, the installer
creates a profile first.

**macOS / Linux** (Terminal):

```bash
curl -fsSL https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.sh | bash
```

**Windows** (PowerShell):

```powershell
irm https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.ps1 | iex
```

After installing, quit Firefox completely and start it again (on a Mac,
`Cmd+Q`).

Running the same command again updates the style to the latest version.

## Uninstall

**macOS / Linux:**

```bash
curl -fsSL https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.sh | bash -s -- --uninstall
```

**Windows:**

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.ps1))) -Uninstall
```

## What the installer does

1. Finds the profile Firefox uses by default (`profiles.ini`). On Linux it
   also looks in Snap, Flatpak and `~/.config/mozilla/firefox`.
2. Copies `chrome/userChrome.css` into the profile. If the profile already
   had a different `userChrome.css`, it is saved as
   `userChrome.css.bak-<date>` and restored on uninstall.
3. Adds a block of settings to the profile's `user.js` between the markers
   `// >>> firefox-style >>>` and `// <<< firefox-style <<<`. The rest of
   `user.js` is left untouched.
4. Moves the toolbar buttons that sit after the address bar (downloads,
   account, extension buttons and so on) to the end of the tab strip, so
   they end up in the right corner. Firefox stores this layout in
   `prefs.js`, which can only be changed while Firefox is closed: if it is
   running, the installer asks you to quit it first (or skip this step).
   The previous `prefs.js` is saved as `prefs.js.bak-firefox-style`. On a
   brand-new profile Firefox has not saved a layout yet; run the installer
   again after using Firefox for a while. Uninstalling does not move the
   buttons back.
5. Offers to install the
   [Tree Style Tab](https://addons.mozilla.org/firefox/addon/tree-style-tab/)
   extension if it is missing. Firefox never installs an extension
   silently, so the installer opens the add-on in Firefox and waits up to
   3 minutes for you to click **Add**. Set `FFSTYLE_NO_TST=1` to skip
   this question.
6. If Tree Style Tab is installed, sets the sidebar to open its tab tree, so the
   auto-hiding sidebar shows your tabs. This is saved in the same
   `prefs.js`. Firefox applies it when it starts without restoring the
   previous session; if you have "Open previous windows and tabs" turned
   on and the sidebar does not appear, open it once via
   View → Sidebar → Tree Style Tab.

To switch the sidebar between panels: `Ctrl+B` / `Cmd+B` for bookmarks,
`Ctrl+H` / `Cmd+Shift+H` for history, View → Sidebar → Tree Style Tab for
tabs. Do not turn on Firefox's own vertical tabs: the style expects tabs
at the top.

Bookmarks and extensions are best moved with Firefox Sync (a Mozilla
account). Sync does not carry the style itself, which is what this
repository is for.

## Customization

Sizes are set by variables at the top of
[`chrome/userChrome.css`](chrome/userChrome.css):

| Variable | What it changes |
|---|---|
| `--ob-nav-width` | address bar width |
| `--ob-sb-width` | width of the expanded sidebar |
| `--ob-sb-trigger` | width of the hover strip at the window edge |
| `--ob-sb-open-delay` / `--ob-sb-close-delay` | sidebar open and close delays |
| `--ob-winctl-width` | width of the window controls (if Menu and Extensions are misaligned) |

## Files

| File | Purpose |
|---|---|
| `chrome/userChrome.css` | the style itself |
| `user.js` | enables `userChrome.css` support and compact mode |
| `install.sh` | installer for macOS and Linux |
| `install.ps1` | installer for Windows |

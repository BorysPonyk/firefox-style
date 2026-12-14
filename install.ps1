# Firefox style installer for Windows.
#
#   Install:    irm https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.ps1 | iex
#   Uninstall:  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/BorysPonyk/firefox-style/main/install.ps1))) -Uninstall
#
# Also works from a cloned repo:  .\install.ps1 [-Uninstall]
# Works in Windows PowerShell 5.1 and PowerShell 7.

& {
    $ErrorActionPreference = 'Stop'
    $Uninstall = ($args -contains '-Uninstall') -or ($env:FFSTYLE_UNINSTALL -eq '1')

    $Repo = 'BorysPonyk/firefox-style'
    $Branch = 'main'
    # Set by Resolve-Base. FFSTYLE_RAW overrides the download location.
    $RawBase = $env:FFSTYLE_RAW
    $MarkBegin = '// >>> firefox-style >>>'
    $MarkEnd = '// <<< firefox-style <<<'
    $Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

    function Say($m)  { Write-Host "==> $m" -ForegroundColor Cyan }
    function Warn($m) { Write-Host "!!  $m" -ForegroundColor Yellow }
    function Fail($m) { Write-Host "Error: $m" -ForegroundColor Red; throw $m }

    # ---------- where Firefox keeps its profiles ----------
    function Get-FirefoxRoots {
        $roots = @(Join-Path $env:APPDATA 'Mozilla\Firefox')
        # Microsoft Store version of Firefox
        $pkgs = Join-Path $env:LOCALAPPDATA 'Packages'
        if (Test-Path $pkgs) {
            Get-ChildItem $pkgs -Directory -Filter 'Mozilla.Firefox*' -ErrorAction SilentlyContinue | ForEach-Object {
                $roots += Join-Path $_.FullName 'LocalCache\Roaming\Mozilla\Firefox'
            }
        }
        $roots
    }

    function Find-Root {
        foreach ($r in Get-FirefoxRoots) { if (Test-Path (Join-Path $r 'profiles.ini')) { return $r } }
        $null
    }

    # Profile Firefox actually uses: [Install...] Default=, else [Profile] with Default=1, else the first one.
    function Get-DefaultProfile($root) {
        $sec = ''; $inst = $null; $def = $null; $first = $null; $paths = @{}
        foreach ($line in Get-Content (Join-Path $root 'profiles.ini')) {
            $line = $line.Trim()
            if ($line -match '^\[(.+)\]$') { $sec = $Matches[1]; continue }
            if ($line -notmatch '^([^=]+)=(.*)$') { continue }
            $k = $Matches[1]; $v = $Matches[2]
            if ($sec -like 'Install*' -and $k -eq 'Default' -and -not $inst) { $inst = $v }
            if ($sec -like 'Profile*') {
                if ($k -eq 'Path') { $paths[$sec] = $v; if (-not $first) { $first = $sec } }
                if ($k -eq 'Default' -and $v -eq '1') { $def = $sec }
            }
        }
        $rel = if ($inst) { $inst } elseif ($def) { $paths[$def] } elseif ($first) { $paths[$first] } else { $null }
        if (-not $rel) { return $null }
        $rel = $rel -replace '/', '\'
        if ([IO.Path]::IsPathRooted($rel)) { $rel } else { Join-Path $root $rel }
    }

    function Find-FirefoxExe {
        $candidates = @(
            (Join-Path $env:ProgramFiles 'Mozilla Firefox\firefox.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Mozilla Firefox\firefox.exe'),
            (Join-Path $env:LOCALAPPDATA 'Mozilla Firefox\firefox.exe')
        )
        foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
        $reg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\firefox.exe' -ErrorAction SilentlyContinue
        if ($reg -and $reg.'(default)' -and (Test-Path $reg.'(default)')) { return $reg.'(default)' }
        $null
    }

    # Start Firefox once in the background so it creates its first profile.
    function New-FirstProfile {
        $exe = Find-FirefoxExe
        if (-not $exe) { Fail 'Firefox is not installed. Install it first, then run this command again.' }
        Say 'No Firefox profile yet - starting Firefox once in the background to create it...'
        $proc = Start-Process -FilePath $exe -ArgumentList '--headless', 'about:blank' -PassThru
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Seconds 1
            $r = Find-Root
            if ($r -and (Get-DefaultProfile $r)) { break }
        }
        Start-Sleep -Seconds 2
        try { Stop-Process -Id $proc.Id -Force -ErrorAction Stop } catch {}
    }

    # ---------- source files: local clone or GitHub ----------
    $ScriptDir = $null
    if ($PSCommandPath) { $ScriptDir = Split-Path -Parent $PSCommandPath }

    # raw.githubusercontent.com caches files per branch for several minutes,
    # so a fresh install could get an old version. Download from the latest
    # commit SHA instead: URLs pinned to a commit are never stale.
    function Resolve-Base {
        if ($RawBase) { return $RawBase }
        try {
            $sha = (Invoke-WebRequest -Uri "https://api.github.com/repos/$Repo/commits/$Branch" `
                -Headers @{ Accept = 'application/vnd.github.sha' } -UseBasicParsing).Content
            if ($sha -is [byte[]]) { $sha = [Text.Encoding]::ASCII.GetString($sha) }
            $sha = "$sha".Trim()
        } catch { $sha = '' }
        if ($sha -match '^[0-9a-f]{40}$') {
            Say "Version: $($sha.Substring(0, 7))"
            return "https://raw.githubusercontent.com/$Repo/$sha"
        }
        Warn 'Could not look up the latest commit; files may be up to a few minutes old.'
        "https://raw.githubusercontent.com/$Repo/$Branch"
    }

    function Get-RepoFile($relPath, $dest) {
        if ($ScriptDir) {
            $local = Join-Path $ScriptDir ($relPath -replace '/', '\')
            if (Test-Path $local) { Copy-Item $local $dest -Force; return }
        }
        try {
            Invoke-WebRequest -Uri "$RawBase/$relPath" -OutFile $dest -UseBasicParsing
        } catch {
            Fail "Could not download $relPath ($($_.Exception.Message))"
        }
    }

    # ---------- Firefox settings in prefs.js ----------
    # Two settings live in prefs.js, which can only be edited while Firefox
    # is closed:
    # 1. Toolbar layout (browser.uiCustomization.state). The style puts the
    #    tab strip right after the address bar, so buttons that sit after the
    #    address bar move to the end of the tab strip (into the right corner).
    #    'unified-extensions-button' cannot leave the nav bar; the style
    #    positions it itself.
    # 2. Sidebar (sidebar.backupState): open the Tree Style Tab panel, if that
    #    extension is installed, so the auto-hiding sidebar shows the tab
    #    tree. Firefox uses this when it starts without restoring a session.
    $TstId = 'treestyletab@piro.sakura.ne.jp'
    $TstPanel = 'treestyletab_piro_sakura_ne_jp-sidebar-action'

    function Test-FirefoxRunning {
        if ($env:FFSTYLE_ASSUME_CLOSED -eq '1') { return $false }  # used by tests
        [bool](Get-Process firefox -ErrorAction SilentlyContinue)
    }

    function Get-PrefRegex($name) {
        '(?m)^user_pref\("' + [regex]::Escape($name) + '", "((?:[^"\\]|\\.)*)"\);(\r?)$'
    }

    function Read-JsonPref($text, $name) {
        $m = [regex]::Match($text, (Get-PrefRegex $name))
        if (-not $m.Success) { return $null }
        try { ConvertFrom-Json (ConvertFrom-Json ('"' + $m.Groups[1].Value + '"')) } catch { $null }
    }

    function Write-JsonPref($text, $name, $obj) {
        $json = $obj | ConvertTo-Json -Compress -Depth 20
        $line = 'user_pref("' + $name + '", ' + ($json | ConvertTo-Json -Compress) + ');'
        $m = [regex]::Match($text, (Get-PrefRegex $name))
        if ($m.Success) {
            return $text.Substring(0, $m.Index) + $line + $m.Groups[2].Value + $text.Substring($m.Index + $m.Length)
        }
        $text.TrimEnd("`r", "`n") + "`n" + $line + "`n"
    }

    function Test-TstInstalled($profileDir) {
        $extJson = Join-Path $profileDir 'extensions.json'
        (Test-Path $extJson) -and ([IO.File]::ReadAllText($extJson).Contains('"id":"' + $TstId + '"'))
    }

    # Install Tree Style Tab from addons.mozilla.org. Firefox only installs
    # extensions after the user confirms, so open the add-on's download link:
    # Firefox shows its "Add Tree Style Tab?" prompt, and we wait for the
    # extension to appear in the profile. Set FFSTYLE_NO_TST=1 to skip.
    $TstXpiUrl = 'https://addons.mozilla.org/firefox/downloads/latest/tree-style-tab/latest.xpi'
    function Install-Tst($profileDir) {
        if (Test-TstInstalled $profileDir) { return }
        if ($env:FFSTYLE_NO_TST -eq '1') { return }
        if ([Console]::IsInputRedirected) {
            Say 'Tree Style Tab: not installed; run the installer in a terminal to add it.'
            return
        }
        $ans = Read-Host '    Install the Tree Style Tab extension for the tab sidebar? [Y/n]'
        if ($ans -match '^[nN]') { Say 'Tree Style Tab: skipped.'; return }
        $exe = Find-FirefoxExe
        if (-not $exe) {
            Warn 'Tree Style Tab: could not find firefox.exe; install it from addons.mozilla.org.'
            return
        }
        Start-Process -FilePath $exe -ArgumentList $TstXpiUrl
        Say 'Firefox asks to add Tree Style Tab: click Add there. Waiting (up to 3 minutes)...'
        for ($i = 0; $i -lt 180; $i++) {
            if (Test-TstInstalled $profileDir) { Say 'Tree Style Tab: installed.'; return }
            Start-Sleep -Seconds 1
        }
        Warn 'Tree Style Tab: not installed (timed out). Run this again to retry.'
    }

    function Update-FirefoxPrefs($profileDir) {
        $prefs = Join-Path $profileDir 'prefs.js'
        if (-not (Test-Path $prefs)) {
            Say 'Firefox settings: no prefs.js yet - run this again after using Firefox a bit.'
            return
        }
        $panel = $null
        if (Test-TstInstalled $profileDir) { $panel = $TstPanel }

        if (Test-FirefoxRunning) {
            Warn 'To arrange toolbar buttons and open the tab sidebar, Firefox must be closed.'
            $ans = Read-Host '    Close Firefox completely, then press Enter (or type s and Enter to skip)'
            if ($ans -eq 's') { Say 'Firefox settings: skipped.'; return }
            for ($i = 0; $i -lt 20 -and (Test-FirefoxRunning); $i++) { Start-Sleep -Seconds 1 }
            if (Test-FirefoxRunning) {
                Warn 'Firefox settings: skipped because Firefox is running. Close it and run this again.'
                return
            }
        }

        try {
            $text = [IO.File]::ReadAllText($prefs)
            $moved = 0
            $state = Read-JsonPref $text 'browser.uiCustomization.state'
            if ($state -and $state.placements) {
                $nav = @($state.placements.'nav-bar')
                $tabs = @($state.placements.TabsToolbar)
                $i = [array]::IndexOf($nav, 'urlbar-container')
                if ($i -ge 0) {
                    $move = @($nav | Select-Object -Skip ($i + 1) | Where-Object {
                        $_ -ne 'unified-extensions-button' -and -not $_.StartsWith('customizableui-special-')
                    })
                    if ($move.Count -gt 0) {
                        $state.placements.'nav-bar' = @($nav | Where-Object { $move -notcontains $_ })
                        $state.placements.TabsToolbar = @($tabs + @($move | Where-Object { $tabs -notcontains $_ }))
                        $text = Write-JsonPref $text 'browser.uiCustomization.state' $state
                        $moved = $move.Count
                    }
                }
            }

            $sidebar = $false
            if ($panel) {
                $st = Read-JsonPref $text 'sidebar.backupState'
                if (-not ($st -is [pscustomobject])) { $st = [pscustomobject]@{} }
                if (-not ($st.command -eq $panel -and $st.panelOpen -eq $true)) {
                    $st | Add-Member -NotePropertyName command -NotePropertyValue $panel -Force
                    $st | Add-Member -NotePropertyName panelOpen -NotePropertyValue $true -Force
                    $text = Write-JsonPref $text 'sidebar.backupState' $st
                    $sidebar = $true
                }
            }

            if ($moved -gt 0 -or $sidebar) {
                Copy-Item $prefs "$prefs.bak-firefox-style" -Force
                [IO.File]::WriteAllText($prefs, $text, $Utf8NoBom)
            }
            if ($moved -gt 0) { Say "Toolbar layout: moved $moved button(s) to the right corner." }
            else { Say 'Toolbar layout: already fine.' }
            if (-not $panel) { Say 'Tab sidebar: Tree Style Tab is not installed, skipped.' }
            elseif ($sidebar) {
                Say 'Tab sidebar: Tree Style Tab will open in the sidebar.'
                if ($text -match '(?m)^user_pref\("browser\.startup\.page", 3\);') {
                    Warn 'Firefox restores your previous session, which keeps the sidebar as it was.'
                    Warn 'If it does not appear, open it once: View > Sidebar > Tree Style Tab.'
                }
            }
            else { Say 'Tab sidebar: already set.' }
            if ($moved -gt 0 -or $sidebar) { Say 'Previous prefs.js saved as prefs.js.bak-firefox-style.' }
        } catch {
            Warn "Firefox settings: could not update prefs.js; left unchanged. ($($_.Exception.Message))"
        }
    }

    function Remove-Block($file) {
        if (-not (Test-Path $file)) { return }
        $out = New-Object System.Collections.Generic.List[string]
        $skip = $false
        foreach ($l in [IO.File]::ReadAllLines($file)) {
            if ($l -eq $MarkBegin) { $skip = $true; continue }
            if ($l -eq $MarkEnd) { $skip = $false; continue }
            if (-not $skip) { $out.Add($l) }
        }
        [IO.File]::WriteAllText($file, (($out -join "`n").TrimEnd() + "`n"), $Utf8NoBom)
        if ((Get-Item $file).Length -le 1) { [IO.File]::WriteAllText($file, '', $Utf8NoBom) }
    }

    # ---------- main ----------
    $root = Find-Root
    $profileDir = if ($root) { Get-DefaultProfile $root } else { $null }
    if (-not $profileDir) {
        if ($Uninstall) { Fail 'No Firefox profile found - nothing to uninstall.' }
        New-FirstProfile
        $root = Find-Root
        $profileDir = if ($root) { Get-DefaultProfile $root } else { $null }
    }
    if (-not $profileDir) { Fail 'Could not find a Firefox profile. Open Firefox once, close it, and run this again.' }
    if (-not (Test-Path $profileDir)) { Fail "Profile folder does not exist: $profileDir" }
    Say "Firefox profile: $profileDir"

    $chromeDir = Join-Path $profileDir 'chrome'
    $css = Join-Path $chromeDir 'userChrome.css'
    $userJs = Join-Path $profileDir 'user.js'

    if ($Uninstall) {
        if (Test-Path $css) {
            Remove-Item $css -Force
            Say 'Removed chrome\userChrome.css'
            $bak = Get-ChildItem $chromeDir -Filter 'userChrome.css.bak-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($bak) { Copy-Item $bak.FullName $css; Say "Restored your previous userChrome.css from $($bak.Name)" }
        }
        Remove-Block $userJs
        Say 'Removed style settings from user.js'
    } else {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('ffstyle-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        try {
            $haveLocal = $ScriptDir -and (Test-Path (Join-Path $ScriptDir 'chrome\userChrome.css'))
            if (-not $haveLocal) { $RawBase = Resolve-Base }
            Get-RepoFile 'chrome/userChrome.css' (Join-Path $tmp 'userChrome.css')
            Get-RepoFile 'user.js' (Join-Path $tmp 'user.js')

            New-Item -ItemType Directory -Force -Path $chromeDir | Out-Null
            if (Test-Path $css) {
                $old = [IO.File]::ReadAllText($css)
                $new = [IO.File]::ReadAllText((Join-Path $tmp 'userChrome.css'))
                if ($old -ne $new -and $old -notmatch 'firefox-style') {
                    $bakName = 'userChrome.css.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
                    Copy-Item $css (Join-Path $chromeDir $bakName)
                    Say "Backed up your existing userChrome.css to $bakName"
                }
            }
            Copy-Item (Join-Path $tmp 'userChrome.css') $css -Force
            Say 'Installed chrome\userChrome.css'

            Remove-Block $userJs
            $existing = if (Test-Path $userJs) { [IO.File]::ReadAllText($userJs) } else { '' }
            $prefs = ([IO.File]::ReadAllText((Join-Path $tmp 'user.js')) -replace "`r", '').TrimEnd()
            $sep = if ($existing.Trim()) { "`n" } else { '' }
            $text = $existing.TrimEnd() + $sep + "$MarkBegin`n$prefs`n$MarkEnd`n"
            if (-not $existing.Trim()) { $text = "$MarkBegin`n$prefs`n$MarkEnd`n" }
            [IO.File]::WriteAllText($userJs, $text, $Utf8NoBom)
            Say 'Updated user.js'

            Install-Tst $profileDir
            Update-FirefoxPrefs $profileDir
        } finally {
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    if (Get-Process firefox -ErrorAction SilentlyContinue) {
        Warn 'Firefox is running. Close it completely and start it again to apply the changes.'
    } else {
        Say 'Done. Start Firefox to see the result.'
    }
} @args

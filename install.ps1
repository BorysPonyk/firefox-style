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

    # ---------- toolbar layout ----------
    # The style puts the tab strip right after the address bar, so toolbar
    # buttons that sit after the address bar must move to the end of the tab
    # strip (into the right corner). Firefox keeps the layout in prefs.js
    # (browser.uiCustomization.state), which can only be edited while Firefox
    # is closed. 'unified-extensions-button' cannot leave the nav bar; the
    # style positions it itself.
    function Test-FirefoxRunning {
        if ($env:FFSTYLE_ASSUME_CLOSED -eq '1') { return $false }  # used by tests
        [bool](Get-Process firefox -ErrorAction SilentlyContinue)
    }

    function Move-ToolbarButtons($profileDir) {
        $prefs = Join-Path $profileDir 'prefs.js'
        $rx = '(?m)^user_pref\("browser\.uiCustomization\.state", "((?:[^"\\]|\\.)*)"\);\r?$'
        $text = if (Test-Path $prefs) { [IO.File]::ReadAllText($prefs) } else { '' }
        $m = [regex]::Match($text, $rx)
        if (-not $m.Success) {
            Say 'Toolbar layout: Firefox has not saved one yet - run this again after using Firefox a bit.'
            return
        }
        if (Test-FirefoxRunning) {
            Warn 'To move toolbar buttons to the right corner, Firefox must be closed.'
            $ans = Read-Host '    Close Firefox completely, then press Enter (or type s and Enter to skip)'
            if ($ans -eq 's') { Say 'Toolbar layout: skipped.'; return }
            for ($i = 0; $i -lt 20 -and (Test-FirefoxRunning); $i++) { Start-Sleep -Seconds 1 }
            if (Test-FirefoxRunning) {
                Warn 'Toolbar layout: skipped because Firefox is running. Close it and run this again to move the buttons.'
                return
            }
            # Firefox rewrote prefs.js on exit: read it again.
            $text = [IO.File]::ReadAllText($prefs)
            $m = [regex]::Match($text, $rx)
            if (-not $m.Success) { return }
        }
        try {
            $stateJson = ConvertFrom-Json ('"' + $m.Groups[1].Value + '"')
            $state = ConvertFrom-Json $stateJson
            $nav = @($state.placements.'nav-bar')
            $tabs = @($state.placements.TabsToolbar)
            $i = [array]::IndexOf($nav, 'urlbar-container')
            if ($i -lt 0) { Say 'Toolbar layout: already fine.'; return }
            $move = @($nav | Select-Object -Skip ($i + 1) | Where-Object {
                $_ -ne 'unified-extensions-button' -and -not $_.StartsWith('customizableui-special-')
            })
            if ($move.Count -eq 0) { Say 'Toolbar layout: already fine.'; return }
            $state.placements.'nav-bar' = @($nav | Where-Object { $move -notcontains $_ })
            $state.placements.TabsToolbar = @($tabs + @($move | Where-Object { $tabs -notcontains $_ }))
            $newJson = $state | ConvertTo-Json -Compress -Depth 20
            $value = $newJson | ConvertTo-Json -Compress
            $line = 'user_pref("browser.uiCustomization.state", ' + $value + ');'
            Copy-Item $prefs "$prefs.bak-firefox-style" -Force
            $eol = if ($m.Value.EndsWith("`r")) { "`r" } else { '' }
            $newText = $text.Substring(0, $m.Index) + $line + $eol + $text.Substring($m.Index + $m.Length)
            [IO.File]::WriteAllText($prefs, $newText, $Utf8NoBom)
            Say "Toolbar layout: moved $($move.Count) button(s) to the right corner (backup: prefs.js.bak-firefox-style)."
        } catch {
            Warn "Toolbar layout: could not update it; left unchanged. ($($_.Exception.Message))"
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

            Move-ToolbarButtons $profileDir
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

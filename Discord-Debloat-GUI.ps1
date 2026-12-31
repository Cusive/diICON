#Requires -Version 5.1
<#
    Discord Debloater by Xaros  -  GUI version  (version number: see $version below, or the window)

    Run it (right-click > Run with PowerShell). It reopens itself without a console window and a window
    opens with these buttons:
      Install      Copies itself to C:\Program Files (x86)\Discord Debloater and replaces Discord's
                   desktop shortcut with one that debloats first, then opens Discord.
      Debloat now  One-time cleanup. Run it again after every Discord update.
      Preview      Shows what Debloat now would delete and how much space that frees, without deleting anything.
      Undo         Puts the last debloat's languages and modules back (kept in a backup until Discord has
                   started fine).
      Remove       Takes it all out again: shortcuts, performance fix, the settings it changed and the
                   Program Files folder. Discord itself stays.
      Copy diagnostics   Copies version, Windows and Discord info for support (your user and PC name are hidden).
    Settings (pick Classic or Phoenix to see the ones that belong to it):
      Debloat in the background at sign-in: a quiet check at sign-in that debloats a freshly
        updated Discord while it is closed. It never starts or installs Discord and never touches the taskbar.
      Switch off Discord Clips and the crash reporter (Phoenix): those two helper programs are
        renamed so they never start. Done again on every debloat, because a Phoenix update brings them back.
      Performance fix (Classic): adds version.dll + config.ini by k3rnelpan1c5750. They are downloaded once and
        put into Discord's newest app-* folder on every debloat, so they survive updates.

    The desktop shortcut runs this script with -Launch: no window except a small progress bar.
    Log: %TEMP%\Discord-Debloater.log
#>
param(
    [switch]$Launch,    # used by the desktop shortcut
    [switch]$Install,   # used for the administrator copy that does the install
    [switch]$RemoveFiles, # used for the administrator copy that deletes the Program Files folder (Remove)
    [switch]$Hidden,    # internal: this copy was already reopened without a console window
    [switch]$Notice,    # internal: only shows one message window (the update note), then closes
    [switch]$Background,# internal: the quiet check at sign-in (see Set-AutoDebloat), no window at all
    [string]$NoticeFile # internal: the text file that says what the message window shows
)

$script:gui = $true

# Hides the console window this script was started in, so only the real windows show.
# Only when started with -File / -Command (double click, shortcut, Run with PowerShell),
# never when the script was typed into a PowerShell window you are using.
function Hide-Console {
    if ([Environment]::CommandLine -notmatch '(?i)\s-(file|command|f|c)\s') { return }
    try {
        if (-not ("Xaros.Con" -as [type])) {
            Add-Type -Namespace Xaros -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);'
        }
        $h = [Xaros.Con]::GetConsoleWindow()
        if ($h -ne [IntPtr]::Zero) { [void][Xaros.Con]::ShowWindow($h, 0) }
    } catch {}
}

# conhost.exe --headless runs a console program with no window at all, not even when Windows Terminal is the
# default terminal (there -WindowStyle Hidden and a hidden wscript window can still leave a console on screen).
# A Windows without it just starts PowerShell the plain way.
$conhostExe = Join-Path $env:WINDIR "System32\conhost.exe"
$hostPrefix = if (Test-Path $conhostExe) { "conhost.exe --headless " } else { "" }

# Every copy of this script (shortcut, window, administrator copy) also hides its own console, as a second safety net.
if ($Launch -or $Hidden -or $Install -or $RemoveFiles -or $Notice -or $Background) { Hide-Console }

# Started by hand: reopen without any console window (wscript never shows one) and close this copy
# straight away, so the console is only on screen for a moment.
if (-not $Launch -and -not $Install -and -not $RemoveFiles -and -not $Hidden -and -not $Notice -and -not $Background -and $PSCommandPath) {
    $wscript = Join-Path $env:WINDIR "System32\wscript.exe"
    if (Test-Path $wscript) {
        $ps = $PSCommandPath.Replace('\', '/').Replace("'", "\'")
        $js = 'new ActiveXObject("WScript.Shell").Run(''' + $hostPrefix + 'powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $ps + '" -Hidden'', 0, false);'
        $jsFile = Join-Path $env:TEMP "Discord-Debloater-start.js"
        Set-Content -LiteralPath $jsFile -Value $js -Encoding Unicode
        Start-Process -FilePath $wscript -ArgumentList "//E:JScript //Nologo `"$jsFile`""
        exit
    }
}

# ---------------- Config ----------------
$discordRoot    = Join-Path $env:LOCALAPPDATA "Discord"
$updaterExe     = Join-Path $discordRoot "Update.exe"
$roamingAppData = Join-Path $env:APPDATA "discord"        # settings.json lives here
$enableHWAccel  = $true                                    # $false = hardware acceleration off
$keepLocale     = "en-US.pak"
# Modules to keep, by name without the version number: "discord_voice" also keeps "discord_voice-1", "-2", ...
$keepModules    = @(
    "discord_desktop_core",
    "discord_krisp",
    "discord_modules",
    "discord_utils",
    "discord_voice"
)
# Discord's own link for the newest 64-bit installer (always the current version), tried twice.
# Do not add discord.com/api/download?platform=win or arch=x86 as a spare: those give an old 32-bit version (1.0.9059)
# that crashes on start. No Discord and a clear message is better than that one.
$discordDownloadUrl = "https://discord.com/api/downloads/distributions/app/installers/latest?channel=stable&platform=win&arch=x64"
$discordDownloads   = @($discordDownloadUrl, $discordDownloadUrl)
$iconUrl        = "https://raw.githubusercontent.com/Cusive/diICON/refs/heads/main/app.ico"
$shortcutName   = "Discord"
$lockShortcut   = $true   # make our desktop shortcut read-only, so Discord's updater cannot replace it with its own
$installDir     = Join-Path ${env:ProgramFiles(x86)} "Discord Debloater"
$target         = Join-Path $installDir "Discord-Debloat.ps1"
$iconFile       = Join-Path $installDir "Discord.ico"
$launcher       = Join-Path $installDir "Launch.js"

# Optional performance fix by k3rnelpan1c5750. The two files are downloaded once from here and kept in $fixDir
# (per user, no admin rights needed). The DLL is checked against the SHA-256 below before it is ever used:
# if you upload a different version.dll, put its hash here (Get-FileHash version.dll), or "" to skip the check.
$fixDir           = Join-Path $env:LOCALAPPDATA "Discord Debloater\fix"
$perfFixDllUrl    = "https://raw.githubusercontent.com/Cusive/diICON/refs/heads/main/version.dll"
$perfFixIniUrl    = "https://raw.githubusercontent.com/Cusive/diICON/refs/heads/main/config.ini"
$perfFixDllSha256 = "394153206E3815BA38EEF9A416FD424AD643F5C090CE04B135960EF209CE9E1E"
$optionsFile    = Join-Path $env:APPDATA "Discord Debloater\options.json"
# Update notice: a tiny text file. Line 1 = newest version number (like 1.3.1), line 2 (optional) = the page
# where people download it (must start with https://github.com/, https://raw.githubusercontent.com/ or
# https://discord.com/). The window only shows a note when it is newer than this script. Nothing is downloaded or run.
$updateUrl      = "https://raw.githubusercontent.com/Cusive/diICON/refs/heads/main/version.txt"
$appTitle       = "Discord Debloater by Xaros"
$version        = "1.6.6"   # shown in the window, the banner and the log (bump it on every release)
$quietSeconds   = 20      # no file changes in the Discord folder for this long = idle
$maxWaitSeconds = 300     # give up waiting for an update after this long
$totalSteps     = 6
# ----------------------------------------

$script:ui     = $null                      # the window that shows progress (if any)
$script:useUi  = (($Launch -or $script:gui) -and -not $Background)  # progress window instead of console output
$script:status = $null                      # result of Invoke-Debloat
$script:err    = ""
$script:freed  = [long]0
$script:lastWrite    = $null   # newest file change in Discord's folder (for the countdown)
$script:cornerWindow = $false  # show the small progress window in the bottom-right corner
$script:mainForm     = $null   # the GUI main window (GUI version only)
$script:perfApplied   = $false  # the performance fix was put into Discord's folder during this run
$script:perfAppPath   = $null
$script:syncBoxes     = $false  # the ticks are being set by the script, so their click code must not run
$script:downloadedFrom = ""     # where the last download really came from
$script:closedDiscord = $false  # this run closed Discord, so it has to open it again
$script:updateLink    = $null
$script:updateTask    = $null   # the running update check (background download of version.txt)
$script:updateDone    = $false  # its answer has been read
$script:updateLatest  = $null   # the newest version number, when it is newer than this one
$script:updatePopupShown = $false  # this run has already shown (or started) the update pop-up
$script:updCache      = $null   # last update note (text, colour, bold, hand), for a window created later
$script:lblUpdate     = $null   # the label that shows the update note (GUI window or the small window)

try { $Host.UI.RawUI.WindowTitle = $appTitle } catch {}

# Log file: %TEMP%\Discord-Debloater.log (kept small)
$log = Join-Path $env:TEMP "Discord-Debloater.log"
if ((Test-Path $log) -and ((Get-Item $log).Length -gt 1MB)) { Remove-Item $log -Force -ErrorAction SilentlyContinue }
try { Start-Transcript -Path $log -Append -Force | Out-Null } catch {}
Write-Host "$appTitle v$version"

# ---------------- Output ----------------
function Write-Step($n, $text) {
    if ($script:useUi) { Show-Progress ((($n - 1) * 100.0) / $totalSteps) "[$n/$totalSteps] $text" }
    Write-Host ""
    Write-Host "  [$n/$totalSteps] " -ForegroundColor Magenta -NoNewline
    Write-Host $text -ForegroundColor White
}
function Write-Ok($m)   { Write-Host "     + " -ForegroundColor Green  -NoNewline; Write-Host $m -ForegroundColor Gray }
function Write-Info($m) { Write-Host "     * " -ForegroundColor Cyan   -NoNewline; Write-Host $m -ForegroundColor Gray }
function Write-Warn($m) { Write-Host "     ! " -ForegroundColor Yellow -NoNewline; Write-Host $m -ForegroundColor Yellow }

function Get-FolderSize($path) {
    if (-not (Test-Path $path)) { return [long]0 }
    [long](Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
}
function Format-Size($bytes) {
    if ($bytes -ge 1GB) { "{0:N2} GB" -f ($bytes / 1GB) }
    elseif ($bytes -ge 1MB) { "{0:N1} MB" -f ($bytes / 1MB) }
    else { "{0:N0} KB" -f ($bytes / 1KB) }
}

# Message box that stays on top. Buttons: 0 = OK, 4 = Yes/No. Icon: 16 error, 32 question, 48 warning, 64 info.
# Returns 6 for Yes, 7 for No.
function Show-Message([string]$text, [int]$flags = 64) {
    $yesNo = (($flags -band 15) -eq 4)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $cBack  = [System.Drawing.Color]::FromArgb(30, 31, 34)
        $cBar   = [System.Drawing.Color]::FromArgb(43, 45, 49)
        $cGrey  = [System.Drawing.Color]::FromArgb(78, 80, 88)
        $cBlur  = [System.Drawing.Color]::FromArgb(88, 101, 242)

        $f = New-Object System.Windows.Forms.Form
        $f.Text            = $appTitle
        $f.FormBorderStyle = "FixedDialog"
        $f.MaximizeBox     = $false
        $f.MinimizeBox     = $false
        $f.StartPosition   = "CenterScreen"
        $f.TopMost         = $true
        $f.BackColor       = $cBack
        $ic = Get-AppIcon
        if ($ic) { $f.Icon = $ic }

        # the usual symbol for the kind of message (info, question, warning, error)
        $glyph = switch ($flags -band 0xF0) {
            16      { [System.Drawing.SystemIcons]::Error }
            32      { [System.Drawing.SystemIcons]::Question }
            48      { [System.Drawing.SystemIcons]::Warning }
            default { [System.Drawing.SystemIcons]::Information }
        }
        $pb = New-Object System.Windows.Forms.PictureBox
        $pb.Image    = $glyph.ToBitmap()
        $pb.SizeMode = "CenterImage"
        $pb.Size     = New-Object System.Drawing.Size(40, 40)
        $pb.Location = New-Object System.Drawing.Point(18, 20)

        $l = New-Object System.Windows.Forms.Label
        $l.Text      = $text
        $l.ForeColor = [System.Drawing.Color]::White
        $l.Font      = New-Object System.Drawing.Font("Segoe UI", 9.5)
        $l.AutoSize  = $false
        $l.Location  = New-Object System.Drawing.Point(70, 22)
        $pref = $l.GetPreferredSize((New-Object System.Drawing.Size(390, 0)))
        $l.Size      = New-Object System.Drawing.Size(390, [Math]::Max(36, $pref.Height))

        $barH = 54
        $f.ClientSize = New-Object System.Drawing.Size(480, ($l.Location.Y + $l.Height + 22 + $barH))

        $bar = New-Object System.Windows.Forms.Panel
        $bar.BackColor = $cBar
        $bar.Size      = New-Object System.Drawing.Size(480, $barH)
        $bar.Location  = New-Object System.Drawing.Point(0, ($f.ClientSize.Height - $barH))

        $mk = {
            param([string]$caption, $result, [int]$x, $color)
            $b = New-Object System.Windows.Forms.Button
            $b.Text         = $caption
            $b.DialogResult = $result
            $b.Size         = New-Object System.Drawing.Size(88, 30)
            $b.Location     = New-Object System.Drawing.Point($x, 12)
            $b.FlatStyle    = "Flat"
            $b.FlatAppearance.BorderSize = 0
            $b.BackColor    = $color
            $b.ForeColor    = [System.Drawing.Color]::White
            $b.Font         = New-Object System.Drawing.Font("Segoe UI", 9)
            $b
        }
        if ($yesNo) {
            $yes = & $mk "Yes" ([System.Windows.Forms.DialogResult]::Yes) 288 $cBlur
            $no  = & $mk "No"  ([System.Windows.Forms.DialogResult]::No)  384 $cGrey
            $bar.Controls.Add($yes); $bar.Controls.Add($no)
            if ($flags -band 256) { $f.AcceptButton = $no } else { $f.AcceptButton = $yes }
            $f.CancelButton = $no
        } else {
            $ok = & $mk "OK" ([System.Windows.Forms.DialogResult]::OK) 384 $cBlur
            $bar.Controls.Add($ok)
            $f.AcceptButton = $ok
            $f.CancelButton = $ok
        }
        $f.Controls.Add($pb); $f.Controls.Add($l); $f.Controls.Add($bar)

        # same safety net as the progress window: make sure it is really visible
        $f.Add_Shown({ Show-WindowNow $this; $this.Activate() })
        $res = $f.ShowDialog()
        $f.Dispose()
        if ($yesNo) { if ($res -eq [System.Windows.Forms.DialogResult]::Yes) { return 6 } else { return 7 } }
        return 1
    } catch {
        # the window could not be built: the plain Windows box still shows the message
        return (New-Object -ComObject WScript.Shell).Popup($text, 0, $appTitle, $flags + 4096)
    }
}

# A process started with a hidden window (like wscript Run(..., 0) does) gets its FIRST window hidden by
# Windows too, even our own progress bar and message boxes. Showing and closing a throwaway window first
# uses that up, so every later window is visible.
function Reset-FirstWindow {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        $d = New-Object System.Windows.Forms.Form
        $d.FormBorderStyle = "None"
        $d.ShowInTaskbar   = $false
        $d.Opacity         = 0
        $d.Size            = New-Object System.Drawing.Size(1, 1)
        $d.Show()
        $d.Close()
        $d.Dispose()
    } catch {}
}

function Initialize-Win32 {
    if (-not ("Xaros.Win" -as [type])) {
        Add-Type -Namespace Xaros -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow); [DllImport("user32.dll")] public static extern IntPtr LoadCursor(IntPtr hInstance, int lpCursorName);'
    }
}

# Second safety net: force one of our own windows to be visible
function Show-WindowNow($form) {
    try {
        Initialize-Win32
        [void][Xaros.Win]::ShowWindow($form.Handle, 5)   # 5 = SW_SHOW
    } catch {}
}

# The pointers Windows itself uses (your own pointer scheme), instead of .NET's old built-in ones.
# 32512 = arrow, 32649 = hand
function Get-SystemCursor([int]$id) {
    try {
        Initialize-Win32
        New-Object System.Windows.Forms.Cursor([Xaros.Win]::LoadCursor([IntPtr]::Zero, $id))
    } catch {
        [System.Windows.Forms.Cursors]::Default
    }
}

# ---------------- Window icon ----------------
# The icon for our windows and their taskbar button: the installed icon, otherwise a per-user copy
# that is downloaded once (so it also works before Install). No icon is not an error, windows just keep the default.
$appIconCache        = Join-Path $env:LOCALAPPDATA "Discord Debloater\app.ico"
$script:appIcon      = $null
$script:appIconTried = $false

function Test-IcoFile($path) {
    try { return ((([System.IO.File]::ReadAllBytes($path)[0..3]) -join ",") -eq "0,0,1,0") } catch { return $false }
}

function Get-AppIcon {
    if ($script:appIcon) { return $script:appIcon }
    if ($script:appIconTried) { return $null }
    $script:appIconTried = $true
    try {
        Add-Type -AssemblyName System.Drawing
        $src = $null
        foreach ($p in @($iconFile, $appIconCache)) {
            if ((Test-Path $p) -and (Test-IcoFile $p)) { $src = $p; break }
        }
        if (-not $src) {
            [Net.ServicePointManager]::SecurityProtocol =
                [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = "SilentlyContinue"
            New-Item -ItemType Directory -Path (Split-Path $appIconCache) -Force | Out-Null
            $tmp = Join-Path $env:TEMP "dd-app.ico"
            Invoke-WebRequest -Uri $iconUrl -OutFile $tmp -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
            if (-not (Test-IcoFile $tmp)) { throw "the link did not return a valid .ico file" }
            Copy-Item -LiteralPath $tmp -Destination $appIconCache -Force
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            $src = $appIconCache
        }
        $script:appIcon = New-Object System.Drawing.Icon($src)
    } catch {
        Write-Host "icon: not available ($($_.Exception.Message))"
    }
    $script:appIcon
}

# Gives this process its own taskbar identity, so its windows are not grouped under the PowerShell icon.
# Has to run before the first window opens.
function Set-AppIdentity {
    try {
        if (-not ("Xaros.Shell" -as [type])) {
            Add-Type -Namespace Xaros -Name Shell -MemberDefinition '[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string appID);'
        }
        [void][Xaros.Shell]::SetCurrentProcessExplicitAppUserModelID("Xaros.DiscordDebloater")
    } catch {}
}

# ---------------- Progress ----------------
# Console run: text bar. Shortcut / GUI run: a real progress bar in a window.
$script:spin = 0

function New-ProgressForm {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $f = New-Object System.Windows.Forms.Form
    $f.Text            = $appTitle
    $f.ClientSize      = New-Object System.Drawing.Size(420, 100)
    $f.FormBorderStyle = "FixedDialog"
    $f.ControlBox      = $false
    $f.TopMost         = $true
    $f.BackColor       = [System.Drawing.Color]::FromArgb(43, 45, 49)
    $ic = Get-AppIcon
    if ($ic) { $f.Icon = $ic }

    # version, small and grey in the top-right corner
    $v = New-Object System.Windows.Forms.Label
    $v.Text      = "v$version"
    $v.AutoSize  = $false
    $v.TextAlign = "TopRight"
    $v.ForeColor = [System.Drawing.Color]::FromArgb(148, 155, 164)
    $v.Font      = New-Object System.Drawing.Font("Segoe UI", 8)
    $v.Size      = New-Object System.Drawing.Size(80, 14)
    $v.Location  = New-Object System.Drawing.Point(325, 6)

    $l = New-Object System.Windows.Forms.Label
    $l.ForeColor = [System.Drawing.Color]::White
    $l.Location  = New-Object System.Drawing.Point(15, 22)
    $l.Size      = New-Object System.Drawing.Size(390, 24)

    $b = New-Object System.Windows.Forms.ProgressBar
    $b.Location = New-Object System.Drawing.Point(15, 52)
    $b.Size     = New-Object System.Drawing.Size(390, 22)
    $b.Minimum  = 0
    $b.Maximum  = 100

    # update note, small, bottom-left (filled in when the update check has an answer)
    $u = New-Object System.Windows.Forms.Label
    $u.AutoSize  = $true
    $u.Visible   = $false
    $u.ForeColor = [System.Drawing.Color]::FromArgb(148, 155, 164)
    $u.Font      = New-Object System.Drawing.Font("Segoe UI", 8)
    $u.Location  = New-Object System.Drawing.Point(15, 78)

    $f.Controls.Add($v)
    $f.Controls.Add($l)
    $f.Controls.Add($b)
    $f.Controls.Add($u)
    $script:lblUpdate = $u
    if ($script:updCache) { Set-UpdateLabel $script:updCache[0] $script:updCache[1] $script:updCache[2] $script:updCache[3] }
    if ($script:cornerWindow) {
        # bottom-right corner, so it never covers Discord's login screen
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $f.StartPosition = "Manual"
        $f.Location = New-Object System.Drawing.Point(($wa.Right - $f.Width - 16), ($wa.Bottom - $f.Height - 16))
    } else {
        $f.StartPosition = "CenterScreen"
    }
    $f.Show()
    Show-WindowNow $f
    [PSCustomObject]@{ Form = $f; Label = $l; Bar = $b }
}

# $pct = 0..100, or -1 for "busy, unknown length"
function Show-Progress([double]$pct, [string]$text) {
    if ($Launch -and $script:updateTask -and -not $script:updateDone) { Complete-UpdateCheck }   # note for the small window
    if ($script:useUi) {
        if (-not $script:ui) { $script:ui = New-ProgressForm }   # shortcut run: window appears on first use
        $script:ui.Label.Text = $text
        if ($pct -lt 0) {
            $script:ui.Bar.Style = "Marquee"
        } else {
            $script:ui.Bar.Style = "Continuous"
            $script:ui.Bar.Value = [Math]::Min(100, [int]$pct)
        }
        [System.Windows.Forms.Application]::DoEvents()
    } else {
        if ($pct -lt 0) {
            $frames = @("|", "/", "-", "\")
            $line = "     [{0}] {1}" -f $frames[$script:spin % 4], $text
            $script:spin++
        } else {
            $width  = 24
            $filled = [int]($width * [Math]::Min(100, $pct) / 100)
            $bar    = ("#" * $filled) + ("-" * ($width - $filled))
            $line   = "     [{0}] {1,3}%  {2}" -f $bar, [int]$pct, $text
        }
        Write-Host ("`r" + $line.PadRight(78)) -NoNewline -ForegroundColor Cyan
    }
}

# Seconds since this script started, from a timer that does not care about the Windows clock. Every wait uses this:
# with Get-Date a wait became hours long when the clock was changed (or synced) in the middle of it.
$script:uptime = [Diagnostics.Stopwatch]::StartNew()
function Get-Elapsed { $script:uptime.Elapsed.TotalSeconds }

# Like Start-Sleep, but keeps the progress window alive (animated bar, no "not responding")
function Start-SleepUi([double]$seconds) {
    if ($script:ui) {
        $end = (Get-Elapsed) + $seconds
        while ((Get-Elapsed) -lt $end) {
            if ($Launch -and $script:updateTask -and -not $script:updateDone) { Complete-UpdateCheck }
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 50
        }
    } else {
        Start-Sleep -Milliseconds ([int]($seconds * 1000))
    }
}

# Shortcut run: close the small progress window. Console run: finish the text bar line. GUI run: nothing.
function Close-Progress {
    if ($Launch) {
        if ($script:ui) {
            try { $script:ui.Form.Close(); $script:ui.Form.Dispose() } catch {}
            $script:ui = $null
            $script:lblUpdate = $null
        }
    } elseif (-not $script:useUi) {
        Write-Host ""
    }
}

# Streams a download so we can report progress
function Save-WithProgress($url, $outFile, [scriptblock]$onProgress) {
    $req = [System.Net.HttpWebRequest]::Create($url)
    $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    $req.AllowAutoRedirect = $true
    $resp = $req.GetResponse()
    $script:downloadedFrom = $resp.ResponseUri.AbsoluteUri
    Write-Host "       -> $($script:downloadedFrom)" -ForegroundColor DarkGray
    $total = $resp.ContentLength        # -1 when the server doesn't say
    $in  = $resp.GetResponseStream()
    $out = [System.IO.File]::Create($outFile)
    try {
        $buf  = New-Object byte[] 81920
        $done = [long]0
        $sw   = [Diagnostics.Stopwatch]::StartNew()
        $last = 0
        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $n)
            $done += $n
            if ($sw.ElapsedMilliseconds - $last -ge 100) {
                $speed = $done / [Math]::Max(0.001, $sw.Elapsed.TotalSeconds)
                & $onProgress $done $total $speed
                $last = $sw.ElapsedMilliseconds
            }
        }
        & $onProgress $done $total 0
    } finally {
        $out.Close(); $in.Close(); $resp.Close()
    }
}

# ---------------- Discord helpers ----------------
# Returns the newest app-* folder that has a Discord.exe. With -Complete it must also have ffmpeg.dll and
# resources\app.asar, which a finished install has (an install that is still unpacking does not).
function Find-ValidDiscordFolder([switch]$Complete) {
    Get-ChildItem -Path $discordRoot -Directory -Filter "app-*" -ErrorAction SilentlyContinue |
        ForEach-Object {
            $v   = $null
            $exe = Join-Path $_.FullName "Discord.exe"
            if ([version]::TryParse(($_.Name -replace '^app-', ''), [ref]$v) -and
                (Test-Path $exe) -and ((Get-Item $exe).Length -gt 0) -and
                (-not $Complete -or ((Test-Path (Join-Path $_.FullName "ffmpeg.dll")) -and
                                     (Test-Path (Join-Path $_.FullName "resources\app.asar"))))) {
                [PSCustomObject]@{ Dir = $_; Version = $v }
            }
        } |
        Sort-Object Version -Descending |
        Select-Object -First 1 -ExpandProperty Dir
}

# The newest finished app folder, or failing that any app folder with a Discord.exe
function Get-DiscordAppFolder {
    $app = Find-ValidDiscordFolder -Complete
    if (-not $app) { $app = Find-ValidDiscordFolder }
    $app
}

# Lenient on purpose: "not installed" makes the script wipe and reinstall Discord, so a small change in
# Discord's file layout must never look like "not installed".
function Test-DiscordInstalled {
    # Discord Phoenix lives in its own phoenix-* folder, next to the classic app or on its own (then there may be
    # no Update.exe at all). Either way Discord is installed, so this is checked first.
    if (Get-ChildItem -Path $discordRoot -Directory -Filter "phoenix-*" -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName "Discord.exe") } | Select-Object -First 1) { return $true }
    if (-not (Test-Path $updaterExe)) { return $false }
    [bool](Find-ValidDiscordFolder)
}

# Strict: used to know when the Discord installer is really done
function Test-DiscordInstallFinished {
    if (-not (Test-Path $updaterExe)) { return $false }
    [bool](Find-ValidDiscordFolder -Complete)
}

# Opens Discord through explorer.exe, which starts it as a normal app.
# Newer Discord has a launcher (Discord.exe next to Update.exe) that opens whichever client is chosen in Discord's
# settings: the classic app or Discord Phoenix. So the launcher is used when it is there; the classic app's own
# Discord.exe in the newest app-* folder is only the fallback (it always opens the classic app).
function Start-Discord {
    $launcherExe = Join-Path $discordRoot "Discord.exe"
    $app = Get-DiscordAppFolder
    if (Test-Path $launcherExe) {
        Start-Process -FilePath "explorer.exe" -ArgumentList "`"$launcherExe`""
    } elseif ($app) {
        Start-Process -FilePath "explorer.exe" -ArgumentList "`"$(Join-Path $app.FullName 'Discord.exe')`""
    } elseif (Test-Path $updaterExe) {
        Start-Process -FilePath $updaterExe -ArgumentList "--processStart", "Discord.exe"
    }
}

function Get-DiscordUpdater {
    Get-Process -Name "Update" -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and ($_.Path -ieq $updaterExe) }
}

# Seconds left until Discord's files count as "quiet" (never more than $quietSeconds, whatever the Windows clock does)
$script:quietUntil = 0.0   # on the Get-Elapsed timer
$script:quietKey   = ""    # the last written file and its date
function Get-QuietLeft {
    if (-not $script:lastWrite) { return 0 }
    [int][Math]::Max(0, [Math]::Ceiling($script:quietUntil - (Get-Elapsed)))
}

# $true for the title of Discord's update window ("Discord Updater"). Normal windows end in "- Discord", so a
# server or channel called "updates" is not mistaken for it.
function Test-UpdaterTitle([string]$title) {
    ($title -match 'updat') -and ($title -notmatch '-\s*Discord\s*$')
}

# The newest file change in Discord's folder. The "phoenix" folder is left out: Discord Phoenix keeps its own data
# there (accounts, clips, store) and writes to it all the time while it is open, which is not an update.
# Dates in the future (a wrong clock, odd installer dates) are ignored, they would look like "just now" forever.
function Get-NewestDiscordWrite {
    $limit = (Get-Date).AddSeconds(5)
    $files = @(Get-ChildItem -Path $discordRoot -File -Force -ErrorAction SilentlyContinue)
    foreach ($d in @(Get-ChildItem -Path $discordRoot -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "phoenix" })) {
        $files += @(Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force -ErrorAction SilentlyContinue)
    }
    $files | Where-Object { $_.LastWriteTime -le $limit } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

# While Discord is open it downloads new parts (on a new PC: Phoenix, over 100 MB) into download-*\incoming\.tmp...
# After the last byte it checks and unpacks the file, and nothing is written for a while. That pause is longer than
# $quietSeconds, so closing Discord there would throw the download away. A file left over from an interrupted download
# stays there, so only files from the last 3 minutes count, and only while Discord is running.
function Test-DiscordDownloading {
    if (-not (Get-Process -Name "Discord" -ErrorAction SilentlyContinue)) { return $false }
    $since = (Get-Date).AddMinutes(-3)
    foreach ($d in @(Get-ChildItem -Path $discordRoot -Directory -Filter "download-*" -ErrorAction SilentlyContinue)) {
        $new = Get-ChildItem -LiteralPath (Join-Path $d.FullName "incoming") -File -Force -ErrorAction SilentlyContinue |
            Where-Object { ($_.LastWriteTime -gt $since) -and ($_.LastWriteTime -le (Get-Date).AddMinutes(1)) } | Select-Object -First 1
        if ($new) { return $true }
    }
    return $false
}

# Returns a short reason if Discord looks like it is updating, otherwise $null.
# Discord's own "Downloading update" splash is NOT Update.exe, so three signals are used.
$script:lastBusyFile = ""
function Get-DiscordBusyReason {
    $script:lastWrite = $null
    if (Get-DiscordUpdater) { return "updater process running" }

    $win = Get-Process -Name "Discord" -ErrorAction SilentlyContinue |
        Where-Object { Test-UpdaterTitle $_.MainWindowTitle }
    if ($win) { return "updater window open" }

    if (Test-DiscordDownloading) { return "Discord is still downloading" }

    # The file dates are only compared with the clock once, when a newer file turns up. From then on the timer counts,
    # so changing the Windows clock can not make this longer or shorter.
    $newest = Get-NewestDiscordWrite
    if ($newest) {
        $key = "$($newest.FullName)|$($newest.LastWriteTimeUtc.Ticks)"
        if ($key -ne $script:quietKey) {
            $script:quietKey = $key
            $age = [Math]::Max(0.0, ((Get-Date) - $newest.LastWriteTime).TotalSeconds)
            if ($age -lt $quietSeconds) {
                $script:quietUntil = [Math]::Max($script:quietUntil, (Get-Elapsed) + $quietSeconds - $age)
                if ($newest.FullName -ne $script:lastBusyFile) {
                    $script:lastBusyFile = $newest.FullName
                    Write-Host "busy: last written file is $($newest.FullName)"
                }
            }
        }
    }
    if ((Get-Elapsed) -lt $script:quietUntil) {
        $script:lastWrite = Get-Date
        return "files are still being written"
    }
    return $null
}

# ---------------- Shortcuts ----------------
function Get-OurShortcutPath {
    Join-Path ([Environment]::GetFolderPath("Desktop")) "$shortcutName.lnk"
}

# Deletes Discord's own "Discord.lnk" on the desktop. Ours points into the install folder, so it is kept.
function Remove-OriginalDiscordShortcuts {
    $shell = New-Object -ComObject WScript.Shell
    $dirs = @([Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("CommonDesktopDirectory")) |
        Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique
    foreach ($d in $dirs) {
        $lnk = Join-Path $d "Discord.lnk"
        if (-not (Test-Path $lnk)) { continue }
        try {
            if ($shell.CreateShortcut($lnk).Arguments -notlike "*$installDir*") {
                Remove-Item -LiteralPath $lnk -Force -ErrorAction Stop
                Write-Ok "Removed Discord's own desktop shortcut"
            }
        } catch {
            Write-Warn "Could not remove $lnk ($($_.Exception.Message))"
        }
    }
}

# Tiny script that starts the debloater with NO window at all. (powershell -WindowStyle Hidden still
# shows a console when Windows Terminal is the default terminal, wscript never does.)
# It is JScript, not VBScript, because Windows is phasing VBScript out.
function Write-Launcher {
    $ps = $target.Replace('\', '/')   # forward slashes need no escaping inside the JScript string
    $js = 'new ActiveXObject("WScript.Shell").Run(''' + $hostPrefix + 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ps + '" -Launch'', 0, false);'
    Set-Content -LiteralPath $launcher -Value $js -Encoding Unicode
    Remove-Item -LiteralPath (Join-Path $installDir "Launch.vbs") -Force -ErrorAction SilentlyContinue   # old version
}

function New-OurShortcut {
    $lnkPath = Get-OurShortcutPath
    if (Test-Path $lnkPath) { Remove-Item -LiteralPath $lnkPath -Force }
    $wscript = Join-Path $env:WINDIR "System32\wscript.exe"
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkPath)
    if ((Test-Path $wscript) -and (Test-Path $launcher)) {
        $lnk.TargetPath = $wscript
        $lnk.Arguments  = "//E:JScript //Nologo `"$launcher`""
    } else {
        $lnk.TargetPath = "powershell.exe"
        $lnk.Arguments  = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$target`" -Launch"
    }
    $lnk.WorkingDirectory = $installDir
    $lnk.Description      = "Debloats Discord, then starts it ($appTitle)"
    if (Test-Path $iconFile)       { $lnk.IconLocation = "$iconFile,0" }
    elseif (Test-Path $updaterExe) { $lnk.IconLocation = "$updaterExe,0" }
    $lnk.Save()
    Lock-OurShortcut
    try { & ie4uinit.exe -show } catch {}   # refresh Explorer's icons so the new icon shows right away
}

# Every Discord update makes Discord's updater put its own "Discord" shortcut on the desktop, over ours. It cannot
# replace a read-only file, so ours stays. (Everything here deletes our shortcut with -Force, and the shortcut is
# removed before a fresh Discord install, so the lock never gets in the way.)
function Lock-OurShortcut {
    if (-not $lockShortcut) { return }
    $p = Get-OurShortcutPath
    try {
        if ((Test-Path $p) -and -not (Get-Item -LiteralPath $p).IsReadOnly) { Set-ItemProperty -LiteralPath $p -Name IsReadOnly -Value $true -ErrorAction Stop }
    } catch {}
}

# ---- Pinned taskbar icon ----
# Pinning the running Discord window pins Discord's OWN launcher, which skips the debloater. Point those
# pinned shortcuts at our launcher instead. They keep Discord's taskbar identity (System.AppUserModel.ID),
# so the running Discord still sits on the same button, with its notification badge.
#
# Two things have to be right for this to work, and both used to go wrong:
#  1) The shortcut is edited through the Windows shell link interface itself (IShellLink + IPropertyStore) and
#     not through WScript.Shell, so the taskbar identity is kept exactly (and set, when a pin has none).
#  2) Explorer keeps the pins in memory, so an edited shortcut is ignored (or even written back over) until
#     Explorer restarts. It is restarted once, only when a pin was really changed.
$script:discordAppId = "com.squirrel.Discord.Discord"   # the identity Discord's own window and shortcuts use

function Initialize-LnkType {
    if ("Xaros.Lnk" -as [type]) { return $true }
    try {
        Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace Xaros {
    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    class ShellLinkObject { }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("000214F9-0000-0000-C000-000000000046")]
    interface IShellLinkW {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cch);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cch);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cch);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out short pwHotkey);
        void SetHotkey(short wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cch, out int piIcon);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
        void Resolve(IntPtr hwnd, uint fFlags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PropertyKey { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Sequential)]
    struct PropVariant { public ushort vt; public ushort r1; public ushort r2; public ushort r3; public IntPtr p; public IntPtr p2; }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
    interface IPropertyStore {
        [PreserveSig] int GetCount(out uint cProps);
        [PreserveSig] int GetAt(uint iProp, out PropertyKey pkey);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant pv);
        [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant pv);
        [PreserveSig] int Commit();
    }

    public static class Lnk {
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);

        static PropertyKey AppIdKey() {
            PropertyKey k = new PropertyKey();
            k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");   // System.AppUserModel.ID
            k.pid = 5;
            return k;
        }

        static IShellLinkW Open(string path, int mode) {
            IShellLinkW l = (IShellLinkW)new ShellLinkObject();
            ((IPersistFile)l).Load(path, mode);
            return l;
        }

        // target, arguments, start in, icon file, icon index, taskbar identity
        public static string[] Read(string path) {
            IShellLinkW l = Open(path, 0);
            StringBuilder target = new StringBuilder(1024);
            StringBuilder args = new StringBuilder(2048);
            StringBuilder dir = new StringBuilder(1024);
            StringBuilder icon = new StringBuilder(1024);
            int idx;
            l.GetPath(target, target.Capacity, IntPtr.Zero, 0);
            l.GetArguments(args, args.Capacity);
            l.GetWorkingDirectory(dir, dir.Capacity);
            l.GetIconLocation(icon, icon.Capacity, out idx);

            string id = "";
            IPropertyStore ps = (IPropertyStore)l;
            PropertyKey k = AppIdKey();
            PropVariant pv;
            if (ps.GetValue(ref k, out pv) == 0) {
                if (pv.vt == 31 && pv.p != IntPtr.Zero) id = Marshal.PtrToStringUni(pv.p);
                PropVariantClear(ref pv);
            }
            return new string[] { target.ToString(), args.ToString(), dir.ToString(), icon.ToString(), idx.ToString(), id };
        }

        static void Fill(IShellLinkW l, string path, string target, string args, string dir, string icon, int iconIndex, string appId) {
            l.SetPath(target);
            l.SetArguments(args);
            l.SetWorkingDirectory(dir);
            if (!string.IsNullOrEmpty(icon)) l.SetIconLocation(icon, iconIndex);
            if (!string.IsNullOrEmpty(appId)) {
                IPropertyStore ps = (IPropertyStore)l;
                PropertyKey k = AppIdKey();
                PropVariant pv = new PropVariant();
                pv.vt = 31;   // VT_LPWSTR
                pv.p = Marshal.StringToCoTaskMemUni(appId);
                int hr = ps.SetValue(ref k, ref pv);
                Marshal.FreeCoTaskMem(pv.p);
                if (hr != 0) Marshal.ThrowExceptionForHR(hr);
                hr = ps.Commit();
                if (hr != 0) Marshal.ThrowExceptionForHR(hr);
            }
            ((IPersistFile)l).Save(path, true);
        }

        // Changes the pinned shortcut. 1) load it for reading AND writing (a shortcut loaded read-only has a read-only
        // property store, which is what made "Access Denied" when the taskbar identity was set), 2) a new shortcut
        // object with the same values, 3) delete the old file and write a new one in its place.
        public static void Write(string path, string target, string args, string dir, string icon, int iconIndex, string appId) {
            try { File.SetAttributes(path, FileAttributes.Normal); } catch (Exception) { }   // a read-only shortcut cannot be saved
            string e1 = "", e2 = "";
            try { Fill(Open(path, 2), path, target, args, dir, icon, iconIndex, appId); return; }   // 2 = STGM_READWRITE
            catch (Exception ex) { e1 = ex.Message; }
            try { Fill((IShellLinkW)new ShellLinkObject(), path, target, args, dir, icon, iconIndex, appId); return; }
            catch (Exception ex) { e2 = ex.Message; }
            try {
                File.Delete(path);
                Fill((IShellLinkW)new ShellLinkObject(), path, target, args, dir, icon, iconIndex, appId);
            } catch (Exception ex) {
                throw new Exception("read-write load: " + e1 + " | new object: " + e2 + " | replace file: " + ex.Message);
            }
        }

        [DllImport("shell32.dll")] static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);

        // Tells the shell that a file (or folder) changed, which is what the Properties window does when you press OK.
        // The taskbar then re-reads the pinned shortcut by itself.
        public static void Notify(string path, bool folder) {
            IntPtr p = Marshal.StringToHGlobalUni(path);
            try { SHChangeNotify(folder ? 0x00001000 : 0x00002000, 0x1005, p, IntPtr.Zero); }   // UPDATEDIR / UPDATEITEM, path + flush
            finally { Marshal.FreeHGlobal(p); }
        }
    }
}
'@
        return $true
    } catch {
        Write-Warn "Could not load the shortcut helper: $($_.Exception.Message)"
        return $false
    }
}

function Read-Lnk($path) {
    $r = [Xaros.Lnk]::Read($path)
    [PSCustomObject]@{ Target = $r[0]; Args = $r[1]; Dir = $r[2]; Icon = $r[3]; IconIndex = $r[4]; AppId = $r[5] }
}

# Explorer holds the taskbar pins in memory. Restarting it makes it read the changed shortcuts. Windows starts
# Explorer again by itself, so this only waits for it (and starts it only when that did not happen and this
# copy is not running as administrator, which would start an administrator Explorer).
function Stop-ExplorerNow {
    Get-Process -Name "explorer" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

function Wait-ExplorerBack {
    $back = $false
    for ($i = 0; $i -lt 24; $i++) {
        Start-SleepUi 0.5
        if (Get-Process -Name "explorer" -ErrorAction SilentlyContinue) { $back = $true; break }
    }
    if (-not $back -and -not (Test-Admin)) { Start-Process -FilePath "explorer.exe" }
    Start-SleepUi 4   # let the taskbar finish loading (and put back anything it wants to put back)
}

$taskbandKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband"

# Explorer keeps its own saved copy of the pinned shortcuts (FavoritesResolve). If it puts the old shortcut back
# after a restart, that copy is the reason. A backup of it is kept next to the other saved options.
function Save-TaskbandCache {
    try {
        $v = (Get-ItemProperty -Path $taskbandKey -Name "FavoritesResolve" -ErrorAction Stop).FavoritesResolve
        New-Item -ItemType Directory -Path (Split-Path $optionsFile) -Force | Out-Null
        $bak = Join-Path (Split-Path $optionsFile) "FavoritesResolve.bak"
        if ($v -and -not (Test-Path $bak)) { [System.IO.File]::WriteAllBytes($bak, [byte[]]$v) }
    } catch { Write-Host "taskband: could not save a backup ($($_.Exception.Message))" }
}

function Clear-TaskbandCache {
    try {
        Remove-ItemProperty -Path $taskbandKey -Name "FavoritesResolve" -Force -ErrorAction Stop
        Write-Host "taskband: Explorer's saved copy of the pins was cleared"
    } catch { Write-Host "taskband: nothing to clear ($($_.Exception.Message))" }
}

# $true when a pinned shortcut in the taskbar folder goes through the debloater
function Test-PinGoesThroughUs {
    $dir = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    if (-not (Test-Path $dir)) { return $false }
    foreach ($f in @(Get-ChildItem -Path $dir -Filter "*.lnk" -ErrorAction SilentlyContinue)) {
        try { if ((Read-Lnk $f.FullName).Args -like "*$installDir*") { return $true } } catch {}
    }
    return $false
}

# Rewrites the pinned Discord shortcut(s) so they start the debloater. Returns how many pins were found and changed.
function Set-PinnedShortcutFiles {
    $dir       = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    $backupDir = Join-Path (Split-Path $optionsFile) "pinned-backup"
    $wscript   = Join-Path $env:WINDIR "System32\wscript.exe"
    $found     = 0
    $changed   = 0
    $failed    = 0

    # What a pin should look like (the same values as the desktop shortcut)
    if ((Test-Path $wscript) -and (Test-Path $launcher)) {
        $wantTarget = $wscript
        $wantArgs   = "//E:JScript //Nologo `"$launcher`""
    } else {
        $wantTarget = "powershell.exe"
        $wantArgs   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$target`" -Launch"
    }
    $wantIcon = ""
    if (Test-Path $iconFile)       { $wantIcon = $iconFile }
    elseif (Test-Path $updaterExe) { $wantIcon = $updaterExe }   # never the script host's icon

    # Same as the wanted values? (the target is compared by file name: Windows may store it with a full path)
    $isRight = {
        param($c)
        ((Split-Path $c.Target -Leaf) -ieq (Split-Path $wantTarget -Leaf)) -and
        ($c.Args.Trim() -ieq $wantArgs) -and
        ($c.Dir.Trim('"').TrimEnd('\') -ieq $installDir) -and
        ((-not $wantIcon) -or (($c.Icon -ieq $wantIcon) -and ($c.IconIndex -eq "0")))
    }

    foreach ($f in @(Get-ChildItem -Path $dir -Filter "*.lnk" -ErrorAction SilentlyContinue)) {
        $backup = $null
        try {
            $cur       = Read-Lnk $f.FullName
            $isOurs    = ($cur.Args -like "*$installDir*")
            $isDiscord = ($cur.Target -like "$discordRoot\*")        # Update.exe, app-*\Discord.exe, anything inside Discord's folder
            if (-not ($isOurs -or $isDiscord)) {                     # some other pinned app
                if ($f.BaseName -like "*Discord*") { Write-Info "Taskbar shortcut $($f.Name) skipped, its target is: $($cur.Target)" }
                continue
            }
            $found++

            # Already exactly right? Then nothing to do.
            # Icon and Start in are checked too: a pin edited by hand can have our target and still show the script host's icon.
            if (& $isRight $cur) {
                Write-Info "Taskbar shortcut $($f.Name) already goes through the debloater"
                continue
            }

            # Keep Discord's taskbar identity, so the running Discord stays on the same button. A pin without one
            # (pinned from a shortcut and not from the running window) gets Discord's own identity.
            $id = $cur.AppId
            if (-not $id) {
                $id = $script:discordAppId
                Write-Info "Taskbar shortcut $($f.Name) had no app identity, giving it Discord's"
            }

            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            $backup = Join-Path $backupDir ($f.Name + $(if ($isOurs) { ".before-fix" } else { "" }))
            Copy-Item -LiteralPath $f.FullName -Destination $backup -Force   # as it was, in case anything goes wrong

            $icon = if ($wantIcon) { $wantIcon } else { "" }
            [Xaros.Lnk]::Write($f.FullName, $wantTarget, $wantArgs, $installDir, $icon, 0, $id)

            # Read it back: the identity must be kept and the shortcut must say what we wanted
            $after = Read-Lnk $f.FullName
            if ($after.AppId -ine $id) {
                Copy-Item -LiteralPath $backup -Destination $f.FullName -Force   # identity got lost: put it back as it was
                Write-Warn "Could not keep the taskbar identity of $($f.Name), restored as it was"
                continue
            }
            if (-not (& $isRight $after)) {
                # Saved, but Windows stores it a little differently. Not counted, so Explorer is not restarted for it.
                Write-Warn "Taskbar shortcut $($f.Name) was saved but reads back differently (target: $($after.Target), arguments: $($after.Args))"
                continue
            }
            $changed++
            try { [Xaros.Lnk]::Notify($f.FullName, $false) } catch {}
            Write-Ok "Taskbar shortcut $($f.Name) now opens Discord through the debloater"
        } catch {
            $failed++
            # the old file was removed and the new one could not be written: put the saved original back
            if ($backup -and -not (Test-Path -LiteralPath $f.FullName)) { Copy-Item -LiteralPath $backup -Destination $f.FullName -Force -ErrorAction SilentlyContinue }
            Write-Warn "Could not update the taskbar shortcut $($f.Name): $($_.Exception.Message)"
        }
    }
    if ($changed -gt 0) { try { [Xaros.Lnk]::Notify($dir, $true) } catch {} }
    [PSCustomObject]@{ Found = $found; Changed = $changed; Failed = $failed }
}

# What the last Update-PinnedDiscordShortcuts found, for the window: ok, no-pin, failed or "" (not checked).
$script:pinResult = ""

# Writing the shortcut file is only half of the job: Explorer keeps the taskbar pins in memory (and its own saved
# copy in the registry) and never re-reads an edited shortcut by itself. So after the file is changed, Explorer's
# saved copy is backed up and cleared, Explorer is restarted, and the pin is checked again when it is back.
$script:explorerStamp = Join-Path (Split-Path $optionsFile) "explorer-restart.txt"

# Restarting Explorer while Discord is open makes Discord lose its tray icon: it keeps running, but the icon is gone
# and cannot be used. So Explorer is only restarted while Discord is closed. When a restart is due but Discord is
# open, this marker is left and the restart is done on the next run, once Discord is closed (see Test-DiscordOpen).
$script:explorerPending = Join-Path (Split-Path $optionsFile) "explorer-pending.txt"

function Test-DiscordOpen { [bool](Get-Process -Name "Discord" -ErrorAction SilentlyContinue) }

function Set-ExplorerPending {
    try {
        New-Item -ItemType Directory -Path (Split-Path $optionsFile) -Force | Out-Null
        Set-Content -LiteralPath $script:explorerPending -Value (Get-Date).ToString("o")
    } catch {}
}

# $true when Explorer was restarted by this tool in the last 10 minutes (stops a pin that Windows keeps
# rewriting from restarting Explorer on every launch)
function Test-RecentExplorerRestart {
    try {
        $t = (Get-Item -LiteralPath $script:explorerStamp -ErrorAction Stop).LastWriteTime
        return ([Math]::Abs(((Get-Date) - $t).TotalMinutes) -lt 10)
    } catch { return $false }
}

function Set-ExplorerRestartStamp {
    Remove-Item -LiteralPath $script:explorerPending -Force -ErrorAction SilentlyContinue   # the restart is done
    try {
        New-Item -ItemType Directory -Path (Split-Path $optionsFile) -Force | Out-Null
        Set-Content -LiteralPath $script:explorerStamp -Value (Get-Date).ToString("o")
    } catch {}
}

function Invoke-TaskbarRefresh {
    Write-Info "Restarting Windows Explorer so the taskbar picks up the changed pin (open folder windows close for a moment)..."
    Save-TaskbandCache
    Stop-ExplorerNow
    Clear-TaskbandCache
    Wait-ExplorerBack
    Set-ExplorerRestartStamp
}

# Changes the Target, Start in and icon of the pinned Discord shortcut in
# %AppData%\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar (keeping its taskbar identity), then makes
# the taskbar read it. -Refresh (Install button): always restart Explorer. Without it (Debloat / launch): only when a
# pin was really changed just now.
function Update-PinnedDiscordShortcuts([switch]$Refresh) {
    $script:pinResult = ""
    if (-not (Test-Path $target)) { return }   # never point a shortcut at a script that is not installed
    $dir = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    if (-not (Test-Path $dir)) { Write-Info "No Discord icon is pinned to the taskbar"; $script:pinResult = "no-pin"; return }
    if (-not (Initialize-LnkType)) { $script:pinResult = "failed"; return }

    $r = Set-PinnedShortcutFiles | Select-Object -Last 1
    $restarted = $false
    if ($r.Failed -gt 0) {
        if (Test-DiscordOpen) {
            Set-ExplorerPending
            Write-Warn "The pin could not be written while Explorer is running. Discord is open, so Explorer is left alone for now (Discord would lose its tray icon). Close Discord and open it with the shortcut to finish."
            $script:pinResult = "deferred"
            return
        }
        # Explorer can keep the shortcut file locked: close it, write the pin while it is down, start it again
        Write-Warn "The pin could not be written while Explorer is running, closing Explorer and trying again"
        Save-TaskbandCache
        Stop-ExplorerNow
        Start-SleepUi 1
        $r = Set-PinnedShortcutFiles | Select-Object -Last 1
        Clear-TaskbandCache
        Wait-ExplorerBack
        Set-ExplorerRestartStamp
        $restarted = $true
    }
    if ($r.Found -eq 0) { Write-Info "No Discord icon is pinned to the taskbar"; $script:pinResult = "no-pin"; return }
    if (-not (Test-PinGoesThroughUs)) { $script:pinResult = "failed"; return }   # the shortcut file itself is not right

    $pending = Test-Path -LiteralPath $script:explorerPending   # a restart that had to wait for Discord to be closed
    $restart = ((-not $restarted) -and ($Refresh -or $pending -or (($r.Changed -gt 0) -and -not (Test-RecentExplorerRestart))))
    if (-not $restart) { $script:pinResult = "ok"; return }
    if (Test-DiscordOpen) {
        Set-ExplorerPending
        Write-Warn "Discord is open, so Explorer is not restarted now (Discord would lose its tray icon). The taskbar finishes updating the next time you open Discord with the shortcut after closing it, or after you sign out."
        $script:pinResult = "deferred"
        return
    }

    try { & ie4uinit.exe -show } catch {}   # refresh the icon cache
    Invoke-TaskbarRefresh

    if (-not (Test-PinGoesThroughUs)) {
        # Explorer put the old shortcut back while it was shutting down: write ours again, restart once more
        Write-Warn "The taskbar put the old shortcut back, writing it again and restarting Explorer once more"
        $null = Set-PinnedShortcutFiles
        Stop-ExplorerNow
        Clear-TaskbandCache
        Wait-ExplorerBack
    }
    if (Test-PinGoesThroughUs) {
        $script:pinResult = "ok"
    } else {
        Write-Warn "The taskbar still has Discord's own shortcut. Unpin Discord, pin it again while it is running, then click Install."
        $script:pinResult = "failed"
    }
}

# ---------------- Install Discord ----------------
# Before a fresh install: stop leftovers and wipe a missing or half-finished install.
# Settings and cache in %APPDATA%\discord go too, but login data is kept.
function Clear-DiscordLeftovers {
    Write-Info "Cleaning leftovers of a missing or broken install..."
    $squirrelTemp = Join-Path $env:LOCALAPPDATA "SquirrelTemp"
    Get-Process -Name "Discord", "DiscordSetup" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Get-Process -Name "Update" -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and (($_.Path -like "$discordRoot\*") -or ($_.Path -like "$squirrelTemp\*")) } |
        Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2

    $loginKeep = @("Cookies", "Cookies-journal", "Local Storage", "Session Storage", "IndexedDB", "Service Worker", "WebStorage")
    if (Test-Path $roamingAppData) {
        Get-ChildItem -Path $roamingAppData -Force -ErrorAction SilentlyContinue |
            Where-Object { $loginKeep -notcontains $_.Name } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    foreach ($p in @($discordRoot, $squirrelTemp)) {
        if (Test-Path $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue }
    }

    # Discord's installer replaces Desktop\Discord.lnk; an old read-only copy of ours would make it fail
    $ours = Get-OurShortcutPath
    if (Test-Path $ours) { Remove-Item -LiteralPath $ours -Force -ErrorAction SilentlyContinue }
}

function Install-Discord {
    $setup = Join-Path $env:TEMP "DiscordSetup.exe"
    try {
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

        $downloaded = $false
        foreach ($url in $discordDownloads) {
            try {
                if (Test-Path $setup) { Remove-Item -LiteralPath $setup -Force -ErrorAction SilentlyContinue }
                Write-Info "Downloading Discord (this can take a while on a slow connection)..."
                Write-Host "       $url" -ForegroundColor DarkGray
                Save-WithProgress $url $setup {
                    param($done, $total, $speed)
                    $text = "Downloading Discord  {0} / {1}  ({2}/s)" -f (Format-Size $done), $(if ($total -gt 0) { Format-Size $total } else { "?" }), (Format-Size $speed)
                    if ($total -gt 0) { Show-Progress (($done * 100.0) / $total) $text } else { Show-Progress -1 $text }
                }
                if (-not $script:useUi) { Write-Host "" }   # finish the console bar line
                if ($script:downloadedFrom -match '/x86/') { throw "Discord's link gave the old 32-bit version, which is not used." }

                if (-not (Test-Path $setup) -or (Get-Item $setup).Length -lt 1MB) {
                    throw "Downloaded file looks wrong (too small)."
                }
                # A real installer is a Windows program: it starts with the letters "MZ"
                $fs = [System.IO.File]::OpenRead($setup)
                try { $b1 = $fs.ReadByte(); $b2 = $fs.ReadByte() } finally { $fs.Close() }
                if ($b1 -ne 0x4D -or $b2 -ne 0x5A) { throw "Downloaded file is not an installer." }

                $downloaded = $true
                break
            } catch {
                if (-not $script:useUi) { Write-Host "" }
                Write-Warn "That link failed: $($_.Exception.Message)"
            }
        }
        if (-not $downloaded) { throw "Discord could not be downloaded." }

        Write-Info "Running the Discord installer..."
        Start-Process -FilePath $setup

        $deadline = (Get-Elapsed) + 600
        $i = 0
        while ($true) {
            if (($i % 10) -eq 0 -and (Test-DiscordInstallFinished)) { break }
            if ((Get-Elapsed) -gt $deadline) { break }
            Show-Progress -1 "Installing Discord, please wait..."
            Start-Sleep -Milliseconds 200
            $i++
        }
        Close-Progress
        return (Test-DiscordInstallFinished)
    } catch {
        Close-Progress
        Write-Warn "Could not install Discord: $($_.Exception.Message)"
        return $false
    }
}

# ---------------- Install the debloater (Program Files + desktop shortcut) ----------------
function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Install-Launcher {
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    if ($PSCommandPath -ine $target) { Copy-Item -LiteralPath $PSCommandPath -Destination $target -Force }
    Write-Launcher
    Write-Ok "Installed to $installDir"

    # Icon: shortcuts can't use a web link, so the .ico is downloaded next to the script
    try {
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = "SilentlyContinue"
        $tmp = Join-Path $env:TEMP "xaros-discord.ico"
        Invoke-WebRequest -Uri $iconUrl -OutFile $tmp -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        # A real .ico starts with the bytes 00 00 01 00 (guards against saving an error page)
        $head = [System.IO.File]::ReadAllBytes($tmp)[0..3]
        if (($head -join ",") -ne "0,0,1,0") { throw "the link did not return a valid .ico file" }
        Copy-Item -LiteralPath $tmp -Destination $iconFile -Force
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        Write-Ok "Shortcut icon downloaded"
    } catch {
        Write-Warn "Could not download the icon: $($_.Exception.Message)"
    }

    Remove-OriginalDiscordShortcuts
    New-OurShortcut
    Write-Ok "Desktop shortcut created: $shortcutName"
    # The taskbar pins belong to the normal user session, not to the administrator copy: Invoke-InstallAction does them.
}

# Returns "ok", "failed" or "denied". When this copy is not an administrator, an administrator copy is started
# and waited for; it only writes Program Files and the desktop shortcut. The taskbar pins are changed here,
# in the normal user session.
# The administrator copy writes this file when it is finished, so the window that waits for it never hangs.
function Get-AdminDoneFile { Join-Path $env:TEMP "Discord-Debloater-admin.done" }

function Invoke-InstallAction {
    if (-not (Test-Admin)) {
        Write-Info "Writing to Program Files (x86) needs administrator permission. Asking..."
        $style = if ($script:gui) { "Hidden" } else { "Normal" }
        $done  = Get-AdminDoneFile
        Remove-Item -LiteralPath $done -Force -ErrorAction SilentlyContinue
        $p = $null
        try {
            if ($script:gui -and $hostPrefix) {
                # conhost --headless: the administrator PowerShell gets no console window at all
                $p = Start-Process -FilePath $conhostExe -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`" -Install"
            } else {
                $p = Start-Process -FilePath "powershell.exe" -Verb RunAs -WindowStyle $style -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle $style -File `"$PSCommandPath`" -Install"
            }
        } catch {
            Write-Warn "Permission was denied, nothing was installed."
            return "denied"
        }
        if ($p) {
            $t0 = Get-Elapsed
            try {
                while (-not $p.HasExited) {
                    if ((Test-Path $done) -or ((Get-Elapsed) - $t0 -gt 180)) { break }
                    Start-SleepUi 0.3
                }
            } catch { Start-SleepUi 10 }
        }
        if (-not ((Test-Path $target) -and (Test-Path $launcher))) {
            Write-Warn "The administrator copy did not finish the install."
            return "failed"
        }
        try { Update-PinnedDiscordShortcuts -Refresh } catch { Write-Warn "Taskbar shortcut update failed: $($_.Exception.Message)" }
        return "ok"
    }
    try {
        Install-Launcher | Out-Null
        if (-not $Install) {   # ($Install = this is the administrator copy, which leaves the pins to the normal copy)
            try { Update-PinnedDiscordShortcuts -Refresh } catch { Write-Warn "Taskbar shortcut update failed: $($_.Exception.Message)" }
        }
        return "ok"
    } catch {
        Write-Warn "Install failed: $($_.Exception.Message)"
        return "failed"
    }
}

# ---------------- Remove the debloater ----------------
# Pinned taskbar icon(s) that go through us: put the saved original back (or point them at Discord again).
function Restore-PinnedDiscordShortcuts {
    $dir = Join-Path $env:APPDATA "Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    if (-not (Test-Path $dir)) { return }
    if (-not (Initialize-LnkType)) { return }
    $backupDir = Join-Path (Split-Path $optionsFile) "pinned-backup"
    $changed = 0
    foreach ($f in @(Get-ChildItem -Path $dir -Filter "*.lnk" -ErrorAction SilentlyContinue)) {
        try {
            $cur = Read-Lnk $f.FullName
            if ($cur.Args -notlike "*$installDir*") { continue }   # not ours
            $backup = Join-Path $backupDir $f.Name
            if (Test-Path $backup) {
                Copy-Item -LiteralPath $backup -Destination $f.FullName -Force
                Write-Ok "Taskbar shortcut put back as it was"
            } else {
                $id = if ($cur.AppId) { $cur.AppId } else { $script:discordAppId }
                [Xaros.Lnk]::Write($f.FullName, $updaterExe, "--processStart Discord.exe", $discordRoot, $updaterExe, 0, $id)
                Write-Ok "Taskbar shortcut points at Discord again"
            }
            $changed++
            try { [Xaros.Lnk]::Notify($f.FullName, $false) } catch {}
        } catch {
            Write-Warn "Could not put back the taskbar shortcut $($f.Name): $($_.Exception.Message)"
        }
    }
    if ($changed -gt 0) {
        try { & ie4uinit.exe -show } catch {}
        Start-SleepUi 2   # let the taskbar take the change
    }
}

# Our "Discord" desktop shortcut goes away and Discord's own comes back.
function Restore-DiscordDesktopShortcut {
    $lnkPath = Get-OurShortcutPath
    if (Test-Path $lnkPath) {
        $isOurs = $false
        try { $isOurs = ((New-Object -ComObject WScript.Shell).CreateShortcut($lnkPath).Arguments -like "*$installDir*") } catch {}
        if (-not $isOurs) { Write-Info "The desktop shortcut is already Discord's own"; return }
        Remove-Item -LiteralPath $lnkPath -Force
        Write-Ok "Removed the `"$shortcutName`" desktop shortcut"
    }
    if (-not (Test-Path $updaterExe)) { return }
    # Discord's own updater tool knows how to make its shortcut
    try { Start-Process -FilePath $updaterExe -ArgumentList "--createShortcut=Discord.exe" -Wait -WindowStyle Hidden } catch {}
    Start-SleepUi 2
    if (-not (Test-Path $lnkPath)) {
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkPath)
        $lnk.TargetPath       = $updaterExe
        $lnk.Arguments        = "--processStart Discord.exe"
        $lnk.WorkingDirectory = $discordRoot
        $appIco = Join-Path $discordRoot "app.ico"
        $lnk.IconLocation     = $(if (Test-Path $appIco) { "$appIco,0" } else { "$updaterExe,0" })
        $lnk.Save()
    }
    Write-Ok "Discord's own desktop shortcut is back"
}

# Takes version.dll + config.ini out of every app-* folder, but only when that DLL is exactly ours.
# Returns how many could not be removed (Discord still has the DLL loaded).
function Remove-PerfFixFiles {
    $locked = 0
    if (-not $perfFixDllSha256) {
        Write-Warn "The hash check is switched off, so the performance fix is left alone (cannot tell which version.dll is ours)"
        return 0
    }
    foreach ($d in @(Get-ChildItem -Path $discordRoot -Directory -Filter "app-*" -ErrorAction SilentlyContinue)) {
        $dll = Join-Path $d.FullName "version.dll"
        if (-not (Test-Path $dll)) { continue }
        if (-not (Test-PerfFixDll $dll)) { continue }
        try {
            Remove-Item -LiteralPath $dll -Force -ErrorAction Stop
            Remove-Item -LiteralPath (Join-Path $d.FullName "config.ini") -Force -ErrorAction SilentlyContinue
            Write-Ok "Performance fix removed from $($d.Name)"
        } catch {
            $locked++
            Write-Warn "Could not remove the performance fix from $($d.Name): $($_.Exception.Message)"
        }
    }
    return $locked
}

# Deletes the Program Files folder. That needs administrator rights, so an administrator copy of this
# script is started for it (-RemoveFiles). Returns $true when the folder is gone.
function Remove-InstallFolder {
    if (-not (Test-Path $installDir)) { return $true }
    if (Test-Admin) {
        try { Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction Stop }
        catch { Write-Warn "Could not delete $installDir ($($_.Exception.Message))" }
        return (-not (Test-Path $installDir))
    }
    Write-Info "Deleting the Program Files folder needs administrator permission. Asking..."
    $style = if ($script:gui) { "Hidden" } else { "Normal" }
    try {
        Start-Process -FilePath "powershell.exe" -Verb RunAs -WindowStyle $style -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle $style -File `"$PSCommandPath`" -RemoveFiles"
    } catch {
        Write-Warn "Permission was denied, the folder $installDir was not deleted."
        return $false
    }
    return (-not (Test-Path $installDir))
}

# Returns "ok", "partial" (see $script:removeLeft for what is left) or "cancelled".
$script:removeLeft = @()
function Invoke-RemoveAction {
    $left = @()
    $script:removeLeft = @()

    # Discord has to be closed to put its settings back and to take the performance fix out of its folder
    $touchDiscord = $true
    if (Get-Process -Name "Discord" -ErrorAction SilentlyContinue) {
        $reason = Get-DiscordBusyReason
        if ($reason) {
            $null = Show-Message "Discord looks busy right now ($reason).`n`nTry again in a minute." 48
            return "cancelled"
        }
        $answer = Show-Message "Discord is running.`n`nTo put its settings back and take the performance fix out, Discord has to be closed.`n`nClose Discord now?`n(No = skip those two steps)" (4 + 32)
        if ($answer -eq 6) {
            Get-Process -Name "Discord" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-SleepUi 2
        } else {
            $touchDiscord = $false
        }
    }

    try { Restore-PinnedDiscordShortcuts } catch { $left += "the pinned taskbar icon" }
    try { Restore-DiscordDesktopShortcut } catch { $left += "Discord's own desktop shortcut" }
    try { Remove-AutoDebloatEntry } catch { $left += "the background check at sign-in" }

    if ($touchDiscord) {
        try { $null = Restore-DebloatBackup } catch { $left += "the files from the last debloat" }
        try { $null = Update-PhoenixHelpers $false } catch { $left += "the Phoenix helper programs" }
        try { Restore-DiscordSettings } catch { $left += "the Discord settings"; Write-Warn "Settings: $($_.Exception.Message)" }
        $locked = [int](Remove-PerfFixFiles | Select-Object -Last 1)
        if ($locked -gt 0) { $left += "the performance fix (Discord still has it loaded)" }
        if ($locked -eq 0) {
            # nothing left to restore: the saved options, backups and downloaded fix files can go
            foreach ($d in @((Split-Path $optionsFile), (Split-Path $fixDir))) {
                if ($d -and ((Split-Path $d -Leaf) -eq "Discord Debloater") -and (Test-Path $d)) {
                    try { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction Stop } catch { Write-Warn "Could not delete $d" }
                }
            }
        }
    } else {
        $left += "the performance fix and the Discord settings (Discord was open, run Remove again with Discord closed)"
    }

    if (-not (Remove-InstallFolder)) { $left += "the folder $installDir (delete it by hand)" }

    $script:removeLeft = $left
    if ($left.Count -eq 0) { return "ok" }
    return "partial"
}

# ---------------- The debloat ----------------
# $true when $name is one of $keep, or one of them plus a version ("discord_voice-1")
function Test-Keep($name, $keep) {
    foreach ($k in $keep) {
        if (($name -eq $k) -or ($name -like "$k-*")) { return $true }
    }
    return $false
}

# Deletes everything in $folder except the names in $keep (only folders when $dirsOnly).
# With $backupTo the items are moved there instead, so they can be put back (see Undo).
function Remove-Except($folder, $keep, $label, [bool]$dirsOnly, [string]$backupTo = "") {
    if (-not (Test-Path $folder)) { Write-Info "No $label folder yet (start Discord once)"; return }
    if ($dirsOnly) { $items = Get-ChildItem -LiteralPath $folder -Directory -Force }
    else           { $items = Get-ChildItem -LiteralPath $folder -Force }
    $removed = 0
    foreach ($item in ($items | Where-Object { -not (Test-Keep $_.Name $keep) })) {
        try {
            if ($backupTo) {
                New-Item -ItemType Directory -Path $backupTo -Force | Out-Null
                $dest = Join-Path $backupTo $item.Name
                if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction Stop }
                Move-Item -LiteralPath $item.FullName -Destination $dest -Force -ErrorAction Stop
            } else {
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
            }
            $removed++
        } catch {
            Write-Warn "Could not delete $($item.Name): $($_.Exception.Message)"
        }
    }
    Write-Ok "${label}: removed $removed, kept $(@($keep).Count)"
}

# ---- Undo ----
# What a debloat removes (languages and modules) is first MOVED into $undoDir, not deleted. Discord is then
# watched for a minute (Watch-PerfFixStart): if it runs fine the backup is deleted for good, if it does not
# start the files are put back by themselves. The Undo button puts them back by hand. Either way debloating
# is paused for that Discord version (paused-app.txt) until you click Debloat now or Discord updates.
$stateDir = Split-Path $fixDir                        # %LOCALAPPDATA%\Discord Debloater
$undoDir  = Join-Path $stateDir "undo"
$skipFile = Join-Path $stateDir "paused-app.txt"

# $null when there is nothing to put back
function Get-BackupInfo {
    $meta = Join-Path $undoDir "app.txt"
    if (-not (Test-Path -LiteralPath $meta)) { return $null }
    $app = Get-Content -LiteralPath $meta -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $app) { return $null }
    $app = $app.Trim()
    if (-not (Test-Path -LiteralPath (Join-Path $discordRoot $app))) { return $null }   # Discord updated, that folder is gone
    $count = @(Get-ChildItem -LiteralPath $undoDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne "app.txt" }).Count
    if ($count -eq 0) { return $null }
    [PSCustomObject]@{ App = $app; Bytes = (Get-FolderSize $undoDir); Count = $count }
}

function Clear-Backup {
    if (Test-Path -LiteralPath $undoDir) { Remove-Item -LiteralPath $undoDir -Recurse -Force -ErrorAction SilentlyContinue }
}

# A backup is normally deleted by the shortcut run, a minute after Discord started fine. Someone who only uses Debloat
# now never gets there, so a backup also goes when it is 3 days old, or when its app folder is gone (Discord updated).
# (The hour is there so a debloat that is just starting in another window is never disturbed.)
function Clear-StaleBackup {
    $meta = Join-Path $undoDir "app.txt"
    if (-not (Test-Path -LiteralPath $meta)) { return }
    $age = [Math]::Abs(((Get-Date) - (Get-Item -LiteralPath $meta).LastWriteTime).TotalHours)
    if (($age -gt 72) -or (($age -gt 1) -and -not (Get-BackupInfo))) {
        Clear-Backup
        Write-Host "undo: an old backup was deleted"
    }
}

# Starts the backup for one app folder. A backup of an older app folder is dropped.
function Start-Backup([string]$appName) {
    $meta = Join-Path $undoDir "app.txt"
    $old = if (Test-Path -LiteralPath $meta) { (Get-Content -LiteralPath $meta -ErrorAction SilentlyContinue | Select-Object -First 1) } else { $null }
    if ($old -and ($old.Trim() -ne $appName)) { Clear-Backup }
    New-Item -ItemType Directory -Path $undoDir -Force | Out-Null
    Set-Content -LiteralPath $meta -Value $appName
}

function Get-PausedApp {
    if (Test-Path -LiteralPath $skipFile) { Get-Content -LiteralPath $skipFile -ErrorAction SilentlyContinue | Select-Object -First 1 }
}
function Set-PausedApp([string]$name) {
    try {
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        Set-Content -LiteralPath $skipFile -Value $name
    } catch {}
}
function Clear-PausedApp { Remove-Item -LiteralPath $skipFile -Force -ErrorAction SilentlyContinue }

# Puts the backed-up languages and modules back (Discord has to be closed). Returns how many items came back.
function Restore-DebloatBackup {
    $info = Get-BackupInfo
    if (-not $info) { return 0 }
    $appPath = Join-Path $discordRoot $info.App
    $n = 0
    $failed = 0
    foreach ($sub in @("locales", "modules")) {
        $from = Join-Path $undoDir $sub
        if (-not (Test-Path -LiteralPath $from)) { continue }
        $into = Join-Path $appPath $sub
        New-Item -ItemType Directory -Path $into -Force | Out-Null
        foreach ($item in @(Get-ChildItem -LiteralPath $from -Force)) {
            $to = Join-Path $into $item.Name
            try {
                if (-not (Test-Path -LiteralPath $to)) { Move-Item -LiteralPath $item.FullName -Destination $to -ErrorAction Stop; $n++ }
            } catch {
                $failed++
                Write-Warn "Could not put back $($item.Name): $($_.Exception.Message)"
            }
        }
    }
    if ($failed -eq 0) { Clear-Backup }   # everything is back (or Discord had already made it again)
    return $n
}

# ---- Copy diagnostics ----
# Names of the Windows user and the PC are replaced, so the text can be pasted in public
function Hide-PersonalInfo([string]$text) {
    $text = $text -replace '(?i)\\Users\\[^\\]+\\', '\Users\<user>\'
    foreach ($pair in @(@($env:USERNAME, "<user>"), @($env:COMPUTERNAME, "<pc>"))) {
        if ($pair[0]) { $text = $text -replace [regex]::Escape($pair[0]), $pair[1] }
    }
    $text
}

function Get-Diagnostics {
    $l = New-Object System.Collections.Generic.List[string]
    $os = $null
    try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch {}
    $osText = if ($os) { "$($os.Caption) build $($os.BuildNumber)" } else { [Environment]::OSVersion.VersionString }
    $l.Add("Discord Debloater v$version")
    $l.Add("Windows: $osText, 64-bit: $([Environment]::Is64BitOperatingSystem)")
    $l.Add("PowerShell $($PSVersionTable.PSVersion), administrator: $(Test-Admin), installed copy present: $(Test-Path $target)")
    $l.Add("")

    $toml = Join-Path $discordRoot "launcher_settings.toml"
    $client = "(no launcher_settings.toml)"
    if (Test-Path $toml) { $client = ((Get-Content -LiteralPath $toml -ErrorAction SilentlyContinue) -join " ").Trim() }
    $launcherThere = Test-Path (Join-Path $discordRoot "Discord.exe")
    $l.Add("Discord: Update.exe=$(Test-Path $updaterExe), launcher Discord.exe=$launcherThere, client: $client")
    foreach ($a in @(Get-ChildItem -Path $discordRoot -Directory -Filter "app-*" -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $complete = (Test-Path (Join-Path $a.FullName "ffmpeg.dll")) -and (Test-Path (Join-Path $a.FullName "resources\app.asar"))
        $locs = @(Get-ChildItem -LiteralPath (Join-Path $a.FullName "locales") -File -ErrorAction SilentlyContinue).Count
        $mods = (@(Get-ChildItem -LiteralPath (Join-Path $a.FullName "modules") -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join ", ")
        $fixDll = Test-Path (Join-Path $a.FullName "version.dll")
        $l.Add("  $($a.Name): complete=$complete, locales=$locs, modules=[$mods], performance fix dll=$fixDll")
    }
    foreach ($ph in @(Get-ChildItem -Path $discordRoot -Directory -Filter "phoenix-*" -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $l.Add("  $($ph.Name) (Phoenix)")
    }
    $procs = @(Get-Process -Name "Discord" -ErrorAction SilentlyContinue)
    $from = ""
    if ($procs.Count -gt 0 -and $procs[0].Path) { $from = ", from " + $procs[0].Path }
    $l.Add("Discord running: $($procs.Count) processes$from")

    $o = Get-Options
    $bk = Get-BackupInfo
    $bkText = "none"
    if ($bk) { $bkText = $bk.App + ", " + (Format-Size $bk.Bytes) }
    $updText = "no newer version known"
    if ($script:updateLatest) { $updText = "v$($script:updateLatest) is available" }
    $l.Add("")
    $l.Add("Options: performance fix=$($o.PerfFix) (keybinds off=$($o.DisableKeybinds)), sign-in check=$($o.AutoDebloat), Phoenix helpers off=$($o.QuietHelpers), shortcut lock=$lockShortcut")
    $l.Add("Backup of the last debloat: $bkText, debloat paused for: $(Get-PausedApp)")
    $l.Add("Update check: $updText, taskbar refresh waiting: $(Test-Path -LiteralPath $script:explorerPending)")
    $l.Add("")
    $l.Add("--- last log lines ---")
    try {
        foreach ($line in @(Get-Content -LiteralPath $log -Tail 60 -ErrorAction Stop)) { $l.Add($line) }
    } catch { $l.Add("(no log yet)") }
    Hide-PersonalInfo ($l -join "`r`n")
}

# ---- Phoenix helpers ----
# Discord Phoenix starts two small helper programs next to the client: "Discord Clips" (the Clips feature, about
# 10 MB of memory) and "Discord Helper (Crash Handler)" (crash reports). With the option on they are renamed to
# <name>.exe.off, so they never start; Discord itself runs fine without them. A Phoenix update makes a new
# phoenix-* folder with both files back, so this is repeated on every debloat. The programs are found by the
# name Windows shows for them (their file description), not by path, so a moved file is still found.
$phoenixHelperNames = @("Discord Clips", "Discord Helper (Crash Handler)")

# The phoenix-* folders, newest first
function Get-PhoenixFolders {
    @(Get-ChildItem -Path $discordRoot -Directory -Filter "phoenix-*" -ErrorAction SilentlyContinue |
        ForEach-Object {
            $v = $null
            if ([version]::TryParse(($_.Name -replace '^phoenix-', ''), [ref]$v)) { [PSCustomObject]@{ Dir = $_; Version = $v } }
        } |
        Sort-Object Version -Descending |
        ForEach-Object { $_.Dir })
}

# The helper files to change: switching off = the running ones (*.exe, newest folder only),
# giving back = the ones switched off earlier (*.exe.off, every folder)
function Get-PhoenixHelperFiles([bool]$switchOff) {
    $folders = @(Get-PhoenixFolders)
    if ($folders.Count -eq 0) { return @() }
    if ($switchOff) { $folders = @($folders[0]) }
    $pattern = if ($switchOff) { "*.exe" } else { "*.exe.off" }
    $found = @()
    foreach ($dir in $folders) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Filter $pattern -ErrorAction SilentlyContinue)) {
            $desc = $null
            try { $desc = $f.VersionInfo.FileDescription } catch {}
            if ($phoenixHelperNames -contains $desc) { $found += $f }
        }
    }
    $found
}

# Discord has to be closed. Returns how many files were renamed.
function Update-PhoenixHelpers([bool]$switchOff) {
    $n = 0
    foreach ($f in @(Get-PhoenixHelperFiles $switchOff)) {
        try {
            $newName = if ($switchOff) { $f.Name + ".off" } else { $f.Name -replace '\.off$', '' }
            Rename-Item -LiteralPath $f.FullName -NewName $newName -ErrorAction Stop
            $n++
        } catch {
            Write-Warn "Could not rename $($f.Name): $($_.Exception.Message)"
        }
    }
    if ($switchOff -and $n -gt 0) {
        # a helper that was left running when Discord closed would keep its memory, so it is stopped as well
        foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
            $d = $null
            try { $d = $p.Description } catch {}
            if ($phoenixHelperNames -contains $d) { try { $p | Stop-Process -Force -ErrorAction Stop } catch {} }
        }
    }
    return $n
}

# What a debloat would delete from the newest app folder. Deletes nothing. Used by the Preview button and by the
# sign-in check, which only does anything when there is something to do.
function Get-DebloatPlan {
    $app = Get-DiscordAppFolder
    if (-not $app) { return $null }
    $items = @()
    $loc = Join-Path $app.FullName "locales"
    if (Test-Path $loc) {
        foreach ($i in @(Get-ChildItem -LiteralPath $loc -Force | Where-Object { -not (Test-Keep $_.Name @($keepLocale)) })) {
            $size = if ($i.PSIsContainer) { Get-FolderSize $i.FullName } else { [long]$i.Length }
            $items += [PSCustomObject]@{ Kind = "Language"; Name = $i.Name; Bytes = $size }
        }
    }
    $mod = Join-Path $app.FullName "modules"
    if (Test-Path $mod) {
        foreach ($d in @(Get-ChildItem -LiteralPath $mod -Directory -Force | Where-Object { -not (Test-Keep $_.Name $keepModules) })) {
            $items += [PSCustomObject]@{ Kind = "Module"; Name = $d.Name; Bytes = (Get-FolderSize $d.FullName) }
        }
    }
    # the performance fix: is it in place, still to be added, or to be taken out?
    $opt = Get-Options
    $dll = Join-Path $app.FullName "version.dll"
    $fix = "off"
    if ($opt.PerfFix -and (Test-Exe64 (Join-Path $app.FullName "Discord.exe"))) {
        $fix = if ((Test-Path $dll) -and (Test-PerfFixDll $dll)) { "in place" } else { "to add" }
    } elseif (-not $opt.PerfFix -and $perfFixDllSha256 -and (Test-Path $dll) -and (Test-PerfFixDll $dll)) {
        $fix = "to remove"
    }
    $total = [long](($items | Measure-Object -Property Bytes -Sum).Sum)
    $helpers = @(Get-PhoenixHelperFiles ([bool]$opt.QuietHelpers))
    [PSCustomObject]@{
        App        = $app.Name
        Items      = $items
        Bytes      = $total
        Fix        = $fix
        Helpers    = $helpers
        HelperMode = $(if ($opt.QuietHelpers) { "off" } else { "back" })
        Work       = (($items.Count -gt 0) -or ($fix -eq "to add") -or ($fix -eq "to remove") -or ($helpers.Count -gt 0))
    }
}

# ---- Optional background check at sign-in ----
# A Run entry (current user, no administrator rights, shown in Task Manager > Startup apps) starts a tiny hidden
# launcher, which starts this script with -Background. That run waits half a minute, and then, only if Discord is
# closed and has something left to delete (a fresh update), debloats it quietly. It never starts or installs
# Discord, shows no window and never touches the taskbar.
$autoRunKey  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$autoRunName = "DiscordDebloater"
$autoJs      = Join-Path (Split-Path $fixDir) "Background.js"

function Remove-AutoDebloatEntry {
    Remove-ItemProperty -Path $autoRunKey -Name $autoRunName -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $autoJs -Force -ErrorAction SilentlyContinue
    if (Test-Path $optionsFile) { $o = Get-Options; Save-Options $o.PerfFix $o.DisableKeybinds $false }
}

function Set-AutoDebloat([bool]$on) {
    if (-not $on) { Remove-AutoDebloatEntry; Write-Host "background sign-in check: off"; return }
    try {
        $o = Get-Options
        New-Item -ItemType Directory -Path (Split-Path $autoJs) -Force | Out-Null
        $ps = $target.Replace('\', '/')
        $js = 'new ActiveXObject("WScript.Shell").Run(''' + $hostPrefix + 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ps + '" -Background'', 0, false);'
        Set-Content -LiteralPath $autoJs -Value $js -Encoding Unicode
        $cmd = '"' + (Join-Path $env:WINDIR "System32\wscript.exe") + '" //E:JScript //Nologo "' + $autoJs + '"'
        New-ItemProperty -Path $autoRunKey -Name $autoRunName -Value $cmd -PropertyType String -Force | Out-Null
        Save-Options $o.PerfFix $o.DisableKeybinds $true
        Write-Host "background sign-in check: on"
    } catch {
        $null = Show-Message "Could not switch the background check on: $($_.Exception.Message)" 16
    }
}

# ---- Optional performance fix by k3rnelpan1c5750 (version.dll + config.ini) ----
# Both files must sit in Discord's app-* folder. Every Discord update makes a new app-* folder, so on every
# run (the desktop shortcut, or Debloat now) they are put into the newest one again. They are only downloaded
# when there is no good copy in $fixDir. Settings are kept in %APPDATA%\Discord Debloater\options.json.
# The Discord settings this tool sets. One list, used by the debloat and by Remove (which puts them back).
function Get-DebloatSettings {
    @{
        "SKIP_HOST_UPDATE"           = $false
        "DEVELOPER_MODE"             = $true
        "enableHardwareAcceleration" = $enableHWAccel
        "MINIMIZE_TO_TRAY"           = $true
        "OPEN_ON_STARTUP"            = $false
        "START_MINIMIZED"            = $false
        "IS_MAXIMIZED"               = $true
        "IS_MINIMIZED"               = $false
        "debugLogging"               = $false
    }
}

# Puts back only the settings this tool changed, to the values they had in the saved original.
# Anything else you changed in Discord since then stays as it is.
function Restore-DiscordSettings {
    $backup       = Join-Path (Split-Path $optionsFile) "settings.original.json"
    $settingsFile = Join-Path $roamingAppData "settings.json"
    if (-not (Test-Path $backup) -or -not (Test-Path $settingsFile)) {
        Write-Info "No saved original settings.json, settings left as they are"
        return
    }
    $orig = Get-Content -LiteralPath $backup -Raw -Encoding UTF8 | ConvertFrom-Json
    $cur  = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $orig -or -not $cur) { Write-Info "settings.json is empty, nothing to restore"; return }
    foreach ($k in (Get-DebloatSettings).Keys) {
        if ($orig.PSObject.Properties.Name -contains $k) {
            $cur | Add-Member -NotePropertyName $k -NotePropertyValue $orig.$k -Force
        } else {
            $cur.PSObject.Properties.Remove($k)
        }
    }
    [System.IO.File]::WriteAllText($settingsFile, ($cur | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
    Write-Ok "Discord settings put back to how they were"
}

function Get-Options {
    $o = [PSCustomObject]@{ PerfFix = $false; DisableKeybinds = $false; AutoDebloat = $false; QuietHelpers = $false; Client = "" }
    try {
        if (Test-Path $optionsFile) {
            $j = Get-Content -LiteralPath $optionsFile -Raw | ConvertFrom-Json
            if ($j.PerfFix -eq $true)         { $o.PerfFix = $true }
            if ($j.DisableKeybinds -eq $true) { $o.DisableKeybinds = $true }
            if ($j.AutoDebloat -eq $true)     { $o.AutoDebloat = $true }
            if ($j.QuietHelpers -eq $true)    { $o.QuietHelpers = $true }
            if (@("classic", "phoenix") -contains [string]$j.Client) { $o.Client = [string]$j.Client }
        }
    } catch {}
    $o
}

function Save-Options($perfFix, $disableKeybinds, $autoDebloat = $null, $quietHelpers = $null, $client = $null) {
    try {
        $cur   = Get-Options
        $auto  = if ($null -eq $autoDebloat)  { $cur.AutoDebloat }  else { [bool]$autoDebloat }    # not given: keep it
        $quiet = if ($null -eq $quietHelpers) { $cur.QuietHelpers } else { [bool]$quietHelpers }
        $cl    = if ($null -eq $client) { $cur.Client } else { [string]$client }
        New-Item -ItemType Directory -Path (Split-Path $optionsFile) -Force | Out-Null
        [PSCustomObject]@{ PerfFix = [bool]$perfFix; DisableKeybinds = [bool]$disableKeybinds; AutoDebloat = [bool]$auto; QuietHelpers = [bool]$quiet; Client = $cl } |
            ConvertTo-Json | Set-Content -LiteralPath $optionsFile -Encoding UTF8
    } catch {}
}

# $true when the exe is a 64-bit program (the fix DLL is 64-bit, so it must not go next to a 32-bit Discord)
function Test-Exe64($exe) {
    try {
        $fs = [System.IO.File]::OpenRead($exe)
        try { $buf = New-Object byte[] 1024; [void]$fs.Read($buf, 0, 1024) } finally { $fs.Close() }
        $pe = [BitConverter]::ToInt32($buf, 0x3C)
        return ([BitConverter]::ToUInt16($buf, $pe + 4) -eq 0x8664)
    } catch { return $false }
}

# $true when the DLL at $path is the one we expect (always $true when the hash check is switched off)
function Test-PerfFixDll($path) {
    if (-not (Test-Path $path)) { return $false }
    if (-not $perfFixDllSha256) { return $true }
    (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ieq $perfFixDllSha256
}

# Makes sure version.dll and config.ini are in $fixDir: kept from an earlier run, otherwise downloaded.
# Returns $true when both are there and the DLL is the expected file.
function Get-PerfFixFiles {
    $dll = Join-Path $fixDir "version.dll"
    $ini = Join-Path $fixDir "config.ini"
    if ((Test-PerfFixDll $dll) -and (Test-Path $ini)) { return $true }
    try {
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = "SilentlyContinue"
        New-Item -ItemType Directory -Path $fixDir -Force | Out-Null
        $tmpDll = Join-Path $env:TEMP "dd-version.dll"
        $tmpIni = Join-Path $env:TEMP "dd-config.ini"
        Write-Info "Downloading the performance fix..."
        Invoke-WebRequest -Uri $perfFixDllUrl -OutFile $tmpDll -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        Invoke-WebRequest -Uri $perfFixIniUrl -OutFile $tmpIni -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
        if (-not (Test-PerfFixDll $tmpDll)) { throw "the downloaded version.dll is not the expected file (its hash is different), so it is not used" }
        if ((Get-Content -LiteralPath $tmpIni -Raw) -notmatch '\[Settings\]') { throw "the downloaded config.ini does not look right" }
        Copy-Item -LiteralPath $tmpDll -Destination $dll -Force
        Copy-Item -LiteralPath $tmpIni -Destination $ini -Force
        Remove-Item -LiteralPath $tmpDll, $tmpIni -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        Write-Warn "Could not get the performance fix files: $($_.Exception.Message)"
        return $false
    }
}

# Put the fix into the newest app folder (or take it out again when it is switched off)
function Update-PerfFix($appPath) {
    $opt = Get-Options
    $dll = Join-Path $appPath "version.dll"
    $ini = Join-Path $appPath "config.ini"

    if (-not $opt.PerfFix) {
        # switched off: take it out again, but only if that DLL is exactly the one we use
        if ($perfFixDllSha256 -and (Test-Path $dll) -and (Test-PerfFixDll $dll)) {
            Remove-Item -LiteralPath $dll, $ini -Force -ErrorAction SilentlyContinue
            Write-Ok "Performance fix removed"
        }
        return
    }
    if (-not (Test-Exe64 (Join-Path $appPath "Discord.exe"))) { Write-Warn "Performance fix skipped: this Discord is 32-bit, the fix is 64-bit only."; return }
    if (-not (Get-PerfFixFiles)) { return }
    try {
        Copy-Item -LiteralPath (Join-Path $fixDir "version.dll") -Destination $dll -Force
        # RawInputMode 1 stops Discord's global keybinds (push-to-talk), 0 leaves them alone
        $mode = if ($opt.DisableKeybinds) { 1 } else { 0 }
        $text = [System.IO.File]::ReadAllText((Join-Path $fixDir "config.ini")) -replace '(?m)^RawInputMode=\d+', "RawInputMode=$mode"
        [System.IO.File]::WriteAllText($ini, $text)   # UTF-8 without BOM
        $keys = if ($opt.DisableKeybinds) { "keybinds off" } else { "keybinds kept" }
        Write-Ok "Performance fix applied to $(Split-Path $appPath -Leaf) ($keys)"
        $script:perfApplied = $true
        $script:perfAppPath = $appPath
    } catch {
        Write-Warn "Performance fix failed: $($_.Exception.Message)"
    }
}

# Safety net for the performance fix. After Discord was started with the fix in its folder, watch for a minute:
# if Discord crashes, or never starts at all, turn the fix off and open Discord without it. Only crashes (the
# Windows "Application Error" event for Discord.exe) are looked at, not Discord closing, so Discord restarting
# itself for an update or you quitting it quickly can never trigger this.
function Watch-PerfFixStart {
    $hasFix    = [bool]($script:perfApplied -and $script:perfAppPath)
    $hasBackup = [bool](Get-BackupInfo)
    if (-not $hasFix -and -not $hasBackup) { return }

    $t0 = Get-Elapsed
    $since = Get-Date   # only for the Windows event log
    $seen = $false
    $problem = $null
    $tick = 0
    while ((Get-Elapsed) - $t0 -lt 60) {
        Start-SleepUi 1
        $tick++
        if (Get-Process -Name "Discord" -ErrorAction SilentlyContinue) { $seen = $true }
        if (($tick % 3) -eq 0) {
            # a crash: Windows logs an "Application Error" for Discord.exe (searched every 3 seconds, it is the slow part)
            $crash = Get-WinEvent -FilterHashtable @{ LogName = "Application"; Id = 1000; StartTime = $since } -MaxEvents 20 -ErrorAction SilentlyContinue |
                Where-Object { $_.Properties.Count -gt 0 -and [string]$_.Properties[0].Value -like "Discord*" } | Select-Object -First 1
            if ($crash) { $problem = "Discord crashed"; break }
        }
        if (-not $seen -and (Get-Elapsed) - $t0 -ge 30 -and -not (Get-DiscordUpdater)) { $problem = "Discord did not start"; break }
    }

    if (-not $problem) {
        # Discord ran fine for a minute: what the debloat moved aside is not needed any more
        if ($seen -and $hasBackup) { Clear-Backup; Write-Ok "Discord started fine, so the backup of the deleted files was removed" }
        return
    }

    # Something is wrong: take back what the debloat did, then open Discord again
    $what = @()
    Get-Process -Name "Discord" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-SleepUi 2
    if ($hasFix) {
        Write-Warn "$problem with the performance fix on, turning the fix off"
        $opt = Get-Options
        Save-Options $false $opt.DisableKeybinds
        Update-PerfFix $script:perfAppPath    # fix is off now, so this takes the files out again
        $what += "the performance fix was turned off"
    }
    if ($hasBackup) {
        Write-Warn "$problem, putting the deleted languages and modules back"
        $info = Get-BackupInfo
        $n = [int](Restore-DebloatBackup | Select-Object -Last 1)
        if ($info) { Set-PausedApp $info.App }
        $what += "the deleted languages and modules were put back ($n items)"
    }
    Start-Discord

    $text = "$problem right after the debloat, so " + ($what -join " and ") + ", and Discord was opened again.`n`n"
    if ($hasFix)    { $text += "You can tick `"Performance fix`" again in the Discord Debloater window to try it again.`n`n" }
    if ($hasBackup) { $text += "Debloating is paused for this Discord version. Click Debloat now in the window to turn it back on.`n`n" }
    $text += "Log: $env:TEMP\Discord-Debloater.log"
    $null = Show-Message $text 48
}

# Sets $script:status to: done, installed, install-failed, no-discord (not installed, and the answer was no) or skipped. Throws when it has to stop.
# -NoAsk: close Discord without asking (used right after the first login, see Invoke-FirstRun)
# Discord is never downloaded without asking. $true = yes, install it.
function Confirm-DiscordInstall {
    (Show-Message "Discord isn't installed on this PC.`n`nDownload and install it now? You get the newest version, straight from Discord." (4 + 32)) -eq 6
}

# -AskedInstall: the user has already said yes to installing Discord
function Invoke-Debloat([switch]$NoAsk, [switch]$Explicit, [switch]$AskedInstall) {
    $script:status = $null

    # A pinned Discord icon opens Discord directly. Point it at this debloater first thing, so one run is
    # enough even if you answer "no" to restarting Discord below.
    if (-not $Background) {
        try { Update-PinnedDiscordShortcuts } catch { Write-Warn "Taskbar shortcut check failed: $($_.Exception.Message)" }
    }

    # Discord has to be closed to clean it, so ask first when it is open
    $restart = $false
    $script:closedDiscord = $false
    if (Get-Process -Name "Discord" -ErrorAction SilentlyContinue) {
        if ($Background) { throw "Discord was opened in the meantime, so nothing is touched" }
        if (-not $NoAsk) {
            $answer = Show-Message "Discord is already running.`n`nRestart it now to debloat it?`n(Discord closes and reopens, so you will leave any voice call.)" (4 + 32 + 256)
            if ($answer -ne 6) { $script:status = "skipped"; return }
        }
        $restart = $true
    }
    if ($script:useUi) { Show-Progress 0 "Starting..." }

    # ---- Install Discord if it isn't there ----
    if (-not (Test-DiscordInstalled)) {
        Write-Warn "Discord was not detected, installing it first..."
        # Discord Phoenix keeps its data (accounts, clips) inside Discord's folder, and that folder is wiped below.
        # With Phoenix there the install is only incomplete, not missing, so nothing is wiped.
        if ((@(Get-PhoenixFolders).Count -gt 0) -or (Test-Path (Join-Path $discordRoot "phoenix"))) {
            throw "Some Discord Phoenix files were found, but Discord itself looks incomplete. Nothing was wiped. Reinstall Discord from discord.com/download, open it once, then try again."
        }
        if (-not $AskedInstall -and -not (Confirm-DiscordInstall)) { $script:status = "no-discord"; return }
        $stamp = Join-Path $env:TEMP "Discord-Debloater-reinstall.stamp"
        if ((Test-Path $stamp) -and ([Math]::Abs(((Get-Date) - (Get-Item $stamp).LastWriteTime).TotalMinutes) -lt 15)) {
            throw "Discord was reinstalled a few minutes ago and is still not detected, so it is not wiped again. Install it from discord.com/download, open it once, then try again."
        }
        Set-Content -LiteralPath $stamp -Value (Get-Date).ToString()
        Clear-DiscordLeftovers
        if (Install-Discord) {
            Remove-Item -LiteralPath $stamp -Force -ErrorAction SilentlyContinue
            Write-Ok "Discord installed"
            # let Discord's installer finish creating its own shortcuts before ours is put in their place
            for ($i = 0; $i -lt 60 -and (Get-Process -Name "DiscordSetup" -ErrorAction SilentlyContinue); $i++) { Start-SleepUi 1 }
            Start-SleepUi 3
            if (Test-Path $target) {
                Remove-OriginalDiscordShortcuts
                if (-not (Test-Path (Get-OurShortcutPath))) { New-OurShortcut }
            }
            Start-Discord   # the installer may already have opened it; Discord only runs once
            $script:status = "installed"
        } else {
            if ((Test-Path $target) -and -not (Test-Path (Get-OurShortcutPath))) { New-OurShortcut }
            $script:status = "install-failed"
        }
        return
    }

    # ---- 1) Wait until Discord is not updating ----
    Write-Step 1 "Checking that Discord is not updating"
    $deadline   = (Get-Elapsed) + $maxWaitSeconds
    $lastReason = ""
    while ($true) {
        $reason = Get-DiscordBusyReason
        if (-not $reason) { break }
        if ((Get-Elapsed) -gt $deadline) {
            throw "Discord still looks busy after $([int]($maxWaitSeconds / 60)) minutes ($reason). Try again later."
        }
        if ($reason -ne $lastReason) {
            Write-Info "Discord is updating ($reason), waiting..."
            $lastReason = $reason
        }
        # Scan again in 2 seconds; until then the countdown ticks from the clock
        $next = (Get-Elapsed) + 2
        while ((Get-Elapsed) -lt $next) {
            $left = Get-QuietLeft
            if ($script:lastWrite -and ($left -le 0)) { break }
            if ($script:useUi) {
                if ($left -gt 0) {
                    Show-Progress ((($quietSeconds - $left) * 100.0) / $quietSeconds) "Waiting for Discord to finish writing files... ${left}s"
                } else {
                    Show-Progress -1 "Waiting for Discord to finish updating..."
                }
            }
            Start-SleepUi 0.25
        }
    }
    Write-Ok "Discord is idle, safe to continue"

    # ---- 2) Make sure Discord itself is closed ----
    Write-Step 2 "Making sure Discord is closed"
    $running = Get-Process -Name "Discord" -ErrorAction SilentlyContinue
    if ($running) {
        if (-not $restart) { throw "Discord was opened while waiting. Close it and try again." }
        Write-Info "Closing Discord..."
        $running | Stop-Process -Force -ErrorAction SilentlyContinue
        $script:closedDiscord = $true
        Start-SleepUi 2
        if (Get-DiscordUpdater) { throw "Updater started again. Try again later." }
    }
    Write-Ok "Discord is closed"
    # Phoenix helpers: switched off when the option is on, given back when it is off
    $quiet = [bool](Get-Options).QuietHelpers
    try {
        $changed = [int](Update-PhoenixHelpers $quiet | Select-Object -Last 1)
        if ($changed -gt 0) {
            if ($quiet) { Write-Ok "Phoenix helpers switched off ($changed file(s))" } else { Write-Ok "Phoenix helpers given back ($changed file(s))" }
        }
    } catch { Write-Warn "Phoenix helpers: $($_.Exception.Message)" }
    if (-not $Background -and (Test-Path -LiteralPath $script:explorerPending)) {   # a taskbar refresh that was waiting for Discord to close
        try { Update-PinnedDiscordShortcuts } catch { Write-Warn "Taskbar shortcut check failed: $($_.Exception.Message)" }
    }

    # ---- 3) Find the newest app-* folder ----
    Write-Step 3 "Locating the newest app folder"
    $app = Get-DiscordAppFolder
    $phoenixOnly = $false
    $script:phoenixOnly = $false
    if (-not $app) {
        # no classic app folder is fine when only Discord Phoenix is installed: there is just nothing to clean
        if (@(Get-PhoenixFolders).Count -eq 0) { throw "No app-* folder with a Discord.exe found in $discordRoot" }
        $phoenixOnly = $true
        $script:phoenixOnly = $true
        $appPath = $null
        $sizeBefore = [long]0
        Write-Info "Only Discord Phoenix is installed, so there is no classic app folder to clean"
    } else {
        $appPath = $app.FullName
        Write-Ok "Using $($app.Name) (older app-* folders are left untouched)"
        $sizeBefore = Get-FolderSize $appPath
    }

    # ---- 4) Remove unused locales and modules ----
    Write-Step 4 "Removing unused locales and modules"
    if ($phoenixOnly) {
        Write-Info "Nothing to clean in a Phoenix-only install"
    } elseif ((Get-PausedApp) -eq $app.Name -and -not $Explicit) {
        Write-Info "Debloating $($app.Name) is paused because you undid it. Click Debloat now to turn it back on."
    } else {
        Clear-PausedApp
        Start-Backup $app.Name
        Remove-Except (Join-Path $appPath "locales") @($keepLocale) "locales" $false (Join-Path $undoDir "locales")
        Remove-Except (Join-Path $appPath "modules") $keepModules "modules" $true (Join-Path $undoDir "modules")
    }

    # ---- 5) Startup entry + desktop shortcut ----
    Write-Step 5 "Cleaning startup entry and shortcuts"
    $regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
    if (Get-ItemProperty -Path $regPath -Name "Discord" -ErrorAction SilentlyContinue) {
        Remove-ItemProperty -Path $regPath -Name "Discord" -Force
        Write-Ok "Startup entry removed"
    }
    # Only touch shortcuts once the debloater is installed, so you never end up with no shortcut at all
    if (Test-Path $target) {
        Remove-OriginalDiscordShortcuts
        if (-not (Test-Path (Get-OurShortcutPath))) {
            New-OurShortcut
            Write-Ok "Restored the `"$shortcutName`" shortcut"
        }
        Lock-OurShortcut   # an older install made it without the lock
    }
    Write-Ok "Startup and shortcuts are clean"

    # ---- 6) settings.json ----
    Write-Step 6 "Updating settings.json"
    $settingsFile = Join-Path $roamingAppData "settings.json"
    if (Test-Path $settingsFile) {
        try {
            # Keep the original once, so Remove can put these settings back
            $settingsBackup = Join-Path (Split-Path $optionsFile) "settings.original.json"
            if (-not (Test-Path $settingsBackup)) {
                New-Item -ItemType Directory -Path (Split-Path $settingsBackup) -Force | Out-Null
                Copy-Item -LiteralPath $settingsFile -Destination $settingsBackup -Force
                Write-Info "Original settings.json saved (Remove puts it back)"
            }
            $json = Get-Content -LiteralPath $settingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not $json) { $json = [PSCustomObject]@{} }
            $toSet = Get-DebloatSettings
            foreach ($k in $toSet.Keys) { $json | Add-Member -NotePropertyName $k -NotePropertyValue $toSet[$k] -Force }
            # UTF-8 without BOM so Discord can parse it
            [System.IO.File]::WriteAllText($settingsFile, ($json | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
            Write-Ok "settings.json updated"
        } catch {
            Write-Warn "settings.json update failed: $($_.Exception.Message)"
        }
    } else {
        Write-Info "settings.json not found (start Discord once to create it)"
    }

    if ($phoenixOnly) {
        $script:freed = [long]0
    } else {
        $script:freed = [Math]::Max([long]0, $sizeBefore - (Get-FolderSize $appPath))
        Update-PerfFix $appPath
    }
    $script:status = "done"
}

# The login screen's window title has no page name (it reads " - Discord"); once you are in, Discord puts
# the page into the title ("Friends - Discord" and so on). No window title at all (hidden in the tray)
# counts as logged in.
function Test-DiscordLoggedIn {
    $titles = @(Get-Process -Name "Discord" -ErrorAction SilentlyContinue | ForEach-Object { $_.MainWindowTitle } | Where-Object { $_ })
    if ($titles.Count -eq 0) { return $true }
    [bool]($titles | Where-Object { ($_.Trim() -notmatch '^(-\s*)?Discord$') -and -not (Test-UpdaterTitle $_) })
}

# The quiet run at sign-in (see Set-AutoDebloat). Only acts when it is switched on, Discord is installed and closed,
# and a debloat would actually delete something. Never asks, never shows a window, never starts Discord.
function Invoke-Background {
    if (-not (Get-Options).AutoDebloat) { Write-Host "background: switched off"; return }
    Clear-StaleBackup
    if (-not (Test-Path $target) -or -not (Test-DiscordInstalled)) { Write-Host "background: the debloater or Discord is not installed"; return }
    try { [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = "BelowNormal" } catch {}
    Start-Sleep -Seconds 30   # let Windows finish signing in first
    if (Test-DiscordOpen) { Write-Host "background: Discord is open, so nothing is touched"; return }
    $plan = Get-DebloatPlan
    if (-not $plan -or -not $plan.Work) { Write-Host "background: Discord is already clean"; return }
    if ((Get-PausedApp) -eq $plan.App) { Write-Host "background: debloating is paused for $($plan.App) (undone)"; return }
    # a debloat started from the shortcut is doing this already
    $other = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { ($_.CommandLine -like "*-Launch*") -and $_.CreationDate -and ([Math]::Abs(((Get-Date) - $_.CreationDate).TotalMinutes) -lt 10) })
    if ($other.Count -gt 0) { Write-Host "background: a debloat from the shortcut is already running"; return }
    Write-Host "background: debloating $($plan.App) (about $(Format-Size $plan.Bytes))"
    try { Invoke-Debloat -NoAsk } catch { $script:status = "stopped"; Write-Warn "background: stopped, $($_.Exception.Message)" }
    if ($script:status -eq "done") { Write-Ok "background: done, freed $(Format-Size $script:freed)" }
}

# Waits until you are logged in, all modules the debloat keeps are downloaded and nothing has been written
# for $quietSeconds seconds. Shows what it is waiting for, with a countdown at the end.
# Gives up after 15 minutes, or when Discord (or the GUI window) is closed.
function Wait-FirstRun {
    if ($script:mainForm) { $script:busy = $false }   # the window may be closed while waiting
    $total    = @($keepModules).Count
    $deadline = (Get-Elapsed) + 900
    $ready    = $false
    while ((Get-Elapsed) -lt $deadline) {
        if ($script:mainForm -and -not $script:mainForm.Visible) { break }                # window closed
        if (-not (Get-Process -Name "Discord" -ErrorAction SilentlyContinue)) { break }   # Discord closed

        $have = 0
        $app  = Get-DiscordAppFolder
        if ($app) {
            $modulesDir = Join-Path $app.FullName "modules"
            foreach ($m in $keepModules) {
                $dir = Get-ChildItem -LiteralPath $modulesDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "$m-*" } | Select-Object -First 1
                if ($dir -and (Get-ChildItem -LiteralPath $dir.FullName -ErrorAction SilentlyContinue | Select-Object -First 1)) { $have++ }
            }
        }

        if (-not (Test-DiscordLoggedIn)) {
            Show-Progress ((70.0 * $have) / $total) "Log in to Discord to continue (modules $have/$total)..."
        } elseif ($have -lt $total) {
            Show-Progress ((70.0 * $have) / $total) "Log in to Discord if you haven't yet (modules $have/$total)..."
        } else {
            if (-not (Get-DiscordBusyReason)) { $ready = $true; break }
            if ($script:lastWrite) {
                # count down from the clock until the next check, so the number never skips
                $next = (Get-Elapsed) + 2
                while ((Get-Elapsed) -lt $next) {
                    $left = Get-QuietLeft
                    if ($left -le 0) { break }
                    Show-Progress (70 + (30.0 * ($quietSeconds - $left) / $quietSeconds)) "Almost done, debloating in ${left}s..."
                    Start-SleepUi 0.25
                }
                continue
            }
            Show-Progress -1 "Discord is still downloading its files, please wait..."
        }
        Start-SleepUi 1
    }
    if ($script:mainForm) { $script:busy = $true }
    $ready
}

# After we installed Discord: wait for the login and the module download, then debloat and reopen it,
# so nobody has to start it a second time. Sets $script:status like Invoke-Debloat, or "first-run-skipped".
function Invoke-FirstRun {
    Write-Info "Log in to Discord. Once it has loaded it is debloated and reopened automatically."
    Close-Progress
    $script:cornerWindow = $true    # small status window in the corner, so Discord's login screen stays free
    $ok = Wait-FirstRun
    Close-Progress
    $script:cornerWindow = $false
    if (-not $ok) { $script:status = "first-run-skipped"; return }
    try {
        Invoke-Debloat -NoAsk
        if ($script:status -eq "done") {
            Show-Progress 100 "Starting Discord..."
            Start-Discord
            Start-SleepUi 1
            if ($Launch) { Close-Progress; Watch-PerfFixStart }
        }
    } catch {
        $script:status = "stopped"
        $script:err    = $_.Exception.Message
        if (-not (Get-Process -Name "Discord" -ErrorAction SilentlyContinue)) { Start-Discord }
    }
}

# Desktop shortcut run: debloat, then open Discord. It never gets in the way: if anything stops, Discord just opens.
function Invoke-Launch {
    Clear-StaleBackup
    Start-UpdateCheck   # in the background; the answer shows in the small window and is announced at the very end
    try { Invoke-Debloat } catch { $script:err = $_.Exception.Message; $script:status = "stopped"; Write-Warn "Stopped: $($script:err)" }
    switch ($script:status) {
        "installed" {
            for ($i = 0; $i -lt 30 -and -not (Get-Process -Name "Discord" -ErrorAction SilentlyContinue); $i++) {
                Show-Progress -1 "Starting Discord..."
                Start-SleepUi 1
            }
            Close-Progress
            if (-not (Get-Process -Name "Discord" -ErrorAction SilentlyContinue)) {
                $null = Show-Message "Discord was installed but did not start. Try opening it from the Start menu once. If that fails too, reinstall it from discord.com/download.`n`nLog: $env:TEMP\Discord-Debloater.log" 48
            } else {
                Invoke-FirstRun
            }
        }
        "install-failed" {
            Close-Progress
            $null = Show-Message "Discord could not be downloaded or installed automatically. Your browser will download the installer instead. Run it, then use this shortcut again.`n`nLog: $env:TEMP\Discord-Debloater.log" 48
            Start-Process $discordDownloadUrl
        }
        "no-discord" { }   # asked, and the answer was no: nothing to open
        "done" {
            Show-Progress 100 "Starting Discord..."
            Start-Discord
            Start-SleepUi 1
            Close-Progress
            Watch-PerfFixStart   # only does anything when the performance fix is on
        }
        "stopped" {
            Start-Discord
            $null = Show-Message "Discord was opened without debloating:`n$($script:err)`n`nLog: $env:TEMP\Discord-Debloater.log" 48
        }
        default { Start-Discord }   # skipped
    }
    Close-Progress

    # In case the answer was not there yet: read it now (waits 1.5 seconds at most). The pop-up starts by itself.
    Complete-UpdateCheck -Wait
}

# ---------------- Main window ----------------
function New-Label($parent, [string]$text, [int]$x, [int]$y, $color, [single]$size = 9, [bool]$bold = $false) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text      = $text
    $l.AutoSize  = $true
    $l.Location  = New-Object System.Drawing.Point($x, $y)
    $l.ForeColor = $color
    $style = if ($bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    $l.Font = New-Object System.Drawing.Font("Segoe UI", $size, $style)
    $parent.Controls.Add($l)
    $l
}

# One option: a card with a coloured edge, a button, a coloured note next to it and a short description. Returns the button.
function New-Card($parent, [int]$y, [string]$title, [string]$tag, $tagColor, [string]$desc, $accent = $null) {
    $p = New-Object System.Windows.Forms.Panel
    $p.Location  = New-Object System.Drawing.Point(20, $y)
    $p.Size      = New-Object System.Drawing.Size(440, 88)
    $p.BackColor = $script:cCard
    $parent.Controls.Add($p)

    if ($accent) {
        $edge = New-Object System.Windows.Forms.Panel
        $edge.Dock      = "Left"
        $edge.Width     = 4
        $edge.BackColor = $accent
        $p.Controls.Add($edge)
    }

    $b = New-Object System.Windows.Forms.Button
    $b.Text      = $title
    $b.Location  = New-Object System.Drawing.Point(18, 14)
    $b.Size      = New-Object System.Drawing.Size(132, 36)
    $b.FlatStyle = "Flat"
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(71, 82, 196)
    $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(60, 69, 165)
    $b.BackColor = $script:cBlurple
    $b.ForeColor = [System.Drawing.Color]::White
    $b.Font      = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $b.Cursor    = Get-SystemCursor 32649
    $p.Controls.Add($b)

    if ($tag) { $null = New-Label $p $tag 162 23 $tagColor 9 $true }
    $null = New-Label $p $desc 18 60 $script:cGray 9 $false
    $b
}

# A small flat button (secondary action): grey outline, lighter while the mouse is over it
function New-SmallButton($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [single]$size = 9) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text      = $text
    $b.Location  = New-Object System.Drawing.Point($x, $y)
    $b.Size      = New-Object System.Drawing.Size($w, $h)
    $b.FlatStyle = "Flat"
    $b.FlatAppearance.BorderColor        = [System.Drawing.Color]::FromArgb(78, 80, 88)
    $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(64, 66, 73)
    $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(52, 54, 60)
    $b.BackColor = $parent.BackColor
    $b.ForeColor = [System.Drawing.Color]::White
    $b.Font      = New-Object System.Drawing.Font("Segoe UI", $size)
    $b.Cursor    = Get-SystemCursor 32649
    $parent.Controls.Add($b)
    $b
}

function New-Check($parent, [string]$text, [int]$x, [int]$y) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text      = $text
    $c.AutoSize  = $true
    $c.Location  = New-Object System.Drawing.Point($x, $y)
    $c.ForeColor = [System.Drawing.Color]::White
    $c.Font      = New-Object System.Drawing.Font("Segoe UI", 9)
    $c.Cursor    = Get-SystemCursor 32649
    $parent.Controls.Add($c)
    $c
}

# ---- Update notice ----
# Shows a note when the newest version (from $updateUrl) is higher than this one. It only reads two lines of
# text: nothing is downloaded or run. The check runs in the background, so nothing ever waits for it.
#   GUI window:       a note at the bottom, and a pop-up every time it is opened.
#   Desktop shortcut: a note in the small window, and a pop-up every time, as soon as the answer is in.
function Set-UpdateLabel([string]$text, [string]$tone, [bool]$bold, [bool]$hand) {
    $script:updCache = @($text, $tone, $bold, $hand)   # a window created later picks this up
    if (-not $script:lblUpdate) { return }
    try {
        $color = switch ($tone) {
            "green"  { [System.Drawing.Color]::FromArgb(87, 242, 135) }
            "yellow" { [System.Drawing.Color]::FromArgb(254, 231, 92) }
            default  { [System.Drawing.Color]::FromArgb(148, 155, 164) }
        }
        $style = if ($bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
        $script:lblUpdate.Text      = $text
        $script:lblUpdate.ForeColor = $color
        $script:lblUpdate.Font      = New-Object System.Drawing.Font("Segoe UI", 8, $style)
        $script:lblUpdate.Cursor    = $(if ($hand) { Get-SystemCursor 32649 } else { Get-SystemCursor 32512 })
        $script:lblUpdate.Visible   = $true
    } catch {}
}

# Only one update pop-up open at a time, even when two runs start together (a double click, a second launch).
# The pop-up deletes this file when it is closed, so the next launch shows it again. A file that is older than
# 5 minutes is leftover from a pop-up that never closed properly and is ignored.
$popupLock = Join-Path $env:TEMP "Discord-Debloater-popup.lock"

function Test-PopupSlot {
    try {
        if ((Test-Path $popupLock) -and ([Math]::Abs(((Get-Date) - (Get-Item $popupLock).LastWriteTime).TotalSeconds) -gt 300)) { Remove-Item $popupLock -Force -ErrorAction SilentlyContinue }
        $fs = [System.IO.File]::Open($popupLock, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $fs.Close()
        return $true
    } catch { return $false }
}

# Tells the user about a newer version, every time the debloater is opened while one exists.
# The pop-up is a tiny separate script (wscript), so it shows straight away and the debloat never waits for a click.
function Show-UpdatePopup {
    if (-not $script:updateLatest -or $script:updatePopupShown) { return }
    $script:updatePopupShown = $true
    if (-not (Test-PopupSlot)) { Write-Host "update pop-up: one is already open"; return }
    $v = [string]$script:updateLatest
    $text = "A new version of Discord Debloater is available: v$v`n(you have v$version)`n`n"
    if ($script:updateLink) { $text += "Open the download page? After downloading it, click Install again."; $buttons = 4 + 64 }
    else                    { $text += "Get it from the same place you got this one, then click Install again."; $buttons = 64 }

    $wscript = Join-Path $env:WINDIR "System32\wscript.exe"
    if ((Test-Path $wscript) -and $PSCommandPath) {
        try {
            # A separate copy of this script (-Notice) shows the message window, started without any console window
            # (wscript never shows one), so the debloat never waits for a click and the window has our icon.
            $nf = Join-Path $env:TEMP "Discord-Debloater-notice.json"
            [PSCustomObject]@{ text = $text; buttons = $buttons; link = [string]$script:updateLink; lock = $popupLock } |
                ConvertTo-Json | Set-Content -LiteralPath $nf -Encoding UTF8
            $ps  = $PSCommandPath.Replace('\', '/').Replace("'", "\'")
            $nfs = $nf.Replace('\', '/').Replace("'", "\'")
            $js  = 'new ActiveXObject("WScript.Shell").Run(''' + $hostPrefix + 'powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $ps + '" -Notice -NoticeFile "' + $nfs + '"'', 0, false);'
            $file = Join-Path $env:TEMP "Discord-Debloater-update.js"
            Set-Content -LiteralPath $file -Value $js -Encoding Unicode
            Start-Process -FilePath $wscript -ArgumentList "//E:JScript //Nologo `"$file`""
            Write-Host "update pop-up: shown (v$v)"
            return
        } catch { Write-Host "update pop-up: $($_.Exception.Message)" }
    }
    # no wscript: show it here (this waits for the click)
    $answer = Show-Message $text $buttons
    Remove-Item $popupLock -Force -ErrorAction SilentlyContinue
    if ($answer -eq 6 -and $script:updateLink) { try { Start-Process $script:updateLink } catch {} }
}

function Show-UpdateNotice([string]$text) {
    $lines = @(($text -replace '^\uFEFF', '') -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $latest = $null
    if ($lines.Count -eq 0 -or -not [version]::TryParse($lines[0], [ref]$latest)) {
        Write-Host "update check: the version file is not readable"
        Set-UpdateLabel "Can't check for updates" "gray" $false $false
        return
    }
    if ($latest -le [version]$version) {
        Write-Host "update check: up to date (the file says v$latest, this is v$version)"
        Set-UpdateLabel "Up to date" "green" $false $false
        return
    }
    $link = $null
    if ($lines.Count -gt 1 -and $lines[1] -match '^https://(github\.com|raw\.githubusercontent\.com|discord\.com)/') { $link = $lines[1] }
    $script:updateLink   = $link
    $script:updateLatest = $latest
    $clickable = [bool]($link -and -not $Launch)   # only the GUI window can be clicked
    $hint = if ($clickable) { " - click to open" } else { "" }
    Set-UpdateLabel "New version v$latest available$hint" "yellow" $true $clickable
    Write-Host "update check: v$latest is available (this is v$version)"
    Show-UpdatePopup
}

# Reads the answer of the update check, once. -Wait gives a slow answer up to 1.5 seconds.
function Complete-UpdateCheck([switch]$Wait) {
    if ($script:updateDone -or -not $script:updateTask) { return }
    if ($Wait -and -not $script:updateTask.IsCompleted) { try { [void]$script:updateTask.Wait(1500) } catch {} }
    if (-not $script:updateTask.IsCompleted) { return }
    $script:updateDone = $true
    try {
        if (-not $script:updateTask.IsFaulted -and -not $script:updateTask.IsCanceled) {
            Show-UpdateNotice $script:updateTask.Result
        } else {
            Write-Host "update check: no answer"
            Set-UpdateLabel "Can't check for updates" "gray" $false $false
        }
    } catch {
        Write-Host "update check: $($_.Exception.Message)"
        Set-UpdateLabel "Can't check for updates" "gray" $false $false
    }
    try { $script:updateWc.Dispose() } catch {}
}

function Start-UpdateCheck {
    if (-not $updateUrl) { return }
    try {
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $script:updateWc = New-Object System.Net.WebClient
        $script:updateWc.Headers.Add("User-Agent", "Discord-Debloater/$version")
        # GitHub tells clients to keep this file for 5 minutes, and Windows obeys that: an old copy would be shown
        # for a while after you change it. So skip Windows' saved copy and add a changing number to the link.
        $script:updateWc.CachePolicy = New-Object System.Net.Cache.RequestCachePolicy([System.Net.Cache.RequestCacheLevel]::BypassCache)
        $script:updateWc.Headers.Add("Cache-Control", "no-cache")
        $bust = [long]((Get-Date).ToUniversalTime() - [datetime]"1970-01-01").TotalSeconds
        $script:updateDone = $false
        $script:updateTask = $script:updateWc.DownloadStringTaskAsync("${updateUrl}?t=$bust")
        if (-not $Launch) {
            # The GUI window has a message loop, so a timer looks at the answer (and gives up after ~15 seconds).
            # The shortcut run looks at it from Show-Progress and at the very end instead.
            $script:updateTicks = 0
            $script:updateTimer = New-Object System.Windows.Forms.Timer
            $script:updateTimer.Interval = 500
            $script:updateTimer.Add_Tick({
                $script:updateTicks++
                if ($script:updateTask.IsCompleted) {
                    $script:updateTimer.Stop()
                    Complete-UpdateCheck
                } elseif ($script:updateTicks -gt 30) {
                    $script:updateTimer.Stop()
                    $script:updateDone = $true
                    Write-Host "update check: no answer"
                    Set-UpdateLabel "Can't check for updates" "gray" $false $false
                }
            })
            $script:updateTimer.Start()
        }
    } catch {
        Write-Host "update check: $($_.Exception.Message)"
        Set-UpdateLabel "Can't check for updates" "gray" $false $false
    }
}

# A small dark window with read-only text
function Show-TextWindow([string]$title, [string]$text) {
    $f = New-Object System.Windows.Forms.Form
    $f.Text            = $title
    $f.ClientSize      = New-Object System.Drawing.Size(520, 440)
    $f.StartPosition   = "CenterParent"
    $f.FormBorderStyle = "FixedDialog"
    $f.MaximizeBox     = $false
    $f.MinimizeBox     = $false
    $f.BackColor       = [System.Drawing.Color]::FromArgb(30, 31, 34)
    $f.Cursor          = Get-SystemCursor 32512
    $ic = Get-AppIcon
    if ($ic) { $f.Icon = $ic }

    $t = New-Object System.Windows.Forms.TextBox
    $t.Multiline   = $true
    $t.ReadOnly    = $true
    $t.ScrollBars  = "Vertical"
    $t.BorderStyle = "None"
    $t.BackColor   = [System.Drawing.Color]::FromArgb(43, 45, 49)
    $t.ForeColor   = [System.Drawing.Color]::White
    $t.Font        = New-Object System.Drawing.Font("Consolas", 9)
    $t.Location    = New-Object System.Drawing.Point(16, 16)
    $t.Size        = New-Object System.Drawing.Size(488, 366)
    $t.Text        = $text

    $b = New-Object System.Windows.Forms.Button
    $b.Text         = "Close"
    $b.Location     = New-Object System.Drawing.Point(410, 396)
    $b.Size         = New-Object System.Drawing.Size(94, 28)
    $b.FlatStyle    = "Flat"
    $b.FlatAppearance.BorderSize = 0
    $b.BackColor    = $script:cBlurple
    $b.ForeColor    = [System.Drawing.Color]::White
    $b.Cursor       = Get-SystemCursor 32649
    $b.DialogResult = [System.Windows.Forms.DialogResult]::OK

    $f.Controls.Add($t)
    $f.Controls.Add($b)
    $f.AcceptButton = $b
    $f.CancelButton = $b
    $f.ActiveControl = $b   # so the text is not shown selected
    [void]$f.ShowDialog($script:mainForm)
    $f.Dispose()
}

# What "Debloat now" would delete, and how much that frees. Nothing is deleted here.
function Show-DebloatPreview {
    $plan = Get-DebloatPlan
    if (-not $plan) {
        if (@(Get-PhoenixFolders).Count -gt 0) { $null = Show-Message "Only Discord Phoenix is installed, so there is no classic app folder to clean." 64 }
        else { $null = Show-Message "Discord is not installed yet, so there is nothing to preview." 48 }
        return
    }
    $langs = @($plan.Items | Where-Object { $_.Kind -eq "Language" })
    $mods  = @($plan.Items | Where-Object { $_.Kind -eq "Module" })
    $langBytes = [long](($langs | Measure-Object -Property Bytes -Sum).Sum)
    $modBytes  = [long](($mods  | Measure-Object -Property Bytes -Sum).Sum)

    $l = @()
    $l += "Discord folder: $($plan.App)"
    $l += "Nothing is deleted by this preview."
    $l += ""
    $l += "LANGUAGES that would be deleted: $($langs.Count) files ($(Format-Size $langBytes))"
    $l += "   kept: $keepLocale"
    $l += ""
    $l += "MODULES that would be deleted: $($mods.Count) folders ($(Format-Size $modBytes))"
    foreach ($m in $mods) { $l += ("   {0}   {1}" -f $m.Name, (Format-Size $m.Bytes)) }
    $l += "   kept: " + (@($keepModules) -join ", ")
    $l += ""
    $l += "Frees about $(Format-Size $plan.Bytes) in total."
    if ((Get-PausedApp) -eq $plan.App) { $l += "Note: debloating is paused for this version because you undid it. Debloat now turns it back on." }
    $l += ""
    $fixText = "Performance fix: off"
    if     ($plan.Fix -eq "in place")  { $fixText = "Performance fix: already in place" }
    elseif ($plan.Fix -eq "to add")    { $fixText = "Performance fix: version.dll + config.ini would be added" }
    elseif ($plan.Fix -eq "to remove") { $fixText = "Performance fix: version.dll + config.ini would be taken out" }
    $l += $fixText
    if ($plan.Helpers.Count -gt 0) {
        $names = (@($plan.Helpers | ForEach-Object { $_.VersionInfo.FileDescription } | Select-Object -Unique) -join ", ")
        if ($plan.HelperMode -eq "off") { $l += "Phoenix helpers that would be switched off: $names" }
        else                            { $l += "Phoenix helpers that would be given back: $names" }
    }
    if ($plan.Items.Count -eq 0) { $l += ""; $l += "Discord is already clean, there is nothing to delete." }

    Show-TextWindow "Preview - what Debloat now would delete" ($l -join "`r`n")
}

# The sign-in box was clicked, or Install has just finished. The check runs the installed copy, so before Install a
# tick is only a wish: it stays ticked and is switched on by Install. Closing the window without Install changes nothing.
# Returns $true when the check is on now.
function Update-SignInCheck {
    if (-not $script:chkAuto.Checked) { Set-AutoDebloat $false; return $false }
    if (-not (Test-Path $target)) { Show-Progress 0 "Sign-in cleanup turns on when you click Install."; return $false }
    Set-AutoDebloat $true
    $entry = Get-ItemProperty -Path $autoRunKey -Name $autoRunName -ErrorAction SilentlyContinue
    if ($entry -and (Test-Path -LiteralPath $autoJs) -and (Get-Options).AutoDebloat) { return $true }
    $script:syncBoxes = $true                     # it did not work: do not leave a tick that is not true
    try { $script:chkAuto.Checked = $false } finally { $script:syncBoxes = $false }
    return $false
}

# After Remove the saved options are gone, so the boxes have to show that too
function Sync-OptionBoxes {
    $o = Get-Options
    $script:syncBoxes = $true
    try {
        $script:chkPerf.Checked    = $o.PerfFix
        $script:chkKeys.Checked    = $o.DisableKeybinds
        $script:chkAuto.Checked    = $o.AutoDebloat
        $script:chkHelpers.Checked = $o.QuietHelpers
    } finally { $script:syncBoxes = $false }
}

function Invoke-GuiInstall {
    # No Discord yet: ask, install it, then go on with the debloater. After that the window waits for the login and
    # debloats, so everything is ready in one go.
    $fresh = $false
    if (-not (Test-DiscordInstalled)) {
        if (-not (Confirm-DiscordInstall)) { Show-Progress 0 "Nothing was installed. Discord is needed first."; return }
        try { Invoke-Debloat -AskedInstall } catch { $script:status = "stopped"; $script:err = $_.Exception.Message }
        if ($script:status -ne "installed") {
            Show-Progress 0 "Discord could not be installed, so nothing was set up."
            $why = if ($script:status -eq "stopped") { $script:err } else { "Check your internet connection and try again, or install Discord yourself and then click Install." }
            $null = Show-Message "Discord could not be installed, so the debloater was not set up either.`n`n$why" 48
            return
        }
        $fresh = $true
    }
    Show-Progress -1 "Installing..."
    switch (Invoke-InstallAction) {
        "ok"       {
            $m = switch ($script:pinResult) {
                "ok"     { "Installed. The taskbar icon now goes through the debloater." }
                "no-pin" { "Installed. Pin Discord to the taskbar, then click Install again." }
                "deferred" { "Installed. Close Discord, then open it with the shortcut to finish the taskbar icon." }
                "failed" { "Installed, but the taskbar kept Discord's own icon. See the log." }
                default  { "Installed. Open Discord from the desktop shortcut or taskbar pin." }
            }
            $signIn = ""
            if ($script:chkAuto.Checked -and (Update-SignInCheck | Select-Object -Last 1)) { $signIn = "`n`nSign-in cleanup is on." }
            if ($fresh) {
                Invoke-FirstRun   # waits for the login, debloats and opens Discord again
                if ($script:status -eq "done") { $m = "Discord is installed and debloated. Open it from the desktop shortcut from now on." }
                else                           { $m = "Discord and the debloater are installed. Discord is debloated when you open it from the desktop shortcut." }
            }
            Show-Progress 100 $m
            $null = Show-Message "Install finished.`n`n$m$signIn" 64
        }
        "elevated" { Show-Progress 0 "Waiting for the administrator window..." }
        "denied"   {
            $what = if ($fresh) { "Discord was installed, but the debloater was not." } else { "Nothing was installed." }
            Show-Progress 0 "Permission denied. $what"
            $null = Show-Message "The install did not finish because permission was denied. $what`n`nClick Install to try again." 48
        }
        default    {
            Show-Progress 0 "Install failed. See %TEMP%\Discord-Debloater.log"
            $null = Show-Message "The install failed.`n`nSee the log: $env:TEMP\Discord-Debloater.log" 48
        }
    }
}

# Puts back what the last debloat removed. Debloating then stays paused for that Discord version.
function Invoke-GuiUndo {
    $info = Get-BackupInfo
    if (-not $info) { Show-Progress 0 "Nothing to undo: there is no backup of a debloat."; return }
    if (Test-DiscordOpen) {
        $answer = Show-Message "Discord is running.`n`nTo put the files back, Discord has to be closed. Close it now?" (4 + 32 + 256)
        if ($answer -ne 6) { Show-Progress 0 "Cancelled, nothing was changed."; return }
        Get-Process -Name "Discord" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-SleepUi 2
    }
    Show-Progress -1 "Putting the files back..."
    $n = [int](Restore-DebloatBackup | Select-Object -Last 1)
    Set-PausedApp $info.App
    Show-Progress 100 "Undone: $n items put back. Debloating is paused for this Discord version; Debloat now turns it back on."
}

function Copy-Diagnostics {
    try {
        [System.Windows.Forms.Clipboard]::SetText((Get-Diagnostics))
        Show-Progress 100 "Copied. Paste it into your message (your Windows user and PC name are hidden)."
    } catch {
        $null = Show-Message "Could not copy to the clipboard: $($_.Exception.Message)" 16
    }
}

function Update-UndoButton {
    $info = Get-BackupInfo
    $script:btnUndo.Enabled = [bool]$info
    $tipText = "Puts back the languages and modules the last debloat removed. Nothing to undo right now: the backup is deleted once Discord has started fine through the shortcut, after 3 days, or when Discord updates."
    if ($info) { $tipText = "Puts back the languages and modules the last debloat removed ($($info.App), $(Format-Size $info.Bytes)).`nDebloating then stays paused for that Discord version until you click Debloat now." }
    $script:tip.SetToolTip($script:btnUndo, $tipText)
}

function Invoke-GuiRemove {
    $answer = Show-Message "Remove Discord Debloater?`n`nThis will:`n- delete the `"$shortcutName`" desktop shortcut and bring Discord's own back`n- point your pinned taskbar icon back at Discord`n- take the performance fix out of Discord`n- put back the Discord settings this tool changed`n- delete $installDir`n`nDiscord itself stays. Languages and modules from the last debloat are put back if their backup is still there; older ones usually come back with Discord's next update (or reinstall Discord)." (4 + 48 + 256)
    if ($answer -ne 6) { Show-Progress 0 "Cancelled, nothing was removed."; return }
    Show-Progress -1 "Removing..."
    $result = Invoke-RemoveAction | Select-Object -Last 1   # last value only, in case anything else wrote output
    Sync-OptionBoxes
    switch ($result) {
        "ok"      { Show-Progress 100 "Removed. Discord itself was not touched." }
        "partial" {
            Show-Progress 0 "Removed, but not everything. See the message."
            $null = Show-Message ("Not everything could be removed:`n- " + ($script:removeLeft -join "`n- ")) 48
        }
        default   { Show-Progress 0 "Cancelled, nothing was removed." }
    }
}

function Invoke-GuiDebloat {
    try {
        Invoke-Debloat -Explicit
        if ($script:status -eq "installed") { Invoke-FirstRun }
    } catch { $script:status = "stopped"; $script:err = $_.Exception.Message }
    # Discord was open and we closed it, so it is opened again (after a first run Invoke-FirstRun has done that)
    $reopened = $false
    if ($script:closedDiscord -and (@("done", "stopped") -contains $script:status) -and -not (Test-DiscordOpen)) { Start-Discord; $reopened = $true }
    switch ($script:status) {
        "done"              {
            $end = if ($reopened -or (Test-DiscordOpen)) { "Discord is opening again." } else { "You can start Discord now." }
            if ($script:phoenixOnly) { Show-Progress 100 "Done. Phoenix only, so no classic files to clean. $end" }
            else                     { Show-Progress 100 "Done - $(Format-Size $script:freed) removed. $end" }
        }
        "first-run-skipped" { Show-Progress 0 "Installed, not debloated yet. Log in, then click Debloat now." }
        "install-failed" { Show-Progress 0 "Could not install Discord. Get it from discord.com/download" }
        "no-discord"     { Show-Progress 0 "Discord isn't installed, so there is nothing to debloat." }
        "skipped"        { Show-Progress 0 "Cancelled. Discord is still open, nothing was changed." }
        default          { Show-Progress 0 "Stopped: $($script:err)" }
    }
}

# Runs one action while the buttons are locked (the window stays alive through DoEvents in Show-Progress)
function Invoke-GuiAction($what) {
    $script:busy = $true
    $script:btnInstall.Enabled = $false
    $script:btnDebloat.Enabled = $false
    $script:btnRemove.Enabled  = $false
    $script:btnPreview.Enabled = $false
    $script:btnUndo.Enabled    = $false
    try {
        switch ($what) {
            "install" { Invoke-GuiInstall }
            "remove"  { Invoke-GuiRemove }
            "undo"    { Invoke-GuiUndo }
            default   { Invoke-GuiDebloat }
        }
    } catch {
        Show-Progress 0 "Error: $($_.Exception.Message)"
    } finally {
        $script:btnInstall.Enabled = $true
        $script:btnDebloat.Enabled = $true
        $script:btnRemove.Enabled  = $true
        $script:btnPreview.Enabled = $true
        Update-UndoButton
        $script:busy = $false
    }
}

# ---------------- Animations and the client selector ----------------
# Everything that moves is driven by ONE timer. $script:av holds the values as they are drawn right now,
# $script:tg the values they are heading to; every tick moves each value part of the way (it slows down as it
# arrives). When everything has arrived the timer stops, so nothing runs while the window sits still.
#   seg    where the highlight of the client selector is (0 = Classic, 204 = Phoenix)
#   keys   height of the keybind row (0 while the performance fix is not ticked)
#   gh     height of the group of settings that belong to the chosen client
#   slide  how far the group is still sliding in from the right after a switch

# a rounded rectangle, for the selector
function Get-RoundPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    $p
}

# less flicker while things move
function Set-DoubleBuffered($control) {
    try {
        $control.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"Instance,NonPublic").SetValue($control, $true, $null)
    } catch {}
}

# Which client Discord is set to open: Discord's own launcher_settings.toml says "phoenix" or not
function Get-DetectedClient {
    try {
        # Phoenix only counts when its program folder is really there (the setting alone is not enough)
        if (@(Get-PhoenixFolders).Count -eq 0) { return "classic" }
        $toml = Join-Path $discordRoot "launcher_settings.toml"
        if ((Test-Path -LiteralPath $toml) -and ((Get-Content -LiteralPath $toml -Raw -ErrorAction Stop) -match 'distribution\s*=\s*"phoenix"')) { return "phoenix" }
    } catch {}
    return "classic"
}

function Get-GroupHeight {
    if ($script:client -eq "phoenix") { return 62.0 }
    return (26.0 + [double]$script:tg["keys"])
}

# Puts every control where the current animated values say it belongs
function Update-OptionsLayout {
    $gh = [int][Math]::Round($script:av["gh"])
    $script:grpHost.Height  = $gh
    $script:keysClip.Height = [int][Math]::Round($script:av["keys"])
    $active = if ($script:client -eq "phoenix") { $script:grpPhoenix } else { $script:grpClassic }
    $active.Left = [int][Math]::Round($script:av["slide"])
    $script:optLine.Top = 64 + $gh + 6
    $script:chkAuto.Top = 64 + $gh + 14
    $cardH = 64 + $gh + 14 + 26 + 12
    $script:optCard.Height = $cardH
    $y = 336 + $cardH + 12
    $script:lblStatus.Top = $y
    $script:barProg.Top   = $y + 26
    $script:btnDiag.Top   = $y + 52
    $script:btnRemove.Top = $y + 52
    $h = $y + 52 + 26 + 16
    if ($script:mainForm.ClientSize.Height -ne $h) { $script:mainForm.ClientSize = New-Object System.Drawing.Size(480, $h) }
    $script:seg.Invalidate()
}

function Start-Animation {
    if ($script:animTimer -and -not $script:animTimer.Enabled) { $script:animTimer.Start() }
}

function Step-Animation {
    try {
        $moving = $false
        foreach ($k in @("seg", "keys", "gh", "slide")) {
            $d = [double]$script:tg[$k] - [double]$script:av[$k]
            if ([Math]::Abs($d) -lt 0.6) { $script:av[$k] = [double]$script:tg[$k] }
            else { $script:av[$k] = [double]$script:av[$k] + $d * 0.28; $moving = $true }
        }
        # the window fades in when it opens
        if ($script:mainForm.Opacity -lt 1) {
            $script:mainForm.Opacity = [Math]::Min(1.0, $script:mainForm.Opacity + 0.1)
            $moving = $true
        }
        Update-OptionsLayout
        if (-not $moving) { $script:animTimer.Stop() }
    } catch {
        # an animation must never get in the way: show everything as it should be and stop
        try { $script:animTimer.Stop() } catch {}
        try { $script:mainForm.Opacity = 1.0 } catch {}
        try { foreach ($k in @("seg", "keys", "gh", "slide")) { $script:av[$k] = [double]$script:tg[$k] }; Update-OptionsLayout } catch {}
    }
}

# Switches between Classic and Phoenix: the highlight slides over, the settings of that client slide in
function Set-Client([string]$name, [bool]$animate = $true) {
    if ($animate -and ($script:client -eq $name)) { return }
    $script:client = $name
    $script:grpClassic.Visible = ($name -ne "phoenix")
    $script:grpPhoenix.Visible = ($name -eq "phoenix")
    $script:tg["seg"] = $(if ($name -eq "phoenix") { 204.0 } else { 0.0 })
    $script:tg["gh"]  = Get-GroupHeight
    if ($animate) {
        $script:av["slide"] = 60.0
        $script:tg["slide"] = 0.0
        $o = Get-Options
        Save-Options $o.PerfFix $o.DisableKeybinds $o.AutoDebloat $o.QuietHelpers $name
        Start-Animation
    } else {
        foreach ($k in @("seg", "gh", "slide")) { $script:av[$k] = [double]$script:tg[$k] }
        Update-OptionsLayout
    }
}

function Show-MainWindow {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $script:cCard    = [System.Drawing.Color]::FromArgb(43, 45, 49)
    $script:cGray    = [System.Drawing.Color]::FromArgb(148, 155, 164)
    $script:cBlurple = [System.Drawing.Color]::FromArgb(88, 101, 242)
    $green = [System.Drawing.Color]::FromArgb(87, 242, 135)
    $pink  = [System.Drawing.Color]::FromArgb(235, 69, 158)
    $script:cGreen  = $green
    $script:cYellow = [System.Drawing.Color]::FromArgb(254, 231, 92)
    $white = [System.Drawing.Color]::White
    $script:busy = $false

    $f = New-Object System.Windows.Forms.Form
    $f.Text            = "$appTitle  v$version"
    $f.ClientSize      = New-Object System.Drawing.Size(480, 566)
    $f.StartPosition   = "CenterScreen"
    $f.FormBorderStyle = "FixedSingle"
    $f.MaximizeBox     = $false
    $f.BackColor       = [System.Drawing.Color]::FromArgb(30, 31, 34)
    $f.Cursor          = Get-SystemCursor 32512
    $ic = Get-AppIcon
    if ($ic) { $f.Icon = $ic }

    # ---- Header: name on the left, version and update note on the right ----
    $hdr = New-Object System.Windows.Forms.Panel
    $hdr.Location  = New-Object System.Drawing.Point(0, 0)
    $hdr.Size      = New-Object System.Drawing.Size(480, 84)
    $hdr.BackColor = [System.Drawing.Color]::FromArgb(24, 25, 28)
    $f.Controls.Add($hdr)
    $strip = New-Object System.Windows.Forms.Panel
    $strip.Dock      = "Top"
    $strip.Height    = 3
    $strip.BackColor = $script:cBlurple
    $hdr.Controls.Add($strip)
    $null = New-Label $hdr "Discord Debloater" 20 15 $white 18 $true
    $null = New-Label $hdr "by Xaros" 22 54 $pink 9 $false
    $lblVer = New-Label $hdr "v$version" 300 22 $script:cGray 9 $true
    $lblVer.AutoSize  = $false
    $lblVer.Size      = New-Object System.Drawing.Size(160, 20)
    $lblVer.TextAlign = "TopRight"

    # Update note (right side of the header): only a note, nothing is downloaded or run
    $script:lblUpdate = New-Label $hdr "Checking for updates..." 220 46 $script:cGray 8 $false
    $script:lblUpdate.AutoSize  = $false
    $script:lblUpdate.Size      = New-Object System.Drawing.Size(240, 18)
    $script:lblUpdate.TextAlign = "TopRight"
    $script:lblUpdate.Visible   = [bool]$updateUrl
    $script:lblUpdate.Add_Click({ if ($script:updateLink) { try { Start-Process $script:updateLink } catch {} } })

    # ---- Actions ----
    $null = New-Label $f "ACTIONS" 22 98 $script:cGray 8 $true
    $script:btnInstall = New-Card $f 118 "Install"     ""                                  $null  "Debloats on every launch through a `"$shortcutName`" desktop shortcut" $script:cBlurple
    $script:btnDebloat = New-Card $f 216 "Debloat now" "(run after every Discord update)" $green "One-time cleanup, nothing gets installed" $green

    # Preview: shows what Debloat now would delete, without deleting anything
    $script:btnPreview = New-SmallButton $script:btnDebloat.Parent "Preview" 350 54 76 26
    $script:btnPreview.Add_Click({
        try { Show-DebloatPreview } catch { $null = Show-Message "The preview failed: $($_.Exception.Message)" 16 }
    })

    # Undo: puts back what the last debloat removed (only possible while its backup exists)
    $script:btnUndo = New-SmallButton $script:btnDebloat.Parent "Undo" 266 54 76 26
    $script:btnUndo.Add_Click({ Invoke-GuiAction "undo" })

    # ---- Settings: pick the client, then only the settings that belong to it are shown ----
    $opt = Get-Options
    $script:client = $(if ($opt.Client) { $opt.Client } else { Get-DetectedClient })
    $script:av = @{ seg = 0.0; keys = 0.0; gh = 0.0; slide = 0.0 }
    $script:tg = @{ seg = 0.0; keys = $(if ($opt.PerfFix) { 24.0 } else { 0.0 }); gh = 0.0; slide = 0.0 }

    $null = New-Label $f "SETTINGS" 22 316 $script:cGray 8 $true
    $script:optCard = New-Object System.Windows.Forms.Panel
    $script:optCard.Location  = New-Object System.Drawing.Point(20, 336)
    $script:optCard.Size      = New-Object System.Drawing.Size(440, 160)
    $script:optCard.BackColor = $script:cCard
    $f.Controls.Add($script:optCard)

    $detected = Get-DetectedClient
    $null = New-Label $script:optCard "Which Discord do you use?  (detected: $(if ($detected -eq 'phoenix') { 'Phoenix' } else { 'Classic' }))" 16 8 $script:cGray 8 $false

    # The selector: one panel, drawn by hand so the highlight can slide
    $script:seg = New-Object System.Windows.Forms.Panel
    $script:seg.Location  = New-Object System.Drawing.Point(16, 26)
    $script:seg.Size      = New-Object System.Drawing.Size(408, 30)
    $script:seg.BackColor = $script:cCard
    $script:seg.Cursor    = Get-SystemCursor 32649
    $script:optCard.Controls.Add($script:seg)
    $script:seg.Add_Paint({
        param($s, $e)
        try {
            $g = $e.Graphics
            $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
            $w = [single]$s.Width
            $h = [single]$s.Height
            $half = $w / 2
            $track = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(30, 31, 34))
            $path = Get-RoundPath 0 0 ($w - 1) ($h - 1) 8
            $g.FillPath($track, $path)
            $path.Dispose()
            $hi = New-Object System.Drawing.SolidBrush($script:cBlurple)
            $path = Get-RoundPath ([single]$script:av["seg"] + 3) 3 ($half - 6) ($h - 7) 6
            $g.FillPath($hi, $path)
            $path.Dispose()
            $fmt = New-Object System.Drawing.StringFormat
            $fmt.Alignment     = [System.Drawing.StringAlignment]::Center
            $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
            $font  = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
            $on    = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
            $off   = New-Object System.Drawing.SolidBrush($script:cGray)
            $left  = ([double]$script:av["seg"] -lt ($half / 2))
            $g.DrawString("Classic", $font, $(if ($left) { $on } else { $off }), (New-Object System.Drawing.RectangleF(0, 0, $half, $h)), $fmt)
            $g.DrawString("Phoenix", $font, $(if ($left) { $off } else { $on }), (New-Object System.Drawing.RectangleF($half, 0, $half, $h)), $fmt)
            foreach ($d in @($track, $hi, $on, $off, $font, $fmt)) { $d.Dispose() }
        } catch {}
    })
    $script:seg.Add_MouseClick({
        param($s, $e)
        Set-Client $(if ($e.X -lt ($s.Width / 2)) { "classic" } else { "phoenix" })
    })

    # The settings of the chosen client. Both groups sit in one host that cuts off what slides in.
    $script:grpHost = New-Object System.Windows.Forms.Panel
    $script:grpHost.Location  = New-Object System.Drawing.Point(16, 64)
    $script:grpHost.Size      = New-Object System.Drawing.Size(408, 50)
    $script:grpHost.BackColor = $script:cCard
    $script:optCard.Controls.Add($script:grpHost)

    # Classic: the performance fix (version.dll + config.ini by k3rnelpan1c5750, applied on every debloat)
    $script:grpClassic = New-Object System.Windows.Forms.Panel
    $script:grpClassic.Location  = New-Object System.Drawing.Point(0, 0)
    $script:grpClassic.Size      = New-Object System.Drawing.Size(408, 70)
    $script:grpClassic.BackColor = $script:cCard
    $script:grpHost.Controls.Add($script:grpClassic)
    $script:chkPerf = New-Check $script:grpClassic "Performance fix (recommended)" 0 2
    $by = New-Label $script:grpClassic "by k3rnelpan1c5750" 0 5 $script:cGray 8 $false
    $by.AutoSize  = $false
    $by.Size      = New-Object System.Drawing.Size(150, 18)
    $by.Location  = New-Object System.Drawing.Point(258, 5)
    $by.TextAlign = "TopRight"

    # the keybind row grows out of the performance fix when it is ticked, and folds away when it is not
    $script:keysClip = New-Object System.Windows.Forms.Panel
    $script:keysClip.Location  = New-Object System.Drawing.Point(22, 26)
    $script:keysClip.Size      = New-Object System.Drawing.Size(380, 0)
    $script:keysClip.BackColor = $script:cCard
    $script:grpClassic.Controls.Add($script:keysClip)
    $script:chkKeys = New-Check $script:keysClip "Stop keybind polling (push-to-talk stops working)" 0 0
    $script:chkPerf.Checked = $opt.PerfFix
    $script:chkKeys.Checked = $opt.DisableKeybinds
    $script:chkKeys.Enabled = $opt.PerfFix
    $script:chkPerf.Add_CheckedChanged({
        $script:chkKeys.Enabled = $script:chkPerf.Checked
        if (-not $script:syncBoxes) { Save-Options $script:chkPerf.Checked $script:chkKeys.Checked }
        $script:tg["keys"] = $(if ($script:chkPerf.Checked) { 24.0 } else { 0.0 })
        $script:tg["gh"]   = Get-GroupHeight
        Start-Animation
    })
    $script:chkKeys.Add_CheckedChanged({ if ($script:syncBoxes) { return }; Save-Options $script:chkPerf.Checked $script:chkKeys.Checked })

    # Phoenix: switch off its two helper programs. Applied on the next debloat.
    $script:grpPhoenix = New-Object System.Windows.Forms.Panel
    $script:grpPhoenix.Location  = New-Object System.Drawing.Point(0, 0)
    $script:grpPhoenix.Size      = New-Object System.Drawing.Size(408, 70)
    $script:grpPhoenix.BackColor = $script:cCard
    $script:grpHost.Controls.Add($script:grpPhoenix)
    $script:chkHelpers = New-Check $script:grpPhoenix "Switch off Discord Clips and the crash reporter" 0 2
    $script:chkHelpers.Checked = $opt.QuietHelpers
    $script:chkHelpers.Add_CheckedChanged({
        if ($script:syncBoxes) { return }
        $o = Get-Options
        Save-Options $o.PerfFix $o.DisableKeybinds $o.AutoDebloat $script:chkHelpers.Checked
    })
    $hint = New-Label $script:grpPhoenix "Phoenix has very little that is safe to remove, so these two helper programs are the part that can go." 22 28 $script:cGray 8 $false
    $hint.AutoSize = $false
    $hint.Size     = New-Object System.Drawing.Size(384, 32)

    # For both clients: the quiet check at sign-in (only while Discord is closed)
    $script:optLine = New-Object System.Windows.Forms.Panel
    $script:optLine.Location  = New-Object System.Drawing.Point(16, 120)
    $script:optLine.Size      = New-Object System.Drawing.Size(408, 1)
    $script:optLine.BackColor = [System.Drawing.Color]::FromArgb(60, 62, 68)
    $script:optCard.Controls.Add($script:optLine)
    $script:chkAuto = New-Check $script:optCard "Debloat in the background at sign-in" 16 128
    $script:chkAuto.Checked = $opt.AutoDebloat
    $script:chkAuto.Add_CheckedChanged({
        if ($script:syncBoxes) { return }
        $null = Update-SignInCheck
    })

    # Hover text: what each setting does and what to watch out for
    $script:tip = New-Object System.Windows.Forms.ToolTip
    $script:tip.AutoPopDelay = 20000
    $script:tip.SetToolTip($script:chkPerf, "Adds version.dll + config.ini (by k3rnelpan1c5750) to Discord's newest app-* folder, and again after every Discord update.`nTrims Discord's memory, keeps its priority at Normal and stops it boosting its own threads.`nApplied the next time you debloat. On very weak PCs it can cause audio glitches: untick it if that happens.`nWorks with the classic client only.")
    $script:tip.SetToolTip($script:chkHelpers, "Discord Phoenix starts two small helper programs: Discord Clips (the Clips feature, about 10 MB of memory) and the crash reporter.`nThis renames them so they never start. Clips then does not work and crash reports are not sent.`nA Phoenix update brings them back, so it is repeated on every debloat. Unticking gives them back on the next debloat.`nClick Debloat now to apply the change right away.")
    $script:tip.SetToolTip($script:btnPreview, "Shows what Debloat now would delete and how much space it frees.`nNothing is deleted.")
    $script:tip.SetToolTip($script:chkAuto, "When you sign in to Windows, a quiet check looks at Discord. If Discord is closed and has been updated, it is debloated in the background.`nIt never starts Discord, never installs it, shows no window and never touches the taskbar. It shows up in Task Manager > Startup apps.`nIt runs the installed copy, so if you tick it before Install, it switches on when you click Install.")
    $script:tip.SetToolTip($script:chkKeys, "Stops Discord's constant keyboard/mouse polling (less CPU use).`nDiscord's global keybinds, including push-to-talk, do not work while this is on.")
    $script:tip.SetToolTip($script:seg, "Pick the Discord you use: its own settings are shown below.`nThis only chooses which settings you see. Which client Discord opens is set in Discord's own settings.`nSettings of the other client keep their value.")

    # ---- Status and progress (their position follows the settings card) ----
    $status = New-Label $f $(if (Test-DiscordInstalled) { "Ready." } else { "Discord isn't installed yet. Install can download it for you." }) 20 472 $script:cGray 9 $false
    $status.AutoSize     = $false
    $status.AutoEllipsis = $true
    $status.Size         = New-Object System.Drawing.Size(440, 22)
    $script:lblStatus = $status

    $bar = New-Object System.Windows.Forms.ProgressBar
    $bar.Location = New-Object System.Drawing.Point(20, 498)
    $bar.Size     = New-Object System.Drawing.Size(440, 14)
    $bar.Minimum  = 0
    $bar.Maximum  = 100
    $f.Controls.Add($bar)
    $script:barProg = $bar

    # ---- Footer: two small, quiet buttons ----
    # Copy diagnostics: version, Windows, Discord and the last log lines, for support
    $script:btnDiag = New-SmallButton $f "Copy diagnostics" 20 524 130 26 8
    $script:btnDiag.ForeColor = $script:cGray
    $script:btnDiag.Add_Click({ Copy-Diagnostics })

    # Remove is not something you press by accident: small, grey, red only when you point at it
    $script:btnRemove = New-SmallButton $f "Remove..." 350 524 110 26 8
    $script:btnRemove.ForeColor = $script:cGray
    $script:btnRemove.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(104, 42, 47)
    $script:btnRemove.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(84, 34, 38)

    Start-UpdateCheck
    $script:tip.SetToolTip($script:btnDiag, "Copies the version, Windows, Discord and the last log lines to the clipboard, to paste when you ask for help.`nYour Windows user name and PC name are replaced.")
    Clear-StaleBackup
    Update-UndoButton
    $script:tip.SetToolTip($script:btnRemove, "Takes the debloater out again: shortcuts, performance fix, the settings it changed and the Program Files folder.`nDiscord itself stays.")

    # From here on Show-Progress writes into this window
    $script:ui = [PSCustomObject]@{ Form = $f; Label = $status; Bar = $bar }
    $script:mainForm = $f

    $script:btnInstall.Add_Click({ Invoke-GuiAction "install" })
    $script:btnDebloat.Add_Click({ Invoke-GuiAction "debloat" })
    $script:btnRemove.Add_Click({ Invoke-GuiAction "remove" })
    $f.Add_FormClosing({ param($sender, $e) if ($script:busy) { $e.Cancel = $true } })

    # The chosen client's settings are shown at once (no animation yet), then the window fades in
    foreach ($c in @($f, $script:optCard, $script:grpHost, $script:grpClassic, $script:grpPhoenix, $script:keysClip, $script:seg)) { Set-DoubleBuffered $c }
    $script:av["keys"] = [double]$script:tg["keys"]
    Set-Client $script:client $false
    $f.Opacity = 0.0
    $script:animTimer = New-Object System.Windows.Forms.Timer
    $script:animTimer.Interval = 15
    $script:animTimer.Add_Tick({ Step-Animation })
    $f.Add_Load({ Start-Animation })
    $f.Add_FormClosed({ try { $script:animTimer.Stop(); $script:animTimer.Dispose() } catch {} })

    # Once the window is really open, tell the first copy (started by hand) that it can close
    $f.Add_Shown({
        Show-WindowNow $script:mainForm
        $script:mainForm.Activate()
        Start-Animation
        Write-Host "gui: window is open"
    })

    Write-Host "gui: opening window"
    [void]$f.ShowDialog()
    Write-Host "gui: window closed"
}

# ---------------- Main ----------------
if ($Notice) {   # the small copy started by the update pop-up: it only shows one message window
    $n = $null
    try { $n = Get-Content -LiteralPath $NoticeFile -Raw | ConvertFrom-Json } catch {}
    if ($n -and $n.text) {
        Set-AppIdentity
        Reset-FirstWindow
        $answer = Show-Message ([string]$n.text) ([int]$n.buttons)
        if ($n.lock) { Remove-Item -LiteralPath ([string]$n.lock) -Force -ErrorAction SilentlyContinue }
        if ($answer -eq 6 -and ([string]$n.link) -match '^https://(github\.com|raw\.githubusercontent\.com|discord\.com)/') {
            try { Start-Process ([string]$n.link) } catch {}
        }
    }
    exit 0
}

if ($RemoveFiles) {   # the administrator copy started by Remove: it only deletes the Program Files folder
    try { Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction Stop; Write-Host "removed $installDir" }
    catch { Write-Host "could not delete $installDir ($($_.Exception.Message))" }
    exit 0
}

if ($Install) {   # the administrator copy started by the Install button; the window that started it shows the result
    $r = Invoke-InstallAction | Select-Object -Last 1
    try { Set-Content -LiteralPath (Get-AdminDoneFile) -Value "$r" } catch {}
    if ($r -eq "ok") { exit 0 } else { exit 1 }
}

if ($Background) {   # the quiet check at sign-in (see Set-AutoDebloat): no window, never starts or installs Discord
    try { Invoke-Background } catch { Write-Host "background: $($_.Exception.Message)" }
    exit 0
}

Set-AppIdentity
if ($Launch -or $Hidden) { Reset-FirstWindow }

if ($Launch) {
    try { Invoke-Launch } catch {
        Close-Progress
        Start-Discord
        $null = Show-Message "Something went wrong, Discord was opened without debloating:`n$($_.Exception.Message)`n`nLog: $env:TEMP\Discord-Debloater.log" 16
    }
    exit 0
}

try { Show-MainWindow } catch {
    $null = Show-Message "The window could not be opened:`n$($_.Exception.Message)`n`nLog: $env:TEMP\Discord-Debloater.log" 16
}

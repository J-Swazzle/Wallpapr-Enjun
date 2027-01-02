#Requires -Version 5.1
<#
.SYNOPSIS
    One-shot per-monitor wallpaper changer for Task Scheduler.

.DESCRIPTION
    Picks an image from a folder for each monitor, sets it, and exits.
    Nothing stays resident between runs. Skips the run when a fullscreen/borderless
    window or a listed process has focus - foreground only, so tabbing out
    of a game lets the wallpaper cycle behind it.

    By default, each monitor uses its own shuffled deck: images are drawn
    at random without replacement until that monitor has shown every image
    in its folder once, then the deck is reshuffled. Monitors sharing a
    folder draw from independent decks, but never get the same image in
    the same run. On reshuffle, the most recent picks are pushed to the
    end of the new deck so a reshuffle does not immediately repeat them.
    -Sequential instead cycles through the folder in name order.

    Run with -List first to see monitor numbers, resolutions, current wallpapers,
    and which configured folder is assigned to each monitor.

    The order of -MonitorFolders must match the order shown by -List.

    QUICK START
      1. Run with -List to see your monitors and their order.
      2. Edit $MonitorFolders in the param() block below (marked "EDIT THIS").
      3. Run with -Test to preview picks without changing anything.
      4. Schedule it with Task Scheduler (see the README).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Set-Wallpaper.ps1 -List

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Set-Wallpaper.ps1 -Test -SkipOnAnyFullscreen

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Set-Wallpaper.ps1 -SkipOnAnyFullscreen -VerboseLogging
#>

[CmdletBinding()]
param(
    # ========================================================================
    #  EDIT THIS: your wallpaper folders (the only thing you must change)
    # ========================================================================
    # List one folder per monitor, in the SAME ORDER that -List shows your
    # monitors. Run this first to see the order and each screen's resolution:
    #
    #   powershell -NoProfile -ExecutionPolicy Bypass -File Set-Wallpaper.ps1 -List
    #
    # Rules:
    #   - Use full paths. $env:USERPROFILE expands to your user folder
    #     (C:\Users\YourName), so these defaults need no username.
    #   - Two monitors can use the same folder; they still never show the same
    #     image in the same run.
    #   - Add or remove lines so there is one line per monitor.
    #   - The default folders below are placeholders. Create them, or change
    #     them to folders that already hold your images.
    #   - Separate lines with commas, no comma after the last line.
    [string[]]$MonitorFolders = @(
        "$env:USERPROFILE\Pictures\Wallpapers\Monitor0",   # monitor [0]
        "$env:USERPROFILE\Pictures\Wallpapers\Monitor1",   # monitor [1]
        "$env:USERPROFILE\Pictures\Wallpapers\Monitor2"    # monitor [2]
    ),

    [string[]]$ImageExtensions = @('.jpg', '.jpeg', '.png', '.bmp', '.gif'),

    # Skip when one of these processes has focus (no .exe, e.g. eldenring).
    [string[]]$SkipProcessNames = @(),

    # Skip when any fullscreen/borderless window has focus.
    [switch]$SkipOnAnyFullscreen,

    # Skip while on battery power.
    [switch]$SkipOnBattery,

    # Cycle through images in name order instead of drawing from the per-monitor shuffled deck.
    [switch]$Sequential,

    # Print the monitor list (index, size, current wallpaper, configured folder) and exit.
    [switch]$List,

    # Dry-run: validate folders/images and print what would happen without changing wallpaper or state.
    [switch]$Test,

    [switch]$VerboseLogging
)

# ---------------------------------------------------------------------------
# Native interop
# Precompiled once to a DLL and reused, so skip checks stay cheap at a
# 5-minute interval. Rebuilt automatically if this script is newer than
# the DLL, or if loading fails.
# ---------------------------------------------------------------------------

$helperDir = Join-Path $env:LOCALAPPDATA 'WallpaperSlideshow'
$helperDll = Join-Path $helperDir 'WallpaperHelper.dll'

$helperSource = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class WallpaperHelper
{
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MONITORINFO
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public int dwFlags;
    }

    // Method order must match the real vtable. Only the methods we use are declared.
    [ComImport, Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IDesktopWallpaper
    {
        void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitorID,
                          [MarshalAs(UnmanagedType.LPWStr)] string wallpaper);

        [return: MarshalAs(UnmanagedType.LPWStr)]
        string GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string monitorID);

        [return: MarshalAs(UnmanagedType.LPWStr)]
        string GetMonitorDevicePathAt(uint monitorIndex);

        uint GetMonitorDevicePathCount();

        void GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string monitorID, out RECT rect);
    }

    [ComImport, Guid("C2CF3110-460E-4fc1-B9D0-8A1C0C9CC4BD")]
    public class DesktopWallpaper { }

    private const int GWL_STYLE = -16;
    private const int WS_CAPTION = 0x00C00000;
    private const uint MONITOR_DEFAULTTONEAREST = 2;

    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO info);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr hwnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    static IDesktopWallpaper Create()
    {
        return (IDesktopWallpaper)new DesktopWallpaper();
    }

    // Physical-pixel coordinates so window and monitor rects compare correctly.
    public static void EnableDpiAwareness()
    {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
    }

    public static string[] GetMonitors()
    {
        IDesktopWallpaper dw = Create();
        uint n = dw.GetMonitorDevicePathCount();
        string[] ids = new string[n];
        for (uint i = 0; i < n; i++) { ids[i] = dw.GetMonitorDevicePathAt(i); }
        return ids;
    }

    public static string GetCurrent(string monitorId)
    {
        return Create().GetWallpaper(monitorId);
    }

    public static string GetSize(string monitorId)
    {
        RECT r;
        Create().GetMonitorRECT(monitorId, out r);
        return (r.Right - r.Left) + "x" + (r.Bottom - r.Top);
    }

    public static void Set(string monitorId, string path)
    {
        Create().SetWallpaper(monitorId, path);
    }

    public static bool IsFullscreenForeground()
    {
        IntPtr hwnd = GetForegroundWindow();
        if (hwnd == IntPtr.Zero || !IsWindowVisible(hwnd)) { return false; }

        // The desktop itself and the taskbar can cover a whole monitor: ignore them.
        StringBuilder sb = new StringBuilder(256);
        GetClassName(hwnd, sb, 256);
        string cls = sb.ToString();
        if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd") { return false; }

        // Normal windows have a title bar; fullscreen and borderless ones don't.
        int style = GetWindowLong(hwnd, GWL_STYLE);
        if ((style & WS_CAPTION) == WS_CAPTION) { return false; }

        RECT win;
        if (!GetWindowRect(hwnd, out win)) { return false; }

        MONITORINFO info = new MONITORINFO();
        info.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), ref info)) { return false; }

        return (win.Right - win.Left) >= (info.rcMonitor.Right - info.rcMonitor.Left)
            && (win.Bottom - win.Top) >= (info.rcMonitor.Bottom - info.rcMonitor.Top);
    }

    public static uint GetForegroundProcessId()
    {
        uint pid = 0;
        GetWindowThreadProcessId(GetForegroundWindow(), out pid);
        return pid;
    }
}
'@

$helperLoaded = $false
if (Test-Path -LiteralPath $helperDll) {
    try {
        $stale = $false
        if ($MyInvocation.MyCommand.Path -and (Test-Path -LiteralPath $MyInvocation.MyCommand.Path)) {
            $stale = (Get-Item -LiteralPath $MyInvocation.MyCommand.Path).LastWriteTime -gt (Get-Item -LiteralPath $helperDll).LastWriteTime
        }
        if (-not $stale) {
            [System.Reflection.Assembly]::LoadFrom($helperDll) | Out-Null
            $helperLoaded = $null -ne ('WallpaperHelper' -as [type])
        }
    } catch { $helperLoaded = $false }
}

if (-not $helperLoaded -and -not ('WallpaperHelper' -as [type])) {
    try {
        if (-not (Test-Path -LiteralPath $helperDir)) {
            New-Item -ItemType Directory -Path $helperDir -Force | Out-Null
        }
        Add-Type -ErrorAction Stop -OutputAssembly $helperDll -OutputType Library -TypeDefinition $helperSource

        # -OutputAssembly writes the DLL but does not load the type into this session.
        if (-not ('WallpaperHelper' -as [type])) {
            [System.Reflection.Assembly]::LoadFrom($helperDll) | Out-Null
        }
    } catch {
        # Fall through to in-memory compile below
    }
    if (-not ('WallpaperHelper' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition $helperSource
    }
}

[WallpaperHelper]::EnableDpiAwareness()

# ---------------------------------------------------------------------------
# Failure tracking
# ---------------------------------------------------------------------------

$script:Failed = $false

function Write-Failure {
    param([string]$Message)

    $script:Failed = $true
    Write-Warning $Message
}

# ---------------------------------------------------------------------------
# Monitor list mode
# ---------------------------------------------------------------------------

$ids = [WallpaperHelper]::GetMonitors()

if ($List) {
    for ($i = 0; $i -lt $ids.Count; $i++) {
        $cfg = if ($i -lt $MonitorFolders.Count) { $MonitorFolders[$i] } else { '(none configured)' }

        if ([string]::IsNullOrEmpty($ids[$i])) {
            Write-Host "[$i] (not attached)  configured: $cfg"
            continue
        }

        try {
            $size = [WallpaperHelper]::GetSize($ids[$i])
            $cur  = [WallpaperHelper]::GetCurrent($ids[$i])

            Write-Host "[$i] $size"
            Write-Host "     configured: $cfg"
            Write-Host "     id: $($ids[$i])"
            Write-Host "     current: $cur"
        }
        catch {
            Write-Host "[$i] $($ids[$i]) (could not query: $_)  configured: $cfg"
        }
    }

    exit 0
}

# ---------------------------------------------------------------------------
# Skip checks (foreground only)
# ---------------------------------------------------------------------------

function Get-SkipReason {
    if ($SkipOnBattery) {
        try {
            $b = Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop
            # BatteryStatus 1 = discharging. No battery (desktop) returns nothing.
            if ($b -and $b.BatteryStatus -eq 1) { return 'on battery' }
        }
        catch { }
    }

    if ($SkipProcessNames.Count -gt 0) {
        $fgPid = [WallpaperHelper]::GetForegroundProcessId()

        if ($fgPid -ne 0) {
            try {
                $name = (Get-Process -Id $fgPid -ErrorAction Stop).ProcessName
                if ($SkipProcessNames -contains $name) { return "process '$name' in focus" }
            }
            catch { }
        }
    }

    if ($SkipOnAnyFullscreen -and [WallpaperHelper]::IsFullscreenForeground()) {
        return 'fullscreen window in focus'
    }

    return $null
}

$reason = Get-SkipReason

if ($reason) {
    if ($Test -or $VerboseLogging) {
        Write-Host "Skipped: $reason"
    }

    exit 0
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

$stateDir  = Join-Path $env:LOCALAPPDATA 'WallpaperSlideshow'
$stateFile = Join-Path $stateDir 'state.xml'
$state = @{}

if (Test-Path -LiteralPath $stateFile) {
    try { $state = Import-Clixml -LiteralPath $stateFile } catch { $state = @{} }
    if ($state -isnot [hashtable]) { $state = @{} }
}

$exts = @($ImageExtensions | ForEach-Object { $_.ToLowerInvariant() })

# ---------------------------------------------------------------------------
# Shuffle helpers (PowerShell 5.1 has no Get-Random -Shuffle)
# ---------------------------------------------------------------------------

function Shuffle-Array {
    param([object[]]$InputArray)

    # Clone so the caller's array is never reordered in place.
    $result = @($InputArray).Clone()
    for ($i = $result.Count - 1; $i -gt 0; $i--) {
        $j = Get-Random -Maximum ($i + 1)
        $tmp = $result[$i]
        $result[$i] = $result[$j]
        $result[$j] = $tmp
    }
    return $result
}

function Convert-StoredPaths {
    param(
        [object[]]$Stored,
        [hashtable]$FileByLower
    )

    $seenLower = New-Object System.Collections.Generic.HashSet[string]
    $out = New-Object System.Collections.Generic.List[object]   # List.Add is O(1)

    foreach ($p in @($Stored)) {
        if ([string]::IsNullOrWhiteSpace([string]$p)) { continue }
        $lower = ([string]$p).ToLowerInvariant()
        if ($FileByLower.ContainsKey($lower) -and $seenLower.Add($lower)) {
            $out.Add($FileByLower[$lower])
        }
    }

    return $out.ToArray()
}

# ---------------------------------------------------------------------------
# Group monitors by folder so shared-folder monitors can be handled together
# ---------------------------------------------------------------------------

$groups = @{}
$folderPaths = @{}
$folderFiles = @{}
$seqPickByGroup = @{}
$deckPickByMonitor = @{}
$deckPendingByMonitor = @{}

$configured = $MonitorFolders.Count

for ($i = 0; $i -lt $configured; $i++) {
    $folder = $MonitorFolders[$i]
    if ([string]::IsNullOrWhiteSpace($folder)) { continue }

    $key = $folder.TrimEnd('\').ToLowerInvariant()

    if (-not $groups.ContainsKey($key)) {
        $groups[$key] = New-Object System.Collections.Generic.List[int]
        $folderPaths[$key] = $folder
    }

    $groups[$key].Add($i)
}

foreach ($key in $groups.Keys) {
    $folder = $folderPaths[$key]

    # Sorting is only needed for -Sequential; the deck is shuffled anyway,
    # so skip the O(n log n) sort in the default mode.
    $files = @(Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue |
        Where-Object { $exts -contains $_.Extension.ToLowerInvariant() })
    if ($Sequential) { $files = @($files | Sort-Object Name) }

    $folderFiles[$key] = $files
}

# In sequential mode, monitors sharing a folder advance together.
# The stored value is the next start position for the folder; each run hands
# out one consecutive image per monitor in the group, then advances the start
# by the group size so every image is shown once per cycle.
if ($Sequential) {
    foreach ($key in $groups.Keys) {
        $members = @($groups[$key])
        $files = @($folderFiles[$key])

        if ($files.Count -eq 0) { continue }

        $seqKey = 'seq|' + $key
        $start = 0
        if ($state.ContainsKey($seqKey)) { $start = [int]$state[$seqKey] % $files.Count }

        $picks = @()
        for ($m = 0; $m -lt $members.Count; $m++) {
            $picks += $files[($start + $m) % $files.Count]
        }

        $seqPickByGroup[$key] = $picks

        # Next run starts after the last image handed out in this one.
        # Updated in memory now; only exported to disk after a real run.
        $state[$seqKey] = ($start + $members.Count) % $files.Count
    }
}

# Shuffled-deck mode (default): per-monitor decks. Draw without replacement
# from each monitor's own deck until it is exhausted, then reshuffle.
# Picks are only committed to state after a successful SetWallpaper;
# see the finalisation block below.
if (-not $Sequential) {
    $pickedThisRunByFolder = @{}

    for ($i = 0; $i -lt $configured; $i++) {
        $folder = $MonitorFolders[$i]
        if ([string]::IsNullOrWhiteSpace($folder)) { continue }

        $key = $folder.TrimEnd('\').ToLowerInvariant()
        $files = @($folderFiles[$key])
        if ($files.Count -eq 0) { continue }

        $fileByLower = @{}
        foreach ($f in $files) { $fileByLower[$f.FullName.ToLowerInvariant()] = $f }

        $remainingStored = @()
        $seenStored = @()
        if ($state.ContainsKey("remaining|$i") -and $null -ne $state["remaining|$i"]) {
            $remainingStored = @($state["remaining|$i"])
        }
        if ($state.ContainsKey("seen|$i") -and $null -ne $state["seen|$i"]) {
            $seenStored = @($state["seen|$i"])
        }

        $remaining = @(Convert-StoredPaths -Stored $remainingStored -FileByLower $fileByLower)
        $seen = @(Convert-StoredPaths -Stored $seenStored -FileByLower $fileByLower)

        # If an image somehow ended up in both lists, remaining wins.
        if ($seen.Count -gt 0) {
            $remainingLower = New-Object System.Collections.Generic.HashSet[string]
            foreach ($f in $remaining) { [void]$remainingLower.Add($f.FullName.ToLowerInvariant()) }
            $seen = @($seen | Where-Object { -not $remainingLower.Contains($_.FullName.ToLowerInvariant()) })
        }

        # Files not in either list are unseen (new files, or first run).
        # Add them to the current cycle.
        $unseenLower = New-Object System.Collections.Generic.HashSet[string]
        foreach ($f in $remaining) { [void]$unseenLower.Add($f.FullName.ToLowerInvariant()) }
        foreach ($f in $seen) { [void]$unseenLower.Add($f.FullName.ToLowerInvariant()) }

        $newFiles = @($files | Where-Object { -not $unseenLower.Contains($_.FullName.ToLowerInvariant()) })
        if ($newFiles.Count -gt 0) {
            $remaining = @(Shuffle-Array -InputArray @($remaining + $newFiles))
        }

        if (-not $pickedThisRunByFolder.ContainsKey($key)) {
            $pickedThisRunByFolder[$key] = New-Object System.Collections.Generic.HashSet[string]
        }
        $pickedSet = $pickedThisRunByFolder[$key]

        if ($remaining.Count -eq 0) {
            # Deck exhausted: reshuffle, but push the most recent picks
            # (up to 100 = 8h at 5-min intervals, capped at half the folder)
            # to the end so a reshuffle does not immediately re-show images
            # seen earlier in this session.
            $recent = @()
            if ($seen.Count -gt 0) {
                $cooldown = [int][Math]::Min(100, [Math]::Floor($files.Count / 2))
                if ($cooldown -gt 0) {
                    $cdStart = [Math]::Max(0, $seen.Count - $cooldown)
                    $recent = @($seen[$cdStart..($seen.Count - 1)])
                }
            }
            $remaining = @(Shuffle-Array -InputArray $files)
            $seen = @()

            $exclude = New-Object System.Collections.Generic.HashSet[string]
            foreach ($f in $recent) { [void]$exclude.Add($f.FullName.ToLowerInvariant()) }
            foreach ($lower in $pickedSet) { [void]$exclude.Add($lower) }

            if ($exclude.Count -gt 0 -and $files.Count -gt $exclude.Count) {
                $remaining = @($remaining | Where-Object { -not $exclude.Contains($_.FullName.ToLowerInvariant()) }) +
                             @($remaining | Where-Object { $exclude.Contains($_.FullName.ToLowerInvariant()) })
            }
        }

        # First remaining image not already picked for this folder this run.
        $pick = $null
        foreach ($candidate in $remaining) {
            if (-not $pickedSet.Contains($candidate.FullName.ToLowerInvariant())) {
                $pick = $candidate
                break
            }
        }
        if ($null -eq $pick) {
            # Deck has only already-picked cards left: take any other image in the folder.
            $alt = @($files | Where-Object { -not $pickedSet.Contains($_.FullName.ToLowerInvariant()) })
            if ($alt.Count -gt 0) { $pick = $alt | Get-Random } else { $pick = $remaining[0] }
        }

        $pickLower = $pick.FullName.ToLowerInvariant()
        $remaining = @($remaining | Where-Object { $_.FullName.ToLowerInvariant() -ne $pickLower })
        $seen = @($seen | Where-Object { $_.FullName.ToLowerInvariant() -ne $pickLower })
        $seen += $pick
        [void]$pickedSet.Add($pickLower)

        $deckPickByMonitor[$i] = $pick
        $deckPendingByMonitor[$i] = @{
            Remaining = $remaining
            Seen      = $seen
            Pick      = $pick
        }
    }
}

# ---------------------------------------------------------------------------
# Apply wallpapers
# ---------------------------------------------------------------------------

$updated = 0
$successfulByMonitor = @{}

for ($i = 0; $i -lt $configured; $i++) {
    if ($i -ge $ids.Count) {
        Write-Failure "Folder $i configured but only $($ids.Count) monitor(s) detected."
        break
    }

    if ([string]::IsNullOrEmpty($ids[$i])) { continue }

    $folder = $MonitorFolders[$i]

    if ([string]::IsNullOrWhiteSpace($folder) -or -not (Test-Path -LiteralPath $folder)) {
        Write-Failure "Monitor $i : folder not found: '$folder'"
        continue
    }

    $key = $folder.TrimEnd('\').ToLowerInvariant()
    $files = @($folderFiles[$key])

    if ($files.Count -eq 0) {
        Write-Failure "Monitor $i : no images in '$folder'"
        continue
    }

    if ($Sequential) {
        $pick = $seqPickByGroup[$key][$groups[$key].IndexOf($i)]
    } else {
        $pick = $deckPickByMonitor[$i]
    }

    if ($Test) {
        Write-Host "[TEST] Monitor $i -> $($pick.FullName)"
        $updated++
        continue
    }

    try {
        [WallpaperHelper]::Set($ids[$i], $pick.FullName)
        $updated++

        if (-not $Sequential) {
            $successfulByMonitor[$i] = $true
        }

        if ($VerboseLogging) {
            Write-Host "Monitor $i -> $($pick.FullName)"
        }
    }
    catch {
        Write-Failure "Monitor $i failed: $_"
    }
}

# Commit shuffled-deck state: only successful picks count as seen.
# Failed or unattempted picks go back to the front of the remaining deck.
if (-not $Test -and -not $Sequential) {
    foreach ($i in @($deckPendingByMonitor.Keys)) {
        $pending = $deckPendingByMonitor[$i]

        if ($successfulByMonitor.ContainsKey($i)) {
            $finalSeen = @($pending.Seen)
            $finalRemaining = @($pending.Remaining)
        } else {
            $finalSeen = @($pending.Seen | Where-Object {
                $_.FullName.ToLowerInvariant() -ne $pending.Pick.FullName.ToLowerInvariant()
            })
            $finalRemaining = @($pending.Remaining)
            $alreadyThere = $false
            foreach ($r in $finalRemaining) {
                if ($r.FullName -ieq $pending.Pick.FullName) { $alreadyThere = $true; break }
            }
            if (-not $alreadyThere) {
                $finalRemaining = @($pending.Pick) + $finalRemaining
            }
        }

        $state["remaining|$i"] = @($finalRemaining | ForEach-Object { $_.FullName })
        $state["seen|$i"] = @($finalSeen | ForEach-Object { $_.FullName })
        $state.Remove("last$i")
    }
}

if (-not $Test) {
    try {
        if (-not (Test-Path -LiteralPath $stateDir)) {
            New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        }

        $state | Export-Clixml -LiteralPath $stateFile
    }
    catch {
        Write-Warning "Could not save state file: $_"
    }
}

if ($Test) {
    $distinctFolderCount = @($groups.Keys).Count

    Write-Host ("TEST complete: {0}/{1} monitor slot(s) usable across {2} distinct folder(s). No wallpaper or state changes were made." -f $updated, $configured, $distinctFolderCount)
}

if ($script:Failed) {
    exit 1
}

exit 0

# Per-Monitor Wallpaper Slideshow for Windows

A tiny PowerShell script that gives **each monitor its own wallpaper folder**, so your vertical screen can show only portrait photos while your main screen shows landscape ones.

It has **no background app**. Task Scheduler launches the script, it changes the wallpapers in about a second, and it exits. Between runs it uses no CPU and no RAM, so it won't cause stutter in games.

## Why

Windows' built-in slideshow uses one folder for every monitor. Third-party tools can split folders per monitor, but they stay running and use memory and CPU. This does the same job and leaves nothing resident.

## Features

* A different folder for each monitor. Several monitors can share one folder.
* Monitors that share a folder never show the same image in the same run.
* Shuffled-deck randomness: each monitor draws images without replacement until it has shown the whole folder, then reshuffles. Recent picks go to the back of the new deck, so you don't see repeats right away.
* Optional sequential mode (`-Sequential`) that cycles in filename order.
* Skips a run while you're gaming, either when any fullscreen or borderless window has focus or when a specific process has focus.
* Optional battery skip for laptops.
* Dry-run (`-Test`) and monitor-list (`-List`) modes to check your setup before changing anything.
* Nothing to install. It runs on the PowerShell 5.1 that ships with Windows 10 and 11.

## Quick start

### 1\. Put the script somewhere permanent

Use a folder **without spaces** in the path, for example `C:\\Wallpaper\\Set-Wallpaper.ps1`. Spaces make the scheduled-task command awkward to quote.

### 2\. Find your monitor order

Open Command Prompt and run:

```
powershell -NoProfile -ExecutionPolicy Bypass -File C:\\Wallpaper\\Set-Wallpaper.ps1 -List
```

You'll see each monitor's number, resolution, and the folder it is currently set to use, like:

```
\[0] 3840x2160
     configured: C:\\Users\\You\\Pictures\\Wallpapers\\Monitor0
     ...
\[1] 1440x2560
     configured: C:\\Users\\You\\Pictures\\Wallpapers\\Monitor1
     ...
```

Windows does not always number monitors the way you expect, so go by the resolutions shown, not by the "Display 1/2/3" numbers in Settings.

### 3\. Edit your folders

Open `Set-Wallpaper.ps1` in any text editor and find the block marked **EDIT THIS** near the top:

```powershell
\[string\[]]$MonitorFolders = @(
    "$env:USERPROFILE\\Pictures\\Wallpapers\\Monitor0",   # monitor \[0]
    "$env:USERPROFILE\\Pictures\\Wallpapers\\Monitor1",   # monitor \[1]
    "$env:USERPROFILE\\Pictures\\Wallpapers\\Monitor2"    # monitor \[2]
),
```

Change each path to the folder you want on that monitor, in the same order `-List` showed. For example, a 4K landscape screen as `\[0]` and two vertical screens sharing a folder:

```powershell
\[string\[]]$MonitorFolders = @(
    "$env:USERPROFILE\\Pictures\\Landscape",   # \[0] 3840x2160
    "$env:USERPROFILE\\Pictures\\Portrait",    # \[1] 1440x2560
    "$env:USERPROFILE\\Pictures\\Portrait"     # \[2] 800x1280 (same folder as \[1])
),
```

Rules:

* One line per monitor. Add or remove lines to match how many you have.
* Commas between lines, no comma after the last one.
* Use `$env:USERPROFILE` for your user folder, or a full path like `D:\\Photos\\Portrait`. **Don't write `$env:C:\\...`**, because PowerShell reads that as an environment variable named `C` and drops the drive letter.

### 4\. Preview, then run

Dry run (shows what each monitor would get, changes nothing):

```
powershell -NoProfile -ExecutionPolicy Bypass -File C:\\Wallpaper\\Set-Wallpaper.ps1 -Test
```

Real run:

```
powershell -NoProfile -ExecutionPolicy Bypass -File C:\\Wallpaper\\Set-Wallpaper.ps1 -VerboseLogging
```

The first real run builds a small helper file and takes a second or two longer. Later runs reuse it.

### 5\. Schedule it

Task Scheduler runs the script for you on a timer. Paste this into Command Prompt (no administrator needed). It runs every 5 minutes and skips whenever a fullscreen app is in front:

```
schtasks /Create /TN "WallpaperRotate" /SC MINUTE /MO 5 /TR "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Wallpaper\\Set-Wallpaper.ps1 -SkipOnAnyFullscreen"
```

**Change the script path** (`C:\\Wallpaper\\Set-Wallpaper.ps1`) to wherever you saved yours. The task survives reboots and only runs while you're logged in.

What each part does:

|Part|Meaning|
|-|-|
|`/TN "WallpaperRotate"`|The task's name. Use any name you like.|
|`/SC MINUTE /MO 5`|Repeat every **5** minutes. This is the number to change.|
|`/TR "..."`|The command the task runs. Everything after `/TR` goes inside one pair of quotes.|
|`conhost.exe --headless`|Stops a console window flashing on screen each run.|
|`-File C:\\Wallpaper\\Set-Wallpaper.ps1`|The script to run. Use your own path, with no spaces.|
|`-SkipOnAnyFullscreen`|An option for the script. Add more at the end, inside the quotes.|

#### Changing how often it runs

Delete the task and create it again with a new number. For example, every 15 minutes:

```
schtasks /Delete /TN "WallpaperRotate" /F
schtasks /Create /TN "WallpaperRotate" /SC MINUTE /MO 15 /TR "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Wallpaper\\Set-Wallpaper.ps1 -SkipOnAnyFullscreen"
```

Choosing an interval:

|Interval|Good for|
|-|-|
|`/SC MINUTE /MO 1` to `5`|A lively slideshow.|
|`/SC MINUTE /MO 15` to `30`|A relaxed pace.|
|`/SC MINUTE /MO 60` or `/SC HOURLY /MO 2`|Occasional changes. Use `/SC HOURLY /MO n` for every n hours.|

`/SC MINUTE` accepts 1 to 1439. Longer intervals also mean fewer chances for the script to run while you're gaming, though it already skips fullscreen windows.

You can also change it in the Task Scheduler app: open the `WallpaperRotate` task, go to Triggers, choose Edit, and change "Repeat task every".

#### Adding script options

Add options at the end of the command, inside the closing quote. For example, to also cycle in filename order:

```
... -File C:\\Wallpaper\\Set-Wallpaper.ps1 -SkipOnAnyFullscreen -Sequential"
```

For a single game, add `-SkipProcessNames eldenring` (the process name without `.exe`). To list several processes, edit the `$SkipProcessNames` default in the script instead of the command, for example `@('game1','game2')`. After changing the command, delete and recreate the task as shown above.

#### Task commands

|Goal|Command|
|-|-|
|Check it exists|`schtasks /Query /TN "WallpaperRotate"`|
|Run it now|`schtasks /Run /TN "WallpaperRotate"`|
|Remove it|`schtasks /Delete /TN "WallpaperRotate" /F`|

To also change the wallpaper at login instead of waiting for the next interval, add a second task with `/SC ONLOGON` in place of `/SC MINUTE /MO 5`, using the same `/TR` value and a different `/TN` (for example `"WallpaperLogon"`). If that gives "Access is denied", run Command Prompt as administrator.

### 6\. Set the fit mode

In **Settings > Personalization > Background**, set the fit to **Fill** (or Fit). **Span** stretches one image across all monitors and ignores per-monitor wallpapers.

## Options

|Parameter|What it does|
|-|-|
|`-MonitorFolders`|One folder path per monitor, in the order shown by `-List`. Normally set by editing the script.|
|`-ImageExtensions`|File types to use. Default: `.jpg .jpeg .png .bmp .gif`.|
|`-SkipOnAnyFullscreen`|Skip the run if any fullscreen or borderless window has focus.|
|`-SkipProcessNames`|Skip the run if one of these processes has focus (no `.exe`, e.g. `eldenring`).|
|`-SkipOnBattery`|Skip the run while on battery power.|
|`-Sequential`|Cycle through each folder in name order instead of shuffling.|
|`-List`|Print monitors (number, resolution, folder, current wallpaper) and exit.|
|`-Test`|Dry run: show what would be set without changing wallpaper or saved state.|
|`-VerboseLogging`|Print what the script does.|

## Troubleshooting

|Problem|Fix|
|-|-|
|"File does not have a '.ps1' extension"|The path contains a space or points at a folder. Move the script to a path without spaces, or quote the full path. Also turn on File Explorer's View > Show > File name extensions to make sure the file isn't `Set-Wallpaper.ps1.txt`.|
|Wrong photos on a monitor|The order of `$MonitorFolders` doesn't match `-List`. Reorder the lines.|
|"folder not found" warning|A path in `$MonitorFolders` doesn't exist. Create the folder or fix the path.|
|"no images in ..." warning|The folder has no files with the allowed extensions.|
|Wallpaper doesn't change|Another wallpaper manager (DisplayFusion, John's Background Switcher, and similar) may be overwriting it. Quit or disable it.|
|Same image on every monitor|Fit mode is set to **Span**, or another tool is overriding the script.|
|A game stutters or isn't detected|Detection only looks at the window with focus, and a game in a normal window with a title bar isn't treated as fullscreen. Add `-SkipProcessNames yourgame`, or use a longer interval.|
|Nothing happens in Task Scheduler|Run the same command by hand with `-VerboseLogging` and read the output.|

## How it works

* Wallpapers are set through the Windows `IDesktopWallpaper` COM interface, which supports per-monitor wallpapers.
* A small C# helper is compiled once to `%LOCALAPPDATA%\\WallpaperSlideshow\\WallpaperHelper.dll` and reused on later runs. It rebuilds itself if the script changes.
* Shuffle and sequence progress is saved in `%LOCALAPPDATA%\\WallpaperSlideshow\\state.xml`. A pick only counts as "shown" after Windows accepts it.
* Fullscreen detection compares the focused window's size to its monitor and ignores the desktop and taskbar.
* The exit code is `0` on success or a skipped run, and `1` if any monitor failed.

## Limitations

* Windows only.
* Fullscreen detection looks only at the focused window.
* If the PC is off or asleep at a scheduled time, that run is skipped rather than queued.
* It needs a logged-in desktop session (Task Scheduler: "Run only when user is logged on").
* Don't run it alongside another wallpaper manager, because the two will overwrite each other.

## Uninstall

1. Remove the scheduled task: `schtasks /Delete /TN "WallpaperRotate" /F` (and `WallpaperLogon` if you made it).
2. Delete the folder `%LOCALAPPDATA%\\WallpaperSlideshow`.
3. Delete the script. Your current wallpapers stay until you change them in Settings.

## License

Yeah, do whatever with it idgaf


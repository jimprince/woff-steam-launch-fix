# World of Final Fantasy Steam Launch Fix (Windows)

Fix for **World of Final Fantasy** (Steam App ID `552700`) opening briefly and quitting ~5 seconds after clicking **Play** in Steam, while launching `WOFF.exe` directly from its install folder works.

Event Viewer typically records an Application Error (`Event ID 1000`) for `WOFF.exe` faulting in `ucrtbase.dll` with exception code `0xc0000005`.

## Why this happens

When launched through Steam, `WOFF.exe` can start with `Steamworks Shared` as its working directory instead of the `WOFF` game folder. The game looks for `.\resource`, fails to find it, and crashes in `ucrtbase.dll` a few seconds later.

Creating a Windows **directory junction** at `Steamworks Shared\resource` pointing to `WOFF\resource` lets Steam launch the game normally:
- Uses **0 bytes** of extra disk space
- Does **not** modify any game files or saves
- Usually does **not** require Administrator privileges
- Reversible in one command (removing the junction only deletes the link, never your game files)

---

## Quick check first

In Steam, right-click **World of Final Fantasy** -> **Manage** -> **Browse local files**, then double-click `WOFF.exe`.

- If the game **opens normally** from `WOFF.exe` but crashes when launched via Steam's **Play** button, this fix applies.
- If `WOFF.exe` crashes directly too, see [Other checks](#if-it-still-crashes) below.

---

## Option 1: Automatic fix (PowerShell, any Steam drive)

Open **PowerShell** (Start Menu -> type `PowerShell`) and paste this command. It finds your Steam library automatically, refuses to overwrite any existing real folder, and creates the junction:

```powershell
$steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam').SteamPath
$libs = @($steam)
$vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
if (Test-Path $vdf) {
  Select-String -Path $vdf -Pattern '"path"\s+"([^"]+)"' | ForEach-Object {
    $libs += ($_.Matches[0].Groups[1].Value -replace '\\\\', '\')
  }
}
$libs = @($libs | Where-Object { $_ } | ForEach-Object { [IO.Path]::GetFullPath(($_ -replace '/', '\')).TrimEnd('\') } | Select-Object -Unique)
$woffLib = $libs | Where-Object { Test-Path (Join-Path $_ 'steamapps\common\WOFF\resource') } | Select-Object -First 1
if (-not $woffLib) { throw 'Could not find steamapps\common\WOFF\resource in any Steam library.' }
$target = Join-Path $woffLib 'steamapps\common\WOFF\resource'
$shared = Join-Path $woffLib 'steamapps\common\Steamworks Shared'
if (-not (Test-Path $shared)) { $shared = Join-Path $libs[0] 'steamapps\common\Steamworks Shared' }
if (-not (Test-Path $shared)) { throw "Could not find Steamworks Shared folder." }
$link = Join-Path $shared 'resource'
if (Test-Path -LiteralPath $link) {
  $item = Get-Item -LiteralPath $link -Force
  if ($item.LinkType -eq 'Junction' -and ($item.Target -contains $target)) {
    Write-Host "Already linked: $link -> $target" -ForegroundColor Green
  } else {
    throw "Refusing to overwrite existing path: $link"
  }
} else {
  New-Item -ItemType Junction -Path $link -Target $target | Out-Null
  Write-Host "Created junction: $link -> $target" -ForegroundColor Green
}
```

Or download [`fix-woff-launch.ps1`](./fix-woff-launch.ps1) from this repo and run:

```powershell
# Preview without making changes
powershell -ExecutionPolicy Bypass -File .\fix-woff-launch.ps1 -WhatIf

# Apply the fix
powershell -ExecutionPolicy Bypass -File .\fix-woff-launch.ps1

# Undo the fix cleanly
powershell -ExecutionPolicy Bypass -File .\fix-woff-launch.ps1 -Undo
```

---

## Option 2: Manual fix (Command Prompt)

If your Steam library is in the default location (`C:\Program Files (x86)\Steam`), open **Command Prompt** and run:

```cmd
mklink /J "C:\Program Files (x86)\Steam\steamapps\common\Steamworks Shared\resource" "C:\Program Files (x86)\Steam\steamapps\common\WOFF\resource"
```

If World of Final Fantasy is installed in a different Steam library (for example `D:\SteamLibrary`), replace the paths accordingly.

### Manual undo

```cmd
rmdir "C:\Program Files (x86)\Steam\steamapps\common\Steamworks Shared\resource"
```

> **Note:** On Windows, `rmdir` (without `/S`) on a directory junction removes **only** the junction link and leaves `WOFF\resource` untouched.

---

## If it still crashes

1. **Clear custom Launch Options:** Steam -> right-click **World of Final Fantasy** -> **Properties** -> **General** -> make sure **Launch Options** is empty.
2. **Check `woff_config.ini`:** Make sure `%USERPROFILE%\Documents\My Games\WOFF\<your-steam-id>\woff_config.ini` exists. If it is missing, run `WOFF_config.exe` from the game folder once, or copy the default `steamapps\common\WOFF\resource\woff_config.ini` into that folder.
3. **Verify Steam Overlay / GPU Overlay:** This fix worked with Steam Overlay still enabled, but if you still see crashes on launch, test temporarily turning off third-party overlays (NVIDIA, Discord, RTSS).

---

<details>
<summary>Technical details and observed crash signature</summary>

- **Game:** World of Final Fantasy (Steam App ID `552700`, `WOFF.exe` v2.0.0.0)
- **Observed crash:** Process exits ~5.4 seconds after clicking Play in Steam
- **Event Viewer (`Application`, Event ID `1000`):**
  - Faulting application: `WOFF.exe`
  - Faulting module: `ucrtbase.dll`
  - Exception code: `0xc0000005` (Access Violation), offset `0x0000000000012af2`
- **What did not resolve Steam Play launches:** Windows 8 compatibility mode (`~ WIN8RTM`), copying `woff_config.ini` alone, and setting Steam Launch Options to `"<path>\WOFF.exe" %command%`.
- **What resolved it:** Creating the NTFS directory junction `steamapps\common\Steamworks Shared\resource` -> `steamapps\common\WOFF\resource`. Launching via Steam then ran cleanly with zero subsequent crashes and Steam Overlay enabled.

</details>

## License

[MIT](./LICENSE)

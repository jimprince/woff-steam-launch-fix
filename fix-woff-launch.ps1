<#
.SYNOPSIS
Creates or removes the Steamworks Shared\resource NTFS directory junction that fixes
World of Final Fantasy (Steam App ID 552700) crashing on launch from Steam.

.DESCRIPTION
When launched through Steam, WOFF.exe can start with Steamworks Shared as its working
directory and crash in ucrtbase.dll (0xc0000005) after ~5 seconds because .\resource
cannot be found. This script locates your WOFF install across Steam library folders
and creates a reversible directory junction:
  <SteamLibrary>\steamapps\common\Steamworks Shared\resource -> <WoffLibrary>\steamapps\common\WOFF\resource

It never modifies game files or saves, and refuses to overwrite any existing real folder.

.PARAMETER SteamLibrary
Optional path to the Steam library root containing steamapps\common\WOFF
(for example: "D:\SteamLibrary"). Auto-detected from Steam's registry and
libraryfolders.vdf when omitted.

.PARAMETER Undo
Removes the Steamworks Shared\resource junction if it points to WOFF\resource.
Leaves the actual WOFF\resource directory completely untouched.

.EXAMPLE
.\fix-woff-launch.ps1 -WhatIf

.EXAMPLE
.\fix-woff-launch.ps1

.EXAMPLE
.\fix-woff-launch.ps1 -Undo
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$SteamLibrary,
    [switch]$Undo
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Normalize-FullPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    return [System.IO.Path]::GetFullPath(($Path -replace '/', '\')).TrimEnd('\')
}

function Get-SteamLibraries {
    param([string]$OverrideLibrary)

    $candidates = New-Object System.Collections.Generic.List[string]

    if ($OverrideLibrary) {
        $candidates.Add($OverrideLibrary)
    }

    $steamReg = Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    if ($steamReg -and $steamReg.SteamPath) {
        $candidates.Add($steamReg.SteamPath)
        $vdfPath = Join-Path $steamReg.SteamPath 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdfPath) {
            $matches = Select-String -Path $vdfPath -Pattern '"path"\s+"([^"]+)"' -ErrorAction SilentlyContinue
            foreach ($m in $matches) {
                $rawPath = $m.Matches[0].Groups[1].Value -replace '\\\\', '\'
                if ($rawPath) {
                    $candidates.Add($rawPath)
                }
            }
        }
    }

    # Deduplicate case-insensitively while preserving order.
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($c in $candidates) {
        try {
            $norm = Normalize-FullPath -Path $c
            if ($seen.Add($norm)) {
                $result.Add($norm)
            }
        } catch {
            continue
        }
    }
    return $result
}

$libraries = @(Get-SteamLibraries -OverrideLibrary $SteamLibrary)
if ($libraries.Count -eq 0) {
    throw 'Could not find a Steam installation. Pass -SteamLibrary "<path>" explicitly.'
}

$woffLibrary = $null
foreach ($lib in $libraries) {
    if (Test-Path -LiteralPath (Join-Path $lib 'steamapps\common\WOFF\resource') -PathType Container) {
        $woffLibrary = $lib
        break
    }
}

if (-not $woffLibrary) {
    $searched = $libraries -join ', '
    throw "Could not find steamapps\common\WOFF\resource in any Steam library ($searched). Pass -SteamLibrary explicitly."
}

$targetPath = Normalize-FullPath -Path (Join-Path $woffLibrary 'steamapps\common\WOFF\resource')

# Prefer Steamworks Shared in the same Steam library as WOFF; fall back to the primary Steam folder.
$sharedParent = Join-Path $woffLibrary 'steamapps\common\Steamworks Shared'
if (-not (Test-Path -LiteralPath $sharedParent -PathType Container)) {
    $fallbackShared = Join-Path $libraries[0] 'steamapps\common\Steamworks Shared'
    if (Test-Path -LiteralPath $fallbackShared -PathType Container) {
        $sharedParent = $fallbackShared
    } else {
        throw "Could not find 'Steamworks Shared' folder in '$woffLibrary' or '$($libraries[0])'."
    }
}

$linkPath = Normalize-FullPath -Path (Join-Path $sharedParent 'resource')

function Test-JunctionPointsToTarget {
    param(
        [Parameter(Mandatory = $true)][System.IO.FileSystemInfo]$Item,
        [Parameter(Mandatory = $true)][string]$ExpectedTarget
    )
    if ($Item.LinkType -ne 'Junction') {
        return $false
    }
    foreach ($t in @($Item.Target)) {
        if (-not $t) { continue }
        $clean = $t -replace '^\\\?\?\\', ''
        try {
            if ((Normalize-FullPath -Path $clean) -ieq $ExpectedTarget) {
                return $true
            }
        } catch {
            continue
        }
    }
    return $false
}

if ($Undo) {
    if (-not (Test-Path -LiteralPath $linkPath)) {
        Write-Host "Nothing to undo: '$linkPath' does not exist." -ForegroundColor Yellow
        return
    }

    $existing = Get-Item -LiteralPath $linkPath -Force
    if (-not ($existing.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        throw "Refusing to remove '$linkPath' because it is a real folder, not a junction."
    }
    if (-not (Test-JunctionPointsToTarget -Item $existing -ExpectedTarget $targetPath)) {
        $actual = (@($existing.Target) -join ', ')
        throw "Refusing to remove '$linkPath' because it points to '$actual', not '$targetPath'."
    }

    if ($PSCmdlet.ShouldProcess($linkPath, 'Remove directory junction (leaves WOFF\resource intact)')) {
        # System.IO.Directory::Delete removes only the junction reparse point, never target files.
        [System.IO.Directory]::Delete($linkPath)
        if (Test-Path -LiteralPath $linkPath) {
            throw "Failed to remove junction '$linkPath'."
        }
        if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) {
            throw "Unexpected state: target '$targetPath' is missing after junction removal."
        }
        Write-Host "Removed junction: $linkPath" -ForegroundColor Green
        Write-Host "Verified target intact: $targetPath" -ForegroundColor Green
    }
    return
}

if (Test-Path -LiteralPath $linkPath) {
    $existing = Get-Item -LiteralPath $linkPath -Force
    if (Test-JunctionPointsToTarget -Item $existing -ExpectedTarget $targetPath) {
        Write-Host "Already configured: $linkPath -> $targetPath" -ForegroundColor Green
        return
    }
    throw "Refusing to overwrite existing path '$linkPath' (Attributes: $($existing.Attributes))."
}

if ($PSCmdlet.ShouldProcess($linkPath, "Create directory junction -> $targetPath")) {
    New-Item -ItemType Junction -Path $linkPath -Target $targetPath | Out-Null

    # Read back and verify the junction.
    $created = Get-Item -LiteralPath $linkPath -Force
    if (-not (Test-JunctionPointsToTarget -Item $created -ExpectedTarget $targetPath)) {
        throw "Verification failed after creating junction at '$linkPath'."
    }

    Write-Host "Created junction: $linkPath -> $targetPath" -ForegroundColor Green
    Write-Host 'You can now launch World of Final Fantasy from Steam.' -ForegroundColor Green
}

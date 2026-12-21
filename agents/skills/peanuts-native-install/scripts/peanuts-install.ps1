[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)]
  [string[]]$Inputs
)

$ErrorActionPreference = 'Stop'

$Pkg = if ($env:PKG) { $env:PKG } else { 'dev.nxnative.android.peanuts' }
$HostBuild = if ($env:HOST_BUILD) { $env:HOST_BUILD } else { '1' }
$Fallback = if ($env:FALLBACK) { $env:FALLBACK } else { '1' }
$Build = if ($env:BUILD) { $env:BUILD } else { '1' }
$Cleanup = if ($env:CLEANUP) { $env:CLEANUP } else { '1' }
$DryRun = if ($env:DRY_RUN) { $env:DRY_RUN } else { '0' }

$Adb = $env:ADB
if (-not $Adb) {
  $cmd = Get-Command adb -ErrorAction SilentlyContinue
  if ($cmd) {
    $Adb = $cmd.Source
  } elseif (Test-Path "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe") {
    $Adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
  } else {
    throw 'adb not found'
  }
}

$AdbPrefix = @()
if ($env:DEVICE) { $AdbPrefix = @('-s', $env:DEVICE) }

function Invoke-Adb {
  param([string[]]$Args)
  & $Adb @($AdbPrefix + $Args)
}

Invoke-Adb @('get-state') | Out-Null

$RemoteDir = $env:REMOTE_DIR
if (-not $RemoteDir) {
  $sdId = (Invoke-Adb @('shell', 'for d in /storage/*; do n=$(basename "$d"); [ "$n" != "emulated" ] && [ "$n" != "self" ] && [ -d "$d" ] && echo "$n" && break; done')).Trim()
  $RemoteDir = if ($sdId) { "/storage/$sdId/Roms/Switch" } else { '/sdcard/Roms/Switch' }
}
if ($RemoteDir.EndsWith(' ')) { throw "REMOTE_DIR has a trailing space: '$RemoteDir'" }

$Stage = Join-Path ([System.IO.Path]::GetTempPath()) ("peanuts-install-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Stage | Out-Null

try {
  $RomExts = @('.nsp', '.xci', '.nsz', '.xcz', '.nup')
  $RomFiles = [System.Collections.Generic.List[string]]::new()

  function Expand-ArchiveFile([string]$Path) {
    $lower = $Path.ToLowerInvariant()
    if ($lower -match '\.part\d+\.rar$' -and $lower -notmatch '\.part0*1\.rar$') { return }
    if ($lower.EndsWith('.rar')) {
      $unar = Get-Command unar -ErrorAction SilentlyContinue
      $seven = Get-Command 7z -ErrorAction SilentlyContinue
      if ($unar) {
        & $unar.Source -f -o $Stage $Path
      } elseif ($seven) {
        & $seven.Source x -y "-o$Stage" $Path
      } else {
        throw 'unar or 7z required for RAR archives'
      }
    } elseif ($lower.EndsWith('.zip')) {
      Expand-Archive -Path $Path -DestinationPath $Stage -Force
    }
  }

  foreach ($item in $Inputs) {
    $files = if (Test-Path $item -PathType Container) {
      Get-ChildItem -Path $item -File -Recurse | ForEach-Object { $_.FullName }
    } elseif (Test-Path $item -PathType Leaf) {
      @((Resolve-Path $item).Path)
    } else {
      throw "not found: $item"
    }
    foreach ($f in $files) {
      $ext = [System.IO.Path]::GetExtension($f).ToLowerInvariant()
      if ($RomExts -contains $ext) {
        $RomFiles.Add($f)
      } elseif ($ext -in @('.rar', '.zip')) {
        Expand-ArchiveFile $f
      }
    }
  }

  Get-ChildItem -Path $Stage -File -Recurse | Where-Object {
    $RomExts -contains $_.Extension.ToLowerInvariant()
  } | ForEach-Object { $RomFiles.Add($_.FullName) }

  if ($RomFiles.Count -eq 0) { throw 'no game files found' }

  $DidHost = $false
  if ($HostBuild -eq '1') {
    $RepoCandidates = @(
      $env:PEANUTS_REPO,
      "$env:USERPROFILE\Documents\github\peanuts-native",
      "$env:USERPROFILE\github\peanuts-native",
      "$env:USERPROFILE\peanuts-native"
    ) | Where-Object { $_ }

    $Repo = $RepoCandidates | Where-Object { Test-Path (Join-Path $_ 'peanuts\scripts\peanuts-build.bat') } | Select-Object -First 1
    $Keys = if ($env:NX_KEYS) { $env:NX_KEYS } else { "$env:USERPROFILE\.switch\prod.keys" }

    if ($Repo -and -not (Test-Path $Keys)) {
      foreach ($remote in @(
        '/storage/emulated/0/PeanutsSetup/prod.keys',
        '/storage/emulated/0/Android/data/dev.eden.eden_emulator/files/keys/prod.keys',
        '/sdcard/PeanutsSetup/prod.keys',
        '/sdcard/switch/prod.keys'
      )) {
        Invoke-Adb @('shell', "[ -f '$remote' ]") 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
          Write-Host "Pulling prod.keys from device ($remote) -> $Keys"
          New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Keys) | Out-Null
          Invoke-Adb @('pull', $remote, $Keys) | Out-Null
          if ($LASTEXITCODE -eq 0 -and (Test-Path $Keys)) { break }
        }
      }
    }

    if ($Repo -and (Test-Path $Keys)) {
      $env:PATH = "$(Split-Path -Parent $Adb);$env:PATH"
      if ($env:DEVICE) { $env:ANDROID_SERIAL = $env:DEVICE }
      $bat = Join-Path $Repo 'peanuts\scripts\peanuts-build.bat'
      $buildArgs = @($RomFiles) + @('--keys', $Keys, '--dest', $RemoteDir)
      if ($DryRun -eq '1') { $buildArgs += '--dry-run' } else { $buildArgs += '--push' }
      Write-Host "Running host build via $bat..."
      & $bat @buildArgs
      if ($LASTEXITCODE -eq 0) {
        $DidHost = $true
        if ($DryRun -ne '1') {
          try {
            $ScanId = "scan-$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())"
            Invoke-Adb @('shell', 'am', 'start', '-n', "$Pkg/dev.peanuts.ctl.Command", '-e', 'cmd', 'scan', '-e', 'id', $ScanId) | Out-Null
          } catch { }
        }
        Write-Host 'Host build completed.'
      }
    }
    if (-not $DidHost) {
      if ($Fallback -ne '1') { throw 'host build unavailable/failed and FALLBACK=0' }
      Write-Host 'Falling back to on-device build...'
    }
  }

  if (-not $DidHost) {
    if ($DryRun -eq '1') {
      Write-Host 'DRY_RUN=1 set; skipping on-device push/build.'
      exit 0
    }

    $PushedRemote = [System.Collections.Generic.List[string]]::new()
    Invoke-Adb @('shell', "mkdir -p '$RemoteDir'") | Out-Null
    foreach ($f in $RomFiles) {
      $leaf = Split-Path -Leaf $f
      Write-Host "  -> $leaf"
      Invoke-Adb @('push', $f, "$RemoteDir/")
      $PushedRemote.Add("$RemoteDir/$leaf")
    }

    $StatusPath = "/sdcard/Android/data/$Pkg/files/ctl/status.json"
    $ScanId = "scan-$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())"
    Write-Host "Triggering library rescan ($ScanId)..."
    Invoke-Adb @('shell', 'am', 'start', '-n', "$Pkg/dev.peanuts.ctl.Command", '-e', 'cmd', 'scan', '-e', 'id', $ScanId) | Out-Null

    $Status = $null
    for ($i = 0; $i -lt 60; $i++) {
      $raw = (Invoke-Adb @('shell', "cat '$StatusPath' 2>/dev/null") -join "`n")
      if ($raw) {
        try {
          $Status = $raw | ConvertFrom-Json
          $lr = $Status.last_result
          $scanning = $Status.screen.home.scanning
          if ($lr.id -eq $ScanId -and -not $lr.pending -and -not $scanning) { break }
          if ($lr.id -eq $ScanId -and -not $lr.pending -and $lr.ok -eq $false) {
            throw "scan failed: $($lr.message)"
          }
        } catch { }
      }
      Start-Sleep -Seconds 2
    }

    $ToBuild = @($Status.library | Where-Object { $_.state -eq 'build' })
    if ($ToBuild.Count -eq 0) {
      Write-Host 'No games need building.'
      exit 0
    }

    foreach ($row in $ToBuild) {
      Write-Host "  build: $($row.name) ($($row.title_id))"
    }
    if ($Build -eq '0') {
      Write-Host 'BUILD=0 set; skipping build trigger.'
      exit 0
    }
    $QueuedIds = [System.Collections.Generic.List[string]]::new()
    foreach ($row in $ToBuild) {
      $bid = "build-$($row.title_id)-$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())"
      Write-Host "Queueing build: $($row.name) ($($row.title_id))"
      Invoke-Adb @('shell', 'am', 'start', '-n', "$Pkg/dev.peanuts.ctl.Command", '-e', 'cmd', 'build', '-e', 'title_id', $row.title_id, '-e', 'id', $bid) | Out-Null
      $QueuedIds.Add([string]$row.title_id)
      Start-Sleep -Seconds 2
    }
    if ($Cleanup -eq '1' -and $QueuedIds.Count -gt 0) {
      Write-Host 'Waiting for build(s) to finish before deleting pushed source files...'
      $AllReady = $false
      for ($i = 0; $i -lt 360; $i++) {
        $raw = (Invoke-Adb @('shell', "cat '$StatusPath' 2>/dev/null") -join "`n")
        if ($raw) {
          try {
            $st = $raw | ConvertFrom-Json
            if ($st.build.failed -and ($QueuedIds -contains $st.build.title_id)) {
              Write-Warning "build failed ($($st.build.error)); keeping pushed files."
              break
            }
            $states = @{}
            foreach ($r in $st.library) { $states[$r.title_id] = $r.state }
            if (($QueuedIds | Where-Object { $states[$_] -ne 'ready' }).Count -eq 0) {
              $AllReady = $true
              break
            }
          } catch { }
        }
        Start-Sleep -Seconds 10
      }
      if ($AllReady) {
        Write-Host "Deleting pushed source files from $RemoteDir..."
        foreach ($rf in $PushedRemote) { Invoke-Adb @('shell', "rm -f '$rf'") | Out-Null }
        Write-Host 'Cleanup complete.'
      } else {
        Write-Warning "builds not confirmed ready; keeping pushed files in $RemoteDir."
      }
    } else {
      Write-Host "Build(s) queued. Monitor: adb shell cat '$StatusPath'"
    }
  }
} finally {
  Remove-Item -Path $Stage -Recurse -Force -ErrorAction SilentlyContinue
}

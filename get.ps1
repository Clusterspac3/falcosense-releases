# FalcoSense one-line installer/updater for Windows (run in an ELEVATED PowerShell).
#
#   irm https://raw.githubusercontent.com/Clusterspac3/falcosense-releases/main/get.ps1 | iex
#
# Fresh machine -> downloads the install package from the latest GitHub Release, verifies its SHA-256, runs install.ps1.
# Already there -> downloads the signed .fsupdate and hands it to the installed updater (health gate + automatic rollback).
#
# Options (set before running, e.g.  $env:FALCOSENSE_TOKEN='ghp_...'):
#   FALCOSENSE_VERSION  specific release (e.g. 1.2.0) instead of the latest
#   FALCOSENSE_TOKEN    GitHub token with read access - REQUIRED while the repo is private
#   FALCOSENSE_REPO     owner/name override
#   FALCOSENSE_ROLLBACK=1      undo the last update (keeps your current data)
#   FALCOSENSE_RESTORE_DATA=1  with ROLLBACK: also put the data back to how it was before that update
function Install-FalcoSense {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $repo = if ($env:FALCOSENSE_REPO) { $env:FALCOSENSE_REPO } else { 'Clusterspac3/falcosense-releases' }
    $version = if ($env:FALCOSENSE_VERSION) { $env:FALCOSENSE_VERSION } else { 'latest' }
    $installDir = Join-Path $env:ProgramFiles 'FalcoSense'

    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { throw 'Run this in an elevated PowerShell (right-click PowerShell > Run as administrator).' }
    if (-not [Environment]::Is64BitOperatingSystem) { throw '64-bit Windows is required.' }

    if ($env:FALCOSENSE_ROLLBACK -eq '1') {
        $updater = Join-Path $installDir 'bin\update.ps1'
        if (-not ((Test-Path $updater) -and (Select-String -Quiet -SimpleMatch '-Rollback' $updater))) { throw 'This installation has no rollback yet (it comes with the next update).' }
        $extra = @('-Rollback'); if ($env:FALCOSENSE_RESTORE_DATA -eq '1') { $extra += '-WithData' }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updater @extra
        if ($LASTEXITCODE -ne 0) { throw "Rollback did not complete (exit $LASTEXITCODE) - see the messages above." }
        return
    }

    $headers = @{ 'User-Agent' = 'falcosense-get' }
    if ($env:FALCOSENSE_TOKEN) { $headers['Authorization'] = "Bearer $($env:FALCOSENSE_TOKEN)" }
    $api = "https://api.github.com/repos/$repo/releases/" + $(if ($version -eq 'latest') { 'latest' } else { "tags/v$($version.TrimStart('v'))" })
    Write-Host "Looking up release ($version) in $repo..."
    try { $release = Invoke-RestMethod -Uri $api -Headers ($headers + @{ Accept = 'application/vnd.github+json' }) }
    catch { throw "Could not read the release ($($_.Exception.Message)). If the repo is private set `$env:FALCOSENSE_TOKEN first." }

    $update = (Test-Path (Join-Path $installDir 'api\FalcoSense.API.exe')) -and (Test-Path (Join-Path $installDir 'bin\update.ps1'))
    $pattern = if ($update) { 'win-x64\.fsupdate$' } else { 'windows-install\.zip$' }
    $pkg = $release.assets | Where-Object { $_.name -match $pattern } | Select-Object -First 1
    $sums = $release.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1
    if (-not $pkg -or -not $sums) { throw 'Release has no matching package / SHA256SUMS.txt.' }

    $work = Join-Path ([IO.Path]::GetTempPath()) ("falcosense-get-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $dl = $headers + @{ Accept = 'application/octet-stream' }
        Write-Host "Downloading $($pkg.name)..."
        Invoke-WebRequest -Uri $pkg.url -Headers $dl -OutFile (Join-Path $work $pkg.name) -UseBasicParsing
        Invoke-WebRequest -Uri $sums.url -Headers $dl -OutFile (Join-Path $work 'SHA256SUMS.txt') -UseBasicParsing
        $line = Get-Content (Join-Path $work 'SHA256SUMS.txt') | Where-Object { $_ -match ([regex]::Escape($pkg.name) + '$') } | Select-Object -First 1
        $expect = if ($line) { ($line -split '\s+')[0].ToLower() } else { '' }
        $actual = (Get-FileHash (Join-Path $work $pkg.name) -Algorithm SHA256).Hash.ToLower()
        if (-not $expect -or $expect -ne $actual) { throw "CHECKSUM MISMATCH for $($pkg.name) - refusing to continue." }
        Write-Host 'Checksum OK.'

        if ($update) {
            Write-Host 'Existing install found - applying signed update (automatic rollback if the new version is unhealthy)...'
            # Use the updater that ships in the new package (it may protect more than the installed
            # one), but only after the installed updater has verified the package's signature.
            $updater = Join-Path $installDir 'bin\update.ps1'
            $file = Join-Path $work $pkg.name
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updater -Check $file | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'The package failed verification.' }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [IO.Compression.ZipFile]::OpenRead($file)
            try {
                $entry = $zip.GetEntry('payload/bin/update.ps1')
                if ($entry) { $updater = Join-Path $work 'update.ps1'; [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $updater) }
            }
            finally { $zip.Dispose() }
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updater $file
            if ($LASTEXITCODE -ne 0) { throw "Update failed (exit $LASTEXITCODE) - see the messages above." }
        } else {
            Write-Host 'Fresh install...'
            Expand-Archive -Path (Join-Path $work $pkg.name) -DestinationPath (Join-Path $work 'pkg')
            $dir = Get-ChildItem (Join-Path $work 'pkg') -Directory | Select-Object -First 1
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir.FullName 'install.ps1')
            if ($LASTEXITCODE -ne 0) { throw "Install failed (exit $LASTEXITCODE) - see the messages above." }
        }
    } finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
}
Install-FalcoSense

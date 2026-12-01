param(
    [ValidateSet('status', 'apply', 'upgrade')][string]$Operation = 'apply',
    [string]$RequestedVersion
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $env:DOTBOT_INSTALL_REPO_ROOT 'install\lib\lifecycle\PowerShell.psm1') -Force

$dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local\share' }
$installDir = Join-Path $dataHome 'fzf'
$binary = Join-Path $installDir 'bin\fzf.exe'

function Get-FzfRelease {
    param([string]$Version)

    $uri = if ($Version) {
        "https://api.github.com/repos/junegunn/fzf/releases/tags/v$($Version.TrimStart('v'))"
    } else {
        'https://api.github.com/repos/junegunn/fzf/releases/latest'
    }
    $release = Invoke-RestMethod -Uri $uri -Headers @{
        Accept = 'application/vnd.github+json'
        'User-Agent' = 'dotbot-fzf-installer'
    }
    $releaseVersion = ([string]$release.tag_name).TrimStart('v')
    $assetName = "fzf-$releaseVersion-windows_amd64.zip"
    $assets = @($release.assets | Where-Object { $_.name -eq $assetName })
    if ($releaseVersion -notmatch '^[0-9]' -or $assets.Count -ne 1) {
        throw "Could not resolve the Windows x64 asset for fzf $releaseVersion"
    }
    return [pscustomobject]@{
        Asset = $assets[0]
        Tag = [string]$release.tag_name
        Version = $releaseVersion
    }
}

function Get-FzfState {
    if (-not (Test-Path -LiteralPath $binary -PathType Leaf)) {
        return 'absent'
    }
    $null = (& $binary --version 2>$null | Out-String)
    if ($LASTEXITCODE -ne 0) {
        return 'drifted'
    }
    return 'current'
}

function Install-Fzf {
    param([string]$Version)

    $release = Get-FzfRelease -Version $Version
    $runtimeItems = @('bin', 'plugin', 'shell', 'LICENSE')
    New-Item -ItemType Directory -Force -Path $dataHome | Out-Null
    $work = New-DotbotInstallerDirectory -Parent $dataHome -Prefix 'fzf.install'
    $destination = Join-Path $work.Parent.FullName 'fzf'
    $temporaryDir = Join-Path $work.FullName 'extract'
    $sourceArchivePath = Join-Path $work.FullName 'source.zip'
    $binaryArchivePath = Join-Path $work.FullName 'binary.zip'
    $backupDir = Join-Path $work.FullName 'previous'
    $lockPath = "$destination.install.lock"
    $locked = $false
    $previousMoved = $false
    $replacementPlaced = $false
    $keepWork = $false

    try {
        Write-DotbotInstallerDiagnostic "Installing fzf $($release.Tag) into $installDir"
        Invoke-WebRequest -Uri "https://github.com/junegunn/fzf/archive/refs/tags/$($release.Tag).zip" -OutFile $sourceArchivePath
        Expand-Archive -LiteralPath $sourceArchivePath -DestinationPath $temporaryDir
        $sourceDirectories = @(Get-ChildItem -LiteralPath $temporaryDir -Directory | Where-Object { $_.Name -like 'fzf-*' })
        if ($sourceDirectories.Count -ne 1) {
            throw "Could not resolve the fzf source directory for $($release.Tag)"
        }
        $sourceDir = $sourceDirectories[0].FullName

        Invoke-WebRequest -Uri $release.Asset.browser_download_url -OutFile $binaryArchivePath
        New-Item -ItemType Directory -Force -Path (Join-Path $sourceDir 'bin') | Out-Null
        Expand-Archive -LiteralPath $binaryArchivePath -DestinationPath (Join-Path $sourceDir 'bin') -Force
        foreach ($item in $runtimeItems) {
            if (-not (Test-Path -LiteralPath (Join-Path $sourceDir $item))) {
                throw "fzf release is missing runtime item: $item"
            }
        }
        $stagedBinary = Join-Path $sourceDir 'bin\fzf.exe'
        $null = & $stagedBinary --version
        if ($LASTEXITCODE -ne 0) {
            throw 'Staged fzf binary validation failed'
        }

        New-Item -ItemType Directory -Path $lockPath -ErrorAction Stop | Out-Null
        $locked = $true
        $existing = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
        if ($existing) {
            if (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Refusing to replace non-directory or reparse point fzf installation: $destination"
            }
            [IO.Directory]::Move($destination, $backupDir)
            $previousMoved = $true
        }
        [IO.Directory]::Move($sourceDir, $destination)
        $replacementPlaced = $true
        $null = & $binary --version
        if ($LASTEXITCODE -ne 0) {
            throw 'Active fzf binary validation failed'
        }
    } catch {
        try {
            if ($replacementPlaced) {
                [IO.Directory]::Move($destination, $sourceDir)
            }
            if ($previousMoved) {
                [IO.Directory]::Move($backupDir, $destination)
            }
        } catch {
            $keepWork = $true
            Write-DotbotInstallerDiagnostic "fzf rollback failed. Recovery files are in $($work.FullName): $_"
        }
        throw
    } finally {
        try {
            if ($locked) {
                [IO.Directory]::Delete($lockPath)
            }
        } finally {
            if (-not $keepWork) {
                Remove-DotbotInstallerDirectory -Directory $work -Parent $dataHome
            }
        }
    }
}

Invoke-DotbotInstaller {
    $state = Get-FzfState
    if ($Operation -eq 'status' -or ($Operation -eq 'apply' -and $state -eq 'current')) {
        return $state
    }
    Install-Fzf -Version $RequestedVersion
    return (Get-FzfState)
}

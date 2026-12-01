$script:InstallerStates = @(
    'absent',
    'blocked',
    'current',
    'drifted',
    'unsupported',
    'update-available'
)

function Write-DotbotInstallerDiagnostic {
    param([Parameter(Mandatory)][string]$Message)

    [Console]::Error.WriteLine($Message)
}

function New-DotbotInstallerDirectory {
    param(
        [Parameter(Mandatory)][string]$Parent,
        [Parameter(Mandatory)][string]$Prefix
    )

    if ([IO.Path]::GetFileName($Prefix) -ne $Prefix) {
        throw "Expected a directory name prefix: $Prefix"
    }
    $root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Parent)
    $path = Join-Path $root "$Prefix.$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $path -ErrorAction Stop
}

function Remove-DotbotInstallerDirectory {
    param(
        [Parameter(Mandatory)][IO.DirectoryInfo]$Directory,
        [Parameter(Mandatory)][string]$Parent
    )

    $root = [IO.DirectoryInfo]($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Parent))
    if (-not $Directory.Parent -or
        $Directory.Parent.FullName.TrimEnd('/', '\') -ne $root.FullName.TrimEnd('/', '\')) {
        throw "Refusing to clean directory outside its installation boundary: $Directory"
    }
    if (-not (Test-Path -LiteralPath $Directory.FullName)) {
        return
    }
    $item = Get-Item -LiteralPath $Directory.FullName -Force
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Refusing to recursively clean a non-directory or reparse point: $Directory"
    }
    Remove-Item -LiteralPath $Directory.FullName -Recurse -Force
}

function Invoke-DotbotInstaller {
    param([Parameter(Mandatory)][scriptblock]$Handler)

    try {
        $results = @(& $Handler)
        if ($results.Count -ne 1 -or $results[0] -notin $script:InstallerStates) {
            throw "Installer returned an invalid lifecycle result: $($results -join ', ')"
        }
        [Console]::Out.WriteLine([string]$results[0])
    } catch {
        Write-DotbotInstallerDiagnostic $_.Exception.Message
        exit 1
    }
}

function Invoke-DotbotCapturedCommand {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [Parameter(Mandatory)][string[]]$ArgumentList
    )

    $output = (& $FilePath @ArgumentList 2>&1 | Out-String).Trim()
    [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = $output
    }
}

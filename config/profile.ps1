$profileItem = Get-Item -LiteralPath $PSCommandPath -Force
$profileTarget = @($profileItem.Target)[0]
$profilePath = if (-not $profileTarget) {
    $profileItem.FullName
} elseif ([IO.Path]::IsPathRooted($profileTarget)) {
    $profileTarget
} else {
    Join-Path $profileItem.DirectoryName $profileTarget
}
$profilePath = [IO.Path]::GetFullPath($profilePath)
$profileRoot = Split-Path -Parent $profilePath
$env:DOTFILES_ROOT = Split-Path -Parent $profileRoot

# Load the shared environment from the checkout selected by this profile.
. "$profileRoot\powershell\functions.ps1"
$isInteractive = Test-InteractiveShell
. "$profileRoot\environment.ps1"

$powershellConfig = Join-Path $env:XDG_CONFIG_HOME 'powershell'
if (Test-Path -LiteralPath "$powershellConfig\integrations.ps1" -PathType Leaf) {
    . "$powershellConfig\integrations.ps1" -Interactive:$isInteractive
}

if ($isInteractive) {
    if (Test-Path -LiteralPath "$powershellConfig\settings.ps1" -PathType Leaf) { . "$powershellConfig\settings.ps1" }
    if (Test-Path -LiteralPath "$powershellConfig\plugins.ps1" -PathType Leaf) { . "$powershellConfig\plugins.ps1" }
    if (Test-Path -LiteralPath "$powershellConfig\aliases.ps1" -PathType Leaf) { . "$powershellConfig\aliases.ps1" }
    if (Test-Path -LiteralPath "$powershellConfig\prompt.ps1" -PathType Leaf) { . "$powershellConfig\prompt.ps1" }
}

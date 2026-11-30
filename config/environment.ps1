# Shared environment for PowerShell startup and the recipe launcher.
# The launcher runs before config links exist, so source from its checkout.
. "$env:DOTFILES_ROOT\config\powershell\machine.ps1"

if (Test-Path -LiteralPath "$HOME\.profile_local_before.ps1" -PathType Leaf) {
    . "$HOME\.profile_local_before.ps1"
}

. "$env:DOTFILES_ROOT\config\powershell\xdg.ps1"
. "$env:DOTFILES_ROOT\config\powershell\bootstrap.ps1"
. "$env:DOTFILES_ROOT\config\powershell\external.ps1"

if (Test-Path -LiteralPath "$HOME\.profile_local_after.ps1" -PathType Leaf) {
    . "$HOME\.profile_local_after.ps1"
}

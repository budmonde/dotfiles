param(
    [switch]$Interactive
)

###############################################################################
# Fast Node Managed (fnm)
###############################################################################
# Base activation exposes Node and npm in every shell;
# directory switching is interactive-only.
$hasFnmActivation = [IO.Directory]::Exists($env:FNM_MULTISHELL_PATH) -and
    ($env:PATH -split [IO.Path]::PathSeparator) -contains $env:FNM_MULTISHELL_PATH
if (($Interactive -or -not $hasFnmActivation) -and (Get-Command fnm -ErrorAction SilentlyContinue)) {
    $fnmArguments = @('env', '--shell', 'powershell')
    if ($Interactive) {
        $fnmArguments += '--use-on-cd'
    }
    & fnm @fnmArguments | Out-String | Invoke-Expression
}

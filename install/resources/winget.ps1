param(
    [Parameter(Mandatory, Position = 0, ParameterSetName = 'Package')][string]$PackageId,
    [Parameter(Position = 1, ParameterSetName = 'Package')]
    [ValidateSet('status', 'apply', 'upgrade')][string]$Operation = 'apply',
    [Parameter(ParameterSetName = 'Package')][string]$RequestedVersion,
    [Parameter(Mandatory, ParameterSetName = 'Desktop')][guid]$DesktopPipe
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\lib\lifecycle\PowerShell.psm1') -Force
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = [Security.Principal.WindowsPrincipal]::new($me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# Explorer does not inherit the caller's streams. Return diagnostics and state over one connection.
if ($DesktopPipe) {
    $pipe = [IO.Pipes.NamedPipeServerStream]::new("winget-$DesktopPipe", 'InOut', 1, 'Byte', 'Asynchronous')
    try {
        if (!$pipe.WaitForConnectionAsync().Wait(15000)) { exit 1 }
        $request = [IO.BinaryReader]::new($pipe).ReadString() | ConvertFrom-Json
        $log = [IO.StringWriter]::new()
        [Console]::SetError($log)
        try {
            if ($admin -or $me.User.Value -ne $request.User) { throw 'Expected the same non-admin account.' }
            $state = Invoke-WinGetPackage -PackageId $request.Id -Operation $request.Op -RequestedVersion $request.Version
        } catch {
            $log.WriteLine($_.Exception.Message)
        }
        $writer = [IO.BinaryWriter]::new($pipe)
        $writer.Write($log.ToString().TrimEnd())
        $writer.Write([string]$state)
    } finally { $pipe.Dispose() }
    return
}

Invoke-DotbotInstaller {
    if (!$admin) {
        return Invoke-WinGetPackage -PackageId $PackageId -Operation $Operation -RequestedVersion $RequestedVersion
    }

    $windows = (New-Object -ComObject Shell.Application).Windows()
    $location, $root, $hwnd = [object]0, [object]0, 0
    $desktop = $windows.FindWindowSW([ref]$location, [ref]$root, 8, [ref]$hwnd, 1)
    if (!$desktop) { throw 'An elevated install needs an interactive Explorer desktop.' }

    $id = [guid]::NewGuid()
    $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', "winget-$id", 'InOut', 'None', 'Anonymous')
    try {
        $options = '-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" -DesktopPipe {1}' -f $PSCommandPath, $id
        $desktop.Document.Application.ShellExecute((Get-Process -Id $PID).Path, $options, $env:SystemRoot, 'open', 0)
        $pipe.Connect(15000)
        $request = @{ User = $me.User.Value; Id = $PackageId; Op = $Operation; Version = $RequestedVersion }
        [IO.BinaryWriter]::new($pipe).Write(($request | ConvertTo-Json -Compress))
        $reader = [IO.BinaryReader]::new($pipe)
        $message = $reader.ReadString()
        $state = $reader.ReadString()
        if (!$state) { throw $message }
        if ($message) { Write-DotbotInstallerDiagnostic $message }
        return $state
    } finally { $pipe.Dispose() }
}

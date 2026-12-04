param([Parameter(Mandatory)][string]$PrivateKey)

$ErrorActionPreference = 'Stop'
$Acl = Get-Acl -LiteralPath $PrivateKey
$Owner = $Acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
$TrustedSids = @($Owner, 'S-1-5-18', 'S-1-5-32-544')
foreach ($Rule in $Acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
    if ($Rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and
        $TrustedSids -notcontains $Rule.IdentityReference.Value -and
        ($Rule.FileSystemRights -band [Security.AccessControl.FileSystemRights]::ReadData)) {
        'exposed'
        return
    }
}
'protected'

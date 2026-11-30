<#
.SYNOPSIS
  Puts Meridian member servers in OU=Servers and links a GPO that sets the password
  policy for their LOCAL accounts (e.g. the built-in Administrator the CPM manages).

.WHY
  The domain policy has MinimumPasswordAge = 1 day. On domain-joined servers that also
  applies to local accounts, so a CPM change soon after onboarding fails (CPM 8004).
  Account-policy settings in a GPO linked to an OU are ignored for DOMAIN accounts but
  DO apply to the local SAM of computers in that OU. So this fixes local accounts only,
  without weakening the domain policy. (Domain service accounts use PSO-CyberArk-Managed.)

.HOW TO RUN (from CALAB-HOST01)
  Invoke-Command -VMName DC01 -Credential $dc -FilePath V:\Lab\Repo2\scripts\07-servers-ou-local-password-gpo.ps1
  Invoke-Command -VMName APP01 -Credential $dc { gpupdate /target:computer /force | Out-Null; net accounts }
#>
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory, GroupPolicy

$domain  = Get-ADDomain
$base    = $domain.DistinguishedName
$ouPath  = "OU=Meridian,$base"
$ouDn    = "OU=Servers,$ouPath"
$gpoName = 'MER-Servers-LocalAccount-PasswordPolicy'

# 1. OU=Servers and move the target servers into it
if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ouDn'")) {
    New-ADOrganizationalUnit -Name Servers -Path $ouPath -ProtectedFromAccidentalDeletion $true
    Write-Host "[+] OU $ouDn"
}
foreach ($c in 'APP01') {
    $comp = Get-ADComputer $c
    if ($comp.DistinguishedName -notlike "*$ouDn") { Move-ADObject $comp -TargetPath $ouDn; Write-Host "[+] Moved $c to OU=Servers" }
}

# 2. GPO with the local-account password policy (Security Settings live in GptTmpl.inf)
$gpo = Get-GPO -Name $gpoName -ErrorAction SilentlyContinue
if (-not $gpo) { $gpo = New-GPO -Name $gpoName -Comment 'Local account password policy for CPM-managed server accounts'; Write-Host "[+] GPO $gpoName" }

$sysvol = "C:\Windows\SYSVOL\domain\Policies\{$($gpo.Id)}"   # local path on the DC (avoids a network hop)
$secDir = "$sysvol\Machine\Microsoft\Windows NT\SecEdit"
New-Item -ItemType Directory -Path $secDir -Force | Out-Null
@'
[Unicode]
Unicode=yes
[System Access]
MinimumPasswordAge = 0
MinimumPasswordLength = 14
PasswordComplexity = 1
PasswordHistorySize = 24
[Version]
signature="$CHICAGO$"
Revision=1
'@ | Set-Content -Path "$secDir\GptTmpl.inf" -Encoding Unicode

# Tell AD the GPO has Security Settings and bump its version so clients pick it up
$gpoDn = "CN={$($gpo.Id)},CN=Policies,CN=System,$base"
$secExt = '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]'
$obj = Get-ADObject $gpoDn -Properties versionNumber, gPCMachineExtensionNames
$newVer = [int]$obj.versionNumber + 1
Set-ADObject $gpoDn -Replace @{ versionNumber = $newVer; gPCMachineExtensionNames = $secExt }
Set-Content -Path "$sysvol\GPT.INI" -Value "[General]`r`nVersion=$newVer" -Encoding ASCII
Write-Host "[+] Security settings written (MinimumPasswordAge 0, MinimumPasswordLength 14), version $newVer"

# 3. Link it to OU=Servers
if (-not ((Get-GPInheritance -Target $ouDn).GpoLinks | Where-Object DisplayName -eq $gpoName)) {
    New-GPLink -Name $gpoName -Target $ouDn | Out-Null
    Write-Host "[+] Linked $gpoName to $ouDn"
}
Write-Host "`nNext: gpupdate /force on APP01, then 'net accounts' should show Minimum password age (days): 0"

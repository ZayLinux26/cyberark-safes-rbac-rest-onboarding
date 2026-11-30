<#
.SYNOPSIS
  Creates the CPM reconcile account in meridian.lab with least-privilege delegation:
  it can reset passwords and unlock users ONLY in OU=Service Accounts. Not a Domain Admin.

.HOW TO RUN (from CALAB-HOST01)
  $dc = Get-Credential MERIDIANLAB\Administrator
  Invoke-Command -VMName DC01 -Credential $dc -FilePath V:\Lab\Repo2\scripts\05-new-reconcile-account.ps1

  The account gets a random password nobody sees; 04-onboard-accounts.ps1 then
  resets it again and vaults it, so the CPM owns it from the start.
#>
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory
$base  = (Get-ADDomain).DistinguishedName
$admOU = "OU=Admin Accounts,OU=Meridian,$base"
$svcOU = "OU=Service Accounts,OU=Meridian,$base"
$nb    = (Get-ADDomain).NetBIOSName
$sam   = 'svc-cpm-reconcile'

if (-not (Get-ADUser -Filter "SamAccountName -eq '$sam'")) {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%*-_'
    $pw = 'Aa1!' + (-join (1..24 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] }))
    New-ADUser -SamAccountName $sam -UserPrincipalName "$sam@$((Get-ADDomain).DNSRoot)" -Name $sam -DisplayName $sam `
        -Description 'CyberArk CPM reconcile account - reset/unlock on OU=Service Accounts only' `
        -Path $admOU -Enabled $true -AccountPassword (ConvertTo-SecureString $pw -AsPlainText -Force)
    Remove-Variable pw
    Write-Host "[+] Created $sam in $admOU"
} else { Write-Host "[=] $sam exists" }

# The CyberArk LDAP plugin (WindowsDomainLDAP) binds with the bare username and
# relies on it matching displayName. Without displayName the bind fails with
# LDAP 49 / CPM 8005 and never reaches a real logon on the DC.
Set-ADUser $sam -DisplayName $sam

# Least-privilege delegation on OU=Service Accounts (descendant user objects only)
$who = "$nb\$sam"
dsacls $svcOU /I:S /G "${who}:CA;Reset Password;user" | Out-Null
dsacls $svcOU /I:S /G "${who}:WP;pwdLastSet;user"     | Out-Null
dsacls $svcOU /I:S /G "${who}:WP;lockoutTime;user"    | Out-Null
Write-Host "[+] Delegated Reset Password + pwdLastSet + lockoutTime on $svcOU"

Write-Host "`n=== Delegation entries for $sam ==="
(dsacls $svcOU) | Select-String $sam

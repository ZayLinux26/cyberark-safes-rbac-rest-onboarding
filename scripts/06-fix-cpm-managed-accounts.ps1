<#
.SYNOPSIS
  Two fixes found during the reconcile break/fix test.

  FIX 1 - Minimum password age blocks CPM changes.
    Default Domain Policy has MinPasswordAge = 1 day. The CPM changes LDAP-platform passwords
    as the account itself, so any change within 24h of the last one fails (CPM error 8004).
    Fix: a fine-grained password policy (PSO) for CPM-managed accounts with MinPasswordAge 0,
    stronger length (20) and no expiry pressure (the CPM rotates them anyway).

  FIX 2 - Re-sync the reconcile account with a CPM-safe password.
    svc-cpm-reconcile never reached AD (no 4624/4625 on DC01) and failed with 8005.
    Sets a new random password (letters, digits, - and _ only) in AD AND in the Vault
    in one go, via PUT .../Password/Update. Nobody sees it; it is never printed.

.EXAMPLE (from CALAB-HOST01)
  $cred = Get-Credential a.reyes
  $dc   = Get-Credential MERIDIANLAB\Administrator
  V:\Lab\Repo2\scripts\06-fix-cpm-managed-accounts.ps1 -Credential $cred -DcCredential $dc
#>
param(
    [Parameter(Mandatory)][PSCredential]$Credential,
    [Parameter(Mandatory)][PSCredential]$DcCredential,
    [string]$PvwaUrl = 'https://pvwa01.meridian.lab/PasswordVault',
    [string[]]$ManagedAccounts = @('svc-backup','svc-reporting','svc-webapp','svc-cpm-reconcile'),
    [string]$ResyncAccount = 'svc-cpm-reconcile'
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---- FIX 1: PSO for CPM-managed accounts ------------------------------------------
Invoke-Command -VMName DC01 -Credential $DcCredential -ArgumentList (,$ManagedAccounts) -ScriptBlock {
    param($accts)
    $name = 'PSO-CyberArk-Managed'
    if (-not (Get-ADFineGrainedPasswordPolicy -Filter "Name -eq '$name'")) {
        New-ADFineGrainedPasswordPolicy -Name $name -Precedence 10 `
            -MinPasswordAge '0.00:00:00' -MaxPasswordAge '0.00:00:00' -MinPasswordLength 20 `
            -ComplexityEnabled $true -PasswordHistoryCount 24 -ReversibleEncryptionEnabled $false `
            -LockoutThreshold 0 -Description 'CPM-managed accounts: CPM may rotate any time'
        Write-Host "[+] Created $name (MinPasswordAge 0, MinLength 20)"
    } else { Write-Host "[=] $name exists" }
    Add-ADFineGrainedPasswordPolicySubject $name -Subjects $accts
    foreach ($a in $accts) {
        $r = Get-ADUserResultantPasswordPolicy $a
        Write-Host ("    {0,-18} -> {1}" -f $a, $r.Name)
    }
}

# ---- FIX 2: re-sync the reconcile account (AD + Vault) ---------------------------------
function New-CpmSafeSecret {
    # Must satisfy BOTH the platform policy (WindowsDomainLDAP: 2 upper, 2 lower, 1 digit,
    # 1 special, no '>') AND the AD PSO (20+ chars). PVWA also rejects manual passwords
    # longer than the platform PasswordLength (now 24), so generate exactly 24.
    $u='ABCDEFGHJKLMNPQRSTUVWXYZ'; $l='abcdefghijkmnopqrstuvwxyz'; $d='23456789'; $s='-_'
    $c = @()
    1..3 | ForEach-Object { $c += $u[(Get-Random -Max $u.Length)]; $c += $l[(Get-Random -Max $l.Length)]; $c += $d[(Get-Random -Max $d.Length)] }
    $c += $s[0], $s[1]
    $all = $u+$l+$d
    while ($c.Count -lt 24) { $c += $all[(Get-Random -Max $all.Length)] }
    -join ($c | Sort-Object { Get-Random })
}
$body = @{ username=$Credential.UserName; password=$Credential.GetNetworkCredential().Password } | ConvertTo-Json
$hdr  = @{ Authorization = (Invoke-RestMethod -Method Post -Uri "$PvwaUrl/API/auth/LDAP/Logon" -Body $body -ContentType 'application/json') }
try {
    $acct = (Invoke-RestMethod -Uri "$PvwaUrl/API/Accounts?search=$ResyncAccount" -Headers $hdr).value |
            Where-Object userName -eq $ResyncAccount
    $secret = New-CpmSafeSecret
    $sec = ConvertTo-SecureString $secret -AsPlainText -Force
    # Vault FIRST: if the platform policy rejects the password (EPVWF061E), stop before AD
    # changes, so the two never drift apart.
    Invoke-RestMethod -Method Post -Uri "$PvwaUrl/API/Accounts/$($acct.id)/Password/Update" -Headers $hdr `
        -Body (@{ ChangeEntireGroup = $false; NewCredentials = $secret } | ConvertTo-Json) -ContentType 'application/json' | Out-Null
    Invoke-Command -VMName DC01 -Credential $DcCredential -ArgumentList $ResyncAccount, $sec -ScriptBlock {
        param($u,$p)
        Set-ADAccountPassword -Identity $u -Reset -NewPassword $p
        # FIX 3: the CPM LDAP plugin binds with the bare username and matches it on displayName.
        Set-ADUser -Identity $u -DisplayName $u }
    Remove-Variable secret, sec
    Write-Host "[+] $ResyncAccount re-synced in AD and the Vault (id $($acct.id))"
}
finally { try { Invoke-RestMethod -Method Post -Uri "$PvwaUrl/API/auth/Logoff" -Headers $hdr | Out-Null } catch {} }

<#
.SYNOPSIS
  Bulk-onboards privileged accounts from a CSV into CyberArk Safes via the PVWA REST API.

.DESCRIPTION
  For each row in meridian-accounts.csv:
   1. Skips it if the account is already in that Safe
   2. Generates a random 24-char password and sets it on the AD account (DC01, PowerShell Direct)
   3. Onboards the account with that password, CPM management on
  The password only ever lives in memory: no human sees it, it is never printed or logged.
  From then on the CPM owns it.

.EXAMPLE  (from CALAB-HOST01)
  $cred = Get-Credential a.reyes                       # CA-PAM-Admins (Safe manager)
  $dc   = Get-Credential MERIDIANLAB\Administrator     # to set the AD password
  V:\Lab\Repo2\scripts\04-onboard-accounts.ps1 -Credential $cred -DcCredential $dc
#>
param(
    [Parameter(Mandatory)][PSCredential]$Credential,
    [Parameter(Mandatory)][PSCredential]$DcCredential,
    [string]$PvwaUrl     = 'https://pvwa01.meridian.lab/PasswordVault',
    [string]$AccountsCsv = (Join-Path $PSScriptRoot '..\data\meridian-accounts.csv'),
    [string]$DcVmName    = 'DC01'
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function New-RandomSecret {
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

function Invoke-Pvwa($Method, $Path, $Body) {
    $req = @{ Method = $Method; Uri = "$PvwaUrl/API/$Path"; Headers = $script:hdr
              ContentType = 'application/json' }
    if ($Body) { $req.Body = ($Body | ConvertTo-Json -Depth 5) }
    Invoke-RestMethod @req
}

# ---- Logon ---------------------------------------------------------------------
$logonBody = @{ username = $Credential.UserName
                password = $Credential.GetNetworkCredential().Password } | ConvertTo-Json
$script:hdr = @{ Authorization = (Invoke-RestMethod -Method Post `
                   -Uri "$PvwaUrl/API/auth/LDAP/Logon" -Body $logonBody -ContentType 'application/json') }
Write-Host "Logged on to PVWA as $($Credential.UserName) (LDAP)"

$results = @()
try {
    foreach ($a in Import-Csv $AccountsCsv) {
        $q = "Accounts?search=$([uri]::EscapeDataString($a.UserName))&filter=safeName%20eq%20$([uri]::EscapeDataString($a.SafeName))"
        $existing = (Invoke-Pvwa Get $q).value | Where-Object { $_.userName -eq $a.UserName -and $_.address -eq $a.Address }
        if ($existing) {
            Write-Host "[=] $($a.UserName) already in $($a.SafeName)"
            $results += [pscustomobject]@{ UserName=$a.UserName; Safe=$a.SafeName; Platform=$a.PlatformId; Result='Exists'; AccountId=$existing.id }
            continue
        }

        # 1. Set a fresh random password in AD (nobody ever sees it)
        $secret = New-RandomSecret
        $sec    = ConvertTo-SecureString $secret -AsPlainText -Force
        Invoke-Command -VMName $DcVmName -Credential $DcCredential -ArgumentList $a.UserName, $sec -ScriptBlock {
            param($u, $p) Set-ADAccountPassword -Identity $u -Reset -NewPassword $p
        }

        # 2. Onboard it
        $acct = Invoke-Pvwa Post 'Accounts' @{
            safeName   = $a.SafeName
            platformId = $a.PlatformId
            address    = $a.Address
            userName   = $a.UserName
            secretType = 'password'
            secret     = $secret
            secretManagement = @{ automaticManagementEnabled = $true }
        }
        Remove-Variable secret, sec
        Write-Host "[+] $($a.UserName) onboarded to $($a.SafeName) on $($a.PlatformId)"
        $results += [pscustomobject]@{ UserName=$a.UserName; Safe=$a.SafeName; Platform=$a.PlatformId; Result='Onboarded'; AccountId=$acct.id }
    }
}
finally {
    try { Invoke-Pvwa Post 'auth/Logoff' $null | Out-Null } catch {}
    Write-Host "Logged off."
}

"`n=== Onboarding summary ===" | Write-Host
$results | Format-Table -AutoSize

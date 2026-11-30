<#
.SYNOPSIS
  Privileged account compliance report for the Meridian Vault (PVWA REST API).

.DESCRIPTION
  Pulls every account and every Safe membership the caller can see and writes:
    reports\accounts-YYYYMMDD-HHmm.csv       one row per account, with CPM status and ages
    reports\safe-members-YYYYMMDD-HHmm.csv   who can do what in each Safe
    reports\compliance-YYYYMMDD-HHmm.html    one-page summary for an auditor
  Each account is flagged when:
    - CPM management is off                      (UNMANAGED)
    - the CPM's last action failed               (CPM FAILURE)
    - it hasn't been verified in -MaxVerifyDays   (STALE VERIFY)
    - its password is older than -MaxPasswordDays (PASSWORD AGE)
  Read-only: it never retrieves a password.

.EXAMPLE  (from CALAB-HOST01)
  $cred = Get-Credential a.reyes      # CA-PAM-Admins; an Auditors member works too
  V:\Lab\Repo2\scripts\08-compliance-report.ps1 -Credential $cred
#>
param(
    [Parameter(Mandatory)][PSCredential]$Credential,
    [string]$PvwaUrl         = 'https://pvwa01.meridian.lab/PasswordVault',
    [string]$OutDir          = (Join-Path $PSScriptRoot '..\reports'),
    [int]$MaxVerifyDays      = 7,
    [int]$MaxPasswordDays    = 30,
    # Documented, risk-accepted exceptions: Safe or 'Safe/UserName' -> reason shown in the report
    [hashtable]$Exceptions   = @{ 'VaultInternal' = 'Vault LDAP bind account; rotated manually per runbook' }
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$api = "$PvwaUrl/API"
function From-Epoch($s) { if ($s) { [DateTimeOffset]::FromUnixTimeSeconds([int64]$s).LocalDateTime } }

$body = @{ username = $Credential.UserName; password = $Credential.GetNetworkCredential().Password } | ConvertTo-Json
$h = @{ Authorization = (Invoke-RestMethod -Method Post -Uri "$api/auth/LDAP/Logon" -Body $body -ContentType application/json) }
try {
    # --- Accounts (paged) ---
    $accounts = @(); $url = "$api/Accounts?limit=100"
    while ($url) {
        $r = Invoke-RestMethod -Uri $url -Headers $h
        $accounts += $r.value
        $url = if ($r.nextLink) { "$PvwaUrl/$($r.nextLink)" } else { $null }
    }
    $now = Get-Date
    $rows = foreach ($a in $accounts) {
        $sm = $a.secretManagement
        $verified = From-Epoch $sm.lastVerifiedTime
        $changed  = From-Epoch $sm.lastModifiedTime
        $flags = @()
        if (-not $sm.automaticManagementEnabled)                            { $flags += 'UNMANAGED' }
        if ($sm.status -eq 'failure')                                        { $flags += 'CPM FAILURE' }
        if (-not $verified -or ($now - $verified).TotalDays -gt $MaxVerifyDays)  { $flags += 'STALE VERIFY' }
        if ($changed -and ($now - $changed).TotalDays -gt $MaxPasswordDays)  { $flags += 'PASSWORD AGE' }
        $exc = $Exceptions["$($a.safeName)/$($a.userName)"]; if (-not $exc) { $exc = $Exceptions[$a.safeName] }
        if ($flags -and $exc) { $flags = @("ACCEPTED: $exc") }
        [pscustomobject]@{
            Safe         = $a.safeName
            Platform     = $a.platformId
            Address      = $a.address
            UserName     = $a.userName
            Managed      = [bool]$sm.automaticManagementEnabled
            CpmStatus    = $sm.status
            LastVerified = $verified
            LastChanged  = $changed
            LastReconciled = From-Epoch $sm.lastReconciledTime
            Findings     = ($flags -join '; ')
            AccountId    = $a.id
        }
    }

    # --- Safes and members ---
    $safes = (Invoke-RestMethod -Uri "$api/Safes?limit=200" -Headers $h).value |
             Where-Object { $_.safeName -like 'MER-*' }
    $members = foreach ($s in $safes) {
        foreach ($m in (Invoke-RestMethod -Uri "$api/Safes/$([uri]::EscapeDataString($s.safeName))/Members" -Headers $h).value) {
            $p = $m.permissions
            [pscustomobject]@{
                Safe          = $s.safeName
                Member        = $m.memberName
                Type          = $m.memberType
                UseAccounts   = $p.useAccounts
                Retrieve      = $p.retrieveAccounts
                ManageSafe    = $p.manageSafe
                ManageMembers = $p.manageSafeMembers
                Approver      = [bool]$p.requestsAuthorizationLevel1
                ViewAudit     = $p.viewAuditLog
            }
        }
    }
}
finally { Invoke-RestMethod -Method Post -Uri "$api/auth/Logoff" -Headers $h | Out-Null }

# --- Write the evidence ---
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$rows    | Export-Csv (Join-Path $OutDir "accounts-$stamp.csv")     -NoTypeInformation
$members | Export-Csv (Join-Path $OutDir "safe-members-$stamp.csv") -NoTypeInformation

$total   = @($rows).Count
$clean   = @($rows | Where-Object { -not $_.Findings }).Count
$accepted = @($rows | Where-Object { $_.Findings -like 'ACCEPTED*' }).Count
$open    = $total - $clean - $accepted
$css = 'body{font-family:Segoe UI,Arial;margin:24px}table{border-collapse:collapse;font-size:12px;margin-bottom:24px}th,td{border:1px solid #ccc;padding:4px 8px}th{background:#1f3a5f;color:#fff}td:empty{background:#fff}'
$summary = "<h1>Meridian PAM compliance report</h1><p>Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm') by $($Credential.UserName). Accounts: <b>$total</b>. Compliant: <b>$clean</b>. Open findings: <b>$open</b>. Accepted exceptions: <b>$accepted</b>. Thresholds: verify within $MaxVerifyDays days, password age under $MaxPasswordDays days.</p>"
$acctHtml = $rows | Sort-Object Safe, Address | Select-Object Safe, Platform, Address, UserName, Managed, CpmStatus, LastVerified, LastChanged, Findings |
            ConvertTo-Html -Fragment -PreContent '<h2>Privileged account inventory</h2>'
$memHtml  = $members | Sort-Object Safe, Member | ConvertTo-Html -Fragment -PreContent '<h2>Safe membership review</h2>'
$html = ConvertTo-Html -Head "<title>Meridian PAM compliance</title><style>$css</style>" -Body ($summary + $acctHtml + $memHtml)
# highlight findings cells
$html = $html -replace '<td>((?:UNMANAGED|CPM FAILURE|STALE VERIFY|PASSWORD AGE)[^<]*)</td>', '<td style="background:#fde2e1;color:#9b1c1c"><b>$1</b></td>'
$html = $html -replace '<td>(ACCEPTED:[^<]*)</td>', '<td style="background:#fff4d6;color:#7a5200">$1</td>'
$htmlPath = Join-Path $OutDir "compliance-$stamp.html"
$html | Set-Content $htmlPath -Encoding UTF8

$rows | Sort-Object Safe | Format-Table Safe, Address, UserName, CpmStatus, LastVerified, Findings -AutoSize
"Accounts: $total  Compliant: $clean  Open findings: $open  Accepted exceptions: $accepted"
"Report: $htmlPath"

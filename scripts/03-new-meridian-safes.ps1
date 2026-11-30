<#
.SYNOPSIS
  Creates the Meridian Safes and assigns AD group members from two CSV files,
  using the PVWA REST API (v2 Safes/Members endpoints).

.DESCRIPTION
  - Logs on with LDAP (run it as a CA-PAM-Admins member, e.g. a.reyes)
  - Creates each Safe in meridian-safes.csv if missing (CPM = PasswordManager)
  - Adds or updates each group in meridian-safe-members.csv with a role preset
  - Idempotent: re-running updates permissions instead of failing
  - Never prints the session token or passwords

.EXAMPLE  (from CALAB-HOST01, which trusts the Meridian CA and resolves pvwa01)
  $cred = Get-Credential a.reyes
  V:\Lab\Repo2\scripts\03-new-meridian-safes.ps1 -Credential $cred
#>
param(
    [Parameter(Mandatory)][PSCredential]$Credential,
    [string]$PvwaUrl    = 'https://pvwa01.meridian.lab/PasswordVault',
    [string]$SafesCsv   = (Join-Path $PSScriptRoot '..\data\meridian-safes.csv'),
    [string]$MembersCsv = (Join-Path $PSScriptRoot '..\data\meridian-safe-members.csv'),
    [string]$LdapDomain = 'meridian.lab',
    [string]$Cpm        = 'PasswordManager'
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---- Role presets (least privilege). Anything not listed is false. ----------
$roles = @{
  Manager = @('listAccounts','addAccounts','updateAccountContent',
              'updateAccountProperties','initiateCPMAccountManagementOperations',
              'renameAccounts','deleteAccounts','unlockAccounts','manageSafe',
              'manageSafeMembers','viewAuditLog','viewSafeMembers','createFolders',
              'deleteFolders','moveAccountsAndFolders')          # no use / retrieve
  User             = @('useAccounts','retrieveAccounts','listAccounts','viewAuditLog',
                       'accessWithoutConfirmation')
  UserWithApproval = @('useAccounts','retrieveAccounts','listAccounts','viewAuditLog')
  Approver         = @('listAccounts','viewAuditLog','viewSafeMembers',
                       'requestsAuthorizationLevel1')          # cannot use accounts
  Auditor          = @('listAccounts','viewAuditLog','viewSafeMembers')
}
$allPerms = 'useAccounts','retrieveAccounts','listAccounts','addAccounts',
  'updateAccountContent','updateAccountProperties','initiateCPMAccountManagementOperations',
  'specifyNextAccountContent','renameAccounts','deleteAccounts','unlockAccounts','manageSafe',
  'manageSafeMembers','backupSafe','viewAuditLog','viewSafeMembers','accessWithoutConfirmation',
  'createFolders','deleteFolders','moveAccountsAndFolders',
  'requestsAuthorizationLevel1','requestsAuthorizationLevel2'

function Get-PermSet($role) {
    if (-not $roles.ContainsKey($role)) { throw "Unknown role '$role' in members CSV" }
    $p = [ordered]@{}
    foreach ($k in $allPerms) { $p[$k] = $roles[$role] -contains $k }
    $p
}

function Invoke-Pvwa($Method, $Path, $Body) {
    $req = @{ Method = $Method; Uri = "$PvwaUrl/API/$Path"; Headers = $script:hdr
              ContentType = 'application/json' }
    if ($Body) { $req.Body = ($Body | ConvertTo-Json -Depth 5) }
    Invoke-RestMethod @req
}

function Get-StatusCode($err) {
    try { [int]$err.Exception.Response.StatusCode } catch { 0 }
}

# ---- Logon -------------------------------------------------------------------
$logonBody = @{ username = $Credential.UserName
                password = $Credential.GetNetworkCredential().Password } | ConvertTo-Json
$token = Invoke-RestMethod -Method Post -Uri "$PvwaUrl/API/auth/LDAP/Logon" `
           -Body $logonBody -ContentType 'application/json'
$script:hdr = @{ Authorization = $token }
Write-Host "Logged on to PVWA as $($Credential.UserName) (LDAP)"

$summary = @()
try {
    # ---- Safes ---------------------------------------------------------------
    foreach ($s in Import-Csv $SafesCsv) {
        $id = [uri]::EscapeDataString($s.SafeName)
        try {
            Invoke-Pvwa Get "Safes/$id" | Out-Null
            Write-Host "[=] Safe $($s.SafeName) exists"
        } catch {
            if ((Get-StatusCode $_) -ne 404) { throw }
            Invoke-Pvwa Post 'Safes' @{
                safeName                  = $s.SafeName
                description               = $s.Description
                managingCPM               = $Cpm
                numberOfVersionsRetention = [int]$s.VersionsRetention
                olacEnabled               = $false
            } | Out-Null
            Write-Host "[+] Safe $($s.SafeName) created (CPM $Cpm)"
        }
    }

    # ---- Members -------------------------------------------------------------
    foreach ($m in Import-Csv $MembersCsv) {
        $id    = [uri]::EscapeDataString($m.SafeName)
        $perms = Get-PermSet $m.Role
        try {
            Invoke-Pvwa Post "Safes/$id/Members" @{
                memberName  = $m.Group
                searchIn    = $LdapDomain
                memberType  = 'Group'
                permissions = $perms
            } | Out-Null
            $mark = '+'
        } catch {
            if ((Get-StatusCode $_) -ne 409) { throw }
            # Already a member: only update if the permissions actually differ
            $gid = [uri]::EscapeDataString($m.Group)
            $cur = (Invoke-Pvwa Get "Safes/$id/Members/$gid").permissions
            $diff = @($allPerms | Where-Object { [bool]$cur.$_ -ne [bool]$perms[$_] })
            if ($diff.Count -eq 0) {
                $mark = '='
            } else {
                try {
                    Invoke-Pvwa Put "Safes/$id/Members/$gid" @{ permissions = $perms } | Out-Null
                    $mark = '~'
                } catch {
                    # The Vault refuses to let anyone grant a permission they don't hold
                    # themselves (e.g. a PAM admin can't grant Use/Retrieve on Tier 0).
                    Write-Warning "Could not update $($m.Group) on $($m.SafeName): $($_.ErrorDetails.Message)"
                    $mark = '!'
                }
            }
        }
        Write-Host ("[{0}] {1,-24} {2,-16} {3}" -f $mark, $m.SafeName, $m.Group, $m.Role)
        $summary += [pscustomobject]@{ Safe=$m.SafeName; Group=$m.Group; Role=$m.Role
                                       Use=$perms.useAccounts; Retrieve=$perms.retrieveAccounts
                                       NeedsApproval=($perms.useAccounts -and -not $perms.accessWithoutConfirmation)
                                       CanApprove=$perms.requestsAuthorizationLevel1 }
    }

    # ---- Remove the creator's personal Full membership --------------------------
    # CyberArk adds whoever creates a Safe as a Full member (incl. Use/Retrieve).
    # Access should come only from AD groups, so drop the personal entry.
    $me = $Credential.UserName
    foreach ($s in Import-Csv $SafesCsv) {
        $id = [uri]::EscapeDataString($s.SafeName)
        try {
            Invoke-Pvwa Delete "Safes/$id/Members/$([uri]::EscapeDataString($me))/" | Out-Null   # trailing / : IIS 404s on names with a dot (a.reyes) otherwise
            Write-Host "[-] Removed creator $me from $($s.SafeName)"
        } catch {
            if ((Get-StatusCode $_) -eq 404) { Write-Host "[=] $me not a direct member of $($s.SafeName)" }
            else { Write-Warning "Could not remove $me from $($s.SafeName): $($_.Exception.Message)" }
        }
    }
}
finally {
    try { Invoke-Pvwa Post 'auth/Logoff' $null | Out-Null } catch {}
    Write-Host "Logged off."
}

"`n=== Safe membership matrix ===" | Write-Host
$summary | Sort-Object Safe, Role | Format-Table -AutoSize

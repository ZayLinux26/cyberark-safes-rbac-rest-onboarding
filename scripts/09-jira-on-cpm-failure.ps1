<#
.SYNOPSIS
  Opens a Jira Cloud ticket for every CyberArk account whose last CPM action failed.

.DESCRIPTION
  1. Logs on to PVWA REST and finds accounts with secretManagement.status = failure
  2. For each one, checks Jira for an open ticket labelled cyberark-<accountId> (no duplicates)
  3. If there isn't one, creates a Task in the PAM project with the Safe, target, platform,
     the CPM's last error reason (from the account's activity log) and the time it failed
  Designed to run on a schedule (Task Scheduler, every 15 min). Read-only on the Vault.

  The Jira API token never sits in the script or the repo. It's stored once per host with
  DPAPI (Export-Clixml), so only the same Windows user on the same machine can read it.

.SETUP  (once, from CALAB-HOST01)
  Get-Credential -Message 'Atlassian email + API token' | Export-Clixml V:\Lab\Repo2\secure\jira.cred.xml

.EXAMPLE
  $cred = Get-Credential a.reyes
  V:\Lab\Repo2\scripts\09-jira-on-cpm-failure.ps1 -Credential $cred -JiraSite https://<your-site>.atlassian.net -ProjectKey PAM
#>
param(
    [Parameter(Mandatory)][PSCredential]$Credential,
    [Parameter(Mandatory)][string]$JiraSite,
    [string]$ProjectKey   = 'PAM',
    [string]$IssueType    = 'Task',
    [string]$JiraCredFile = 'V:\Lab\Repo2\secure\jira.cred.xml',
    [string]$PvwaUrl      = 'https://pvwa01.meridian.lab/PasswordVault'
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$api  = "$PvwaUrl/API"
$JiraSite = $JiraSite.TrimEnd('/')

# Jira auth: Basic email:apitoken (from the DPAPI file, never on screen)
$jc = Import-Clixml $JiraCredFile
$jh = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($jc.UserName):$($jc.GetNetworkCredential().Password)")) }

function New-AdfDoc([string[]]$lines) {
    @{ type = 'doc'; version = 1; content = @(
        foreach ($l in $lines) { @{ type = 'paragraph'; content = @(@{ type = 'text'; text = $l }) } }
    ) }
}

$body = @{ username = $Credential.UserName; password = $Credential.GetNetworkCredential().Password } | ConvertTo-Json
$h = @{ Authorization = (Invoke-RestMethod -Method Post -Uri "$api/auth/LDAP/Logon" -Body $body -ContentType application/json) }
try {
    $failed = @(); $url = "$api/Accounts?limit=100"
    while ($url) {
        $r = Invoke-RestMethod -Uri $url -Headers $h
        $failed += $r.value | Where-Object { $_.secretManagement.status -eq 'failure' }
        $url = if ($r.nextLink) { "$PvwaUrl/$($r.nextLink)" } else { $null }
    }
    if (-not $failed) { "No CPM failures. Nothing to raise."; return }

    foreach ($a in $failed) {
        $label = "cyberark-$($a.id -replace '_','-')"

        # Already an open ticket for this account?
        $q = @{ jql = "project = $ProjectKey AND labels = `"$label`" AND statusCategory != Done"; fields = @('key'); maxResults = 1 } | ConvertTo-Json
        $existing = (Invoke-RestMethod -Method Post -Uri "$JiraSite/rest/api/3/search/jql" -Headers $jh -Body $q -ContentType application/json).issues
        if ($existing) { "SKIP  $($a.name): already tracked in $($existing[0].key)"; continue }

        # The CPM's own error text lives in the account's activity log (Gen1 endpoint)
        $reason = 'See account activity in PVWA.'
        try {
            $act = (Invoke-RestMethod -Uri "$PvwaUrl/WebServices/PIMServices.svc/Accounts/$($a.id)/Activities" -Headers $h).GetAccountActivitiesSlashResult |
                   Where-Object { $_.Activity -match 'CPM|Verif|Change|Reconcil' -and $_.Reason } | Select-Object -First 1
            if ($act) { $reason = $act.Reason }
        } catch { }

        $when = if ($a.secretManagement.lastModifiedTime) { [DateTimeOffset]::FromUnixTimeSeconds([int64]$a.secretManagement.lastModifiedTime).LocalDateTime } else { 'unknown' }
        $issue = @{ fields = @{
            project     = @{ key = $ProjectKey }
            issuetype   = @{ name = $IssueType }
            summary     = "CyberArk CPM failure: $($a.userName)@$($a.address)"
            labels      = @('cyberark', 'cpm-failure', $label)
            description = New-AdfDoc @(
                "The CyberArk CPM could not manage this privileged account. Until it's fixed, the Vault can't guarantee the password it holds is the one on the target.",
                "Account: $($a.userName) on $($a.address)",
                "Safe: $($a.safeName)    Platform: $($a.platformId)    Account ID: $($a.id)",
                "Last CPM status: failure    Password last changed by CPM: $when",
                "CPM reason: $reason",
                "Next steps: check the target is reachable, then Verify. If the password was changed outside CyberArk, run Reconcile."
            )
        } } | ConvertTo-Json -Depth 12
        $new = Invoke-RestMethod -Method Post -Uri "$JiraSite/rest/api/3/issue" -Headers $jh -Body $issue -ContentType 'application/json; charset=utf-8'
        "RAISED $($new.key) for $($a.name)"
    }
}
finally { Invoke-RestMethod -Method Post -Uri "$api/auth/Logoff" -Headers $h | Out-Null }

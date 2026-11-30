<#
.SYNOPSIS
  Seeds meridian.lab with the Meridian org: OUs, synthetic people, admin/service
  target accounts, and the CA-* groups that map to CyberArk Vault and Safe roles.

.HOW TO RUN (from CALAB-HOST01, elevated PowerShell, via PowerShell Direct)
  $dc   = Get-Credential MERIDIANLAB\Administrator
  $pw   = Read-Host "Password for the 7 people accounts" -AsSecureString
  $bind = Read-Host "Password for svc-cyberark-ldap"     -AsSecureString
  Invoke-Command -VMName DC01 -Credential $dc `
      -FilePath V:\Lab\Repo2\scripts\01-seed-meridian-ad.ps1 -ArgumentList $pw, $bind

  Safe to re-run: anything that already exists is skipped.
  Target accounts (adm-*, svc-*) get random passwords; CPM takes them over later.
#>
param(
    [Parameter(Mandatory)][SecureString]$PeoplePassword,
    [Parameter(Mandatory)][SecureString]$BindPassword
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$domain   = Get-ADDomain
$domainDN = $domain.DistinguishedName
$upnSfx   = $domain.DNSRoot          # meridian.lab

function New-RandomPassword {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%*-_'
    $p = -join (1..24 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
    ConvertTo-SecureString "Aa1!$p" -AsPlainText -Force
}

function Ensure-OU($Name, $Path) {
    $dn = "OU=$Name,$Path"
    if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'" -ErrorAction SilentlyContinue)) {
        New-ADOrganizationalUnit -Name $Name -Path $Path -ProtectedFromAccidentalDeletion $true
        Write-Host "[+] OU  $dn"
    } else { Write-Host "[=] OU  $dn" }
    $dn
}

function Ensure-User($Sam, $Given, $Sur, $Title, $Dept, $Path, [SecureString]$Pw, [switch]$NoExpire) {
    if (Get-ADUser -Filter "SamAccountName -eq '$Sam'" -ErrorAction SilentlyContinue) {
        Write-Host "[=] User $Sam"; return
    }
    $display = if ($Given) { "$Given $Sur" } else { $Sam }
    New-ADUser -SamAccountName $Sam -UserPrincipalName "$Sam@$upnSfx" `
        -Name $display -DisplayName $display -GivenName $Given -Surname $Sur `
        -Title $Title -Department $Dept -Company 'Meridian' -Path $Path `
        -AccountPassword $Pw -Enabled $true -PasswordNeverExpires:$NoExpire.IsPresent
    Write-Host "[+] User $Sam"
}

function Ensure-Group($Name, $Desc, $Path) {
    if (-not (Get-ADGroup -Filter "Name -eq '$Name'" -ErrorAction SilentlyContinue)) {
        New-ADGroup -Name $Name -SamAccountName $Name -GroupScope Global `
            -GroupCategory Security -Description $Desc -Path $Path
        Write-Host "[+] Group $Name"
    } else { Write-Host "[=] Group $Name" }
}

# ---- OU tree ---------------------------------------------------------------
$ouRoot   = Ensure-OU 'Meridian'         $domainDN
$ouPeople = Ensure-OU 'People'           $ouRoot
$ouAdm    = Ensure-OU 'Admin Accounts'   $ouRoot
$ouSvc    = Ensure-OU 'Service Accounts' $ouRoot
$ouGroups = Ensure-OU 'Groups'           $ouRoot
$ouCA     = Ensure-OU 'CyberArk'         $ouGroups

# ---- People (log in to PVWA through LDAP) -----------------------------------
$people = @(
  @{Sam='a.reyes';  G='Ana';    S='Reyes';  T='PAM Engineer';            D='Identity Security'},
  @{Sam='d.okafor'; G='Daniel'; S='Okafor'; T='Security Manager';        D='Identity Security'},
  @{Sam='m.chen';   G='Mei';    S='Chen';   T='AD Engineer';             D='Infrastructure'},
  @{Sam='s.patel';  G='Sanjay'; S='Patel';  T='Windows Server Engineer'; D='Infrastructure'},
  @{Sam='l.novak';  G='Lena';   S='Novak';  T='Linux Engineer';          D='Infrastructure'},
  @{Sam='r.silva';  G='Rafael'; S='Silva';  T='Application Owner';       D='Payments Apps'},
  @{Sam='k.brooks'; G='Kara';   S='Brooks'; T='IT Auditor';              D='Internal Audit'}
)
foreach ($p in $people) {
    Ensure-User $p.Sam $p.G $p.S $p.T $p.D $ouPeople $PeoplePassword
}

# ---- Privileged target accounts (will be onboarded into Safes) -------------
Ensure-User 'adm-mchen' 'Mei' 'Chen (Admin)' 'Tier 0 admin account' 'Infrastructure' $ouAdm (New-RandomPassword)
Add-ADGroupMember -Identity 'Domain Admins' -Members 'adm-mchen' -ErrorAction SilentlyContinue

foreach ($svc in 'svc-backup','svc-reporting','svc-webapp') {
    Ensure-User $svc '' '' 'Service account' 'Payments Apps' $ouSvc (New-RandomPassword)
}

# ---- LDAP bind account for the Vault (read-only, plain Domain User) --------
Ensure-User 'svc-cyberark-ldap' '' '' 'CyberArk Vault LDAP bind' 'Identity Security' $ouSvc $BindPassword -NoExpire

# ---- CyberArk role groups ----------------------------------------------------
$groups = [ordered]@{
  'CA-PAM-Admins'    = 'Vault Admins mapping; Safe managers. No Use/Retrieve on Tier 0.'
  'CA-Auditors'      = 'Vault Auditors mapping; read-only audit on all Safes.'
  'CA-PAM-Users'     = 'Allowed to log in to PVWA (LDAP Users mapping).'
  'CA-T0-ADAdmins'   = 'Members of MER-T0-DomainAdmins (dual control).'
  'CA-T0-Approvers'  = 'Approve requests on MER-T0-DomainAdmins. Cannot use accounts.'
  'CA-T1-WinOps'     = 'Members of MER-T1-WinServers-Local.'
  'CA-T1-LinuxOps'   = 'Members of MER-T1-Linux-Root.'
  'CA-T1-AppOwners'  = 'Members of MER-T1-ServiceAccounts.'
}
foreach ($g in $groups.Keys) { Ensure-Group $g $groups[$g] $ouCA }

$membership = @{
  'CA-PAM-Admins'   = @('a.reyes')
  'CA-Auditors'     = @('k.brooks')
  'CA-PAM-Users'    = @('m.chen','d.okafor','s.patel','l.novak','r.silva')
  'CA-T0-ADAdmins'  = @('m.chen')
  'CA-T0-Approvers' = @('d.okafor')
  'CA-T1-WinOps'    = @('s.patel','m.chen')
  'CA-T1-LinuxOps'  = @('l.novak')
  'CA-T1-AppOwners' = @('r.silva')
}
foreach ($g in $membership.Keys) {
    Add-ADGroupMember -Identity $g -Members $membership[$g] -ErrorAction SilentlyContinue
}

# ---- Summary -----------------------------------------------------------------
Write-Host "`n=== CyberArk groups and members ==="
foreach ($g in $groups.Keys) {
    $m = (Get-ADGroupMember $g | Select-Object -ExpandProperty SamAccountName) -join ', '
    '{0,-17} {1}' -f $g, $m | Write-Host
}
$count = (Get-ADUser -SearchBase $ouRoot -Filter *).Count
Write-Host "`nUsers under OU=Meridian: $count (expected 12)"

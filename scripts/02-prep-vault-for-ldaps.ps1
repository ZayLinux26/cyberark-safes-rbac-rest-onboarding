<#
.SYNOPSIS
  Lets the hardened, workgroup VAULT01 reach DC01 over LDAPS:
   1. Trusts the Meridian-Lab-Root-CA certificate (LocalMachine\Root)
   2. Adds a hosts entry for dc01.meridian.lab (Vault has no domain DNS)
   3. Opens the Vault's own firewall to DC01 via dbparm.ini AllowNonStandardFWAddresses
      (636 LDAPS, 389 for the CRL lookup on the cert)
   4. Restarts the PrivateArk Server service so the rule takes effect

.HOW TO RUN (from CALAB-HOST01, elevated PowerShell)
  $vault = Get-Credential VAULT01\Administrator
  V:\Lab\Repo2\scripts\02-prep-vault-for-ldaps.ps1 -VaultCred $vault

  The root cert must already be on the host at C:\meridian-root.cer (done in Repo 1).
  The Vault restart briefly disconnects PVWA, CPM and PSM; they reconnect on their own.
#>
param(
    [Parameter(Mandatory)][PSCredential]$VaultCred,
    [string]$RootCertPath = 'C:\meridian-root.cer',
    [string]$DcIp   = '192.168.50.10',
    [string]$DcFqdn = 'dc01.meridian.lab'
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $RootCertPath)) { throw "Root cert not found at $RootCertPath" }

$s = New-PSSession -VMName VAULT01 -Credential $VaultCred
try {
    Copy-Item $RootCertPath -Destination 'C:\Windows\Temp\meridian-root.cer' -ToSession $s

    Invoke-Command -Session $s -ArgumentList $DcIp, $DcFqdn -ScriptBlock {
        param($DcIp, $DcFqdn)

        # 1. Trust the Meridian root CA
        $c = Import-Certificate -FilePath 'C:\Windows\Temp\meridian-root.cer' -CertStoreLocation Cert:\LocalMachine\Root
        Write-Host "[1] Trusted root: $($c.Subject)"

        # 2. Hosts entry
        $hosts = "$env:SystemRoot\System32\drivers\etc\hosts"
        $line  = "$DcIp`t$DcFqdn dc01 meridian.lab"
        if (-not (Select-String -Path $hosts -Pattern ([regex]::Escape($DcFqdn)) -Quiet)) {
            Add-Content -Path $hosts -Value $line
            Write-Host "[2] Added hosts entry: $line"
        } else { Write-Host "[2] Hosts entry already there" }

        # 3. Vault firewall exception in dbparm.ini
        $dbparm = 'C:\Program Files (x86)\PrivateArk\Server\Conf\dbparm.ini'
        Copy-Item $dbparm "$dbparm.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
        $rule = "AllowNonStandardFWAddresses=[$DcIp],Yes,636:outbound/tcp,389:outbound/tcp"
        if (-not (Select-String -Path $dbparm -Pattern ([regex]::Escape("[$DcIp]")) -Quiet)) {
            Add-Content -Path $dbparm -Value $rule
            Write-Host "[3] Added to dbparm.ini: $rule"
        } else { Write-Host "[3] dbparm.ini already has a rule for $DcIp" }

        # 4. Restart the Vault
        Write-Host "[4] Restarting PrivateArk Server..."
        Restart-Service -Name 'PrivateArk Server' -Force
        Start-Sleep 20
        Get-Service 'PrivateArk Server' | Select-Object Name, Status | Format-Table -AutoSize

        # 5. Prove it: can the Vault reach DC01 on 636 now?
        $t = Test-NetConnection $DcFqdn -Port 636 -WarningAction SilentlyContinue
        Write-Host "[5] VAULT01 -> ${DcFqdn}:636 TcpTestSucceeded = $($t.TcpTestSucceeded)"
    }
}
finally { Remove-PSSession $s }

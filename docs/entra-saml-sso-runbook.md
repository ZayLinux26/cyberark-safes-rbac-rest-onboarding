# Runbook: Entra ID SAML SSO and MFA for PVWA 15.0

How to put Microsoft Entra ID in front of a self-hosted PVWA so LDAP-mapped Vault users sign in with SSO and Conditional Access MFA.

**Status:** Tested end to end in the Meridian lab on PVWA 15.0.0 (15.0.0.27), 2026-11-29. Steps marked *(documented only)* were not run.

**Assumes:** LDAP integration is working (users log in with AD credentials), and the same users exist in Entra (here through Entra Cloud Sync from `OU=Meridian`).

---

## 1. Entra: create the enterprise app

1. Entra admin center > Enterprise applications > New application > search **CyberArk SAML Authentication** > name it `Meridian PVWA` > Create.
2. Single sign-on > SAML > Basic SAML Configuration:

   | Field | Value |
   |---|---|
   | Identifier (Entity ID) | `PasswordVault` |
   | Reply URL | `https://pvwa01.meridian.lab/PasswordVault/api/auth/saml/logon` |
   | Sign on URL | `https://pvwa01.meridian.lab/PasswordVault/v10/logon/saml` |

3. Attributes & Claims > Unique User Identifier (Name ID) > source attribute `user.onpremisessamaccountname`. Entra then sends `a.reyes`, the exact name the Vault knows from LDAP.
4. Users and groups > assign `CA-PAM-Admins` (and other Vault groups as needed).
5. From the SAML Certificates and Set up sections, note the **Login URL**, the **Microsoft Entra Identifier**, the **Logout URL**, and download **Certificate (Base64)**.

## 2. PVWA01: trust the Entra signing certificate

1. Import the Base64 certificate into **Local Machine > Personal** on PVWA01.
2. Note its serial number: `Get-ChildItem Cert:\LocalMachine\My | Select Subject, SerialNumber`.

## 3. PVWA: SAML settings

PVWA > Administration > Options:

| Path | Setting |
|---|---|
| Authentication Methods > saml | Enabled `Yes`, DisplayName `Entra ID SSO`, LogoffUrl = Entra Logout URL |
| Access Restrictions > SAML (or SAML Settings) | `IdentityProviderLoginURL` = Entra Login URL, `IdentityProviderCertificateSN` = serial from step 2, `ServiceProviderName` = `PasswordVault`, `AuthorizeSAMLAuthOnly` = `No` |

## 4. PVWA01: create saml.config

PVWA 15 ships only `saml.config.template`. Without `saml.config`, the SSO button fails with `CAWS00001E Failed to initiate SSO authn request` and `PVWA.App.log` reports the file is missing.

1. Copy `C:\inetpub\wwwroot\PasswordVault\saml.config.template` to `saml.config` in the same folder.
2. Set:
   - `ServiceProvider Name="PasswordVault"`
   - `PartnerIdentityProvider Name` = the Entra Identifier
   - `SingleSignOnServiceUrl` = the Entra Login URL
   - the partner certificate `String` = the Base64 body of the Entra certificate (one line, no BEGIN/END)
3. `iisreset`.

## 5. Vault: allow saml on the LDAP mappings

For LDAP users, allowed login methods come from the **directory mapping**, not the user. Editing the user fails: `PASWS168E`, `PASWS347E`, `ITATS015E` (self-edit) and `ITATS692E` (external user properties are read-only). Without this step, Entra succeeds and the Vault answers `ITATS198E User is not allowed to use this authentication method`.

Update each mapping with **only** the fields you mean to set:

```powershell
# $h = PVWA REST auth header for a Vault admin (CyberArk auth)
$dir = 'meridian.lab'
$maps = (Invoke-RestMethod "$api/Configuration/LDAP/Directories/$dir/Mappings" -Headers $h)
foreach ($m in $maps) {
    $group = ($m.DomainGroups | Select-Object -First 1) -replace '^\^?CN=','' -replace ',.*$',''
    $body = @{
        MappingName                  = $m.MappingName
        DomainGroups                 = @($group)          # plain group name, never the regex GET returns
        VaultGroups                  = $m.VaultGroups
        Location                     = $m.Location
        LDAPBranch                   = $m.LDAPBranch
        MappingAuthorizations        = $m.MappingAuthorizations
        AllowedAuthenticationMethods = @('saml')
    } | ConvertTo-Json -Depth 5
    Invoke-RestMethod -Method Put -Uri "$api/Configuration/LDAP/Directories/$dir/Mappings/$($m.MappingID)" -Headers $h -Body $body -ContentType application/json
}
```

> **Warning.** Do not GET a mapping and PUT the whole object back. GET returns `DomainGroups` as a regex (`^CN=CA-PAM-Admins,`) and PUT wraps it again (`^\^CN=CA-PAM-Admins,$`). No user matches, and every LDAP login fails with `PASWS013E` while AD shows zero bad password attempts. Also leave out `UserExpiration` (returned as 0, rejected as 0 with `PASWS284E`) and `DomainGroupsSearchType`.

**Test a normal LDAP login immediately after any mapping change.**

## 6. PVWA: Allowed Referrers

Options > Access Restrictions > Allowed Referrers > add BaseURL `https://login.microsoftonline.com`.

Without it, the Vault logs a successful impersonation (`PASVCFullImpersonateEx Rc=0`) but the browser shows a bare "Access is denied" with no error code.

## 7. Entra: Conditional Access

Protection > Conditional Access > New policy:

| Setting | Value |
|---|---|
| Name | `MER-PVWA-Require-MFA` |
| Users | `CA-PAM-Admins` (exclude your break-glass account) |
| Target resources | `Meridian PVWA` |
| Grant | Require multifactor authentication |
| State | On (test in Report-only first in production) |

## 8. Test

1. Private browser > `https://pvwa01.meridian.lab/PasswordVault` > **Entra ID SSO**.
2. Sign in as a CA-PAM-Admins member, approve the Authenticator number match.
3. Land in Accounts View as the same Vault user.
4. Log off, then log in with **LDAP** to confirm it still works.

## Troubleshooting

| Symptom | Where to look | Usual cause |
|---|---|---|
| `CAWS00001E` before reaching Entra | `C:\Windows\Temp\PVWA\PVWA.App.log` | `saml.config` missing or wrong |
| Entra error AADSTS50011 / 700016 | Entra sign-in logs | Reply URL or Identifier mismatch |
| `ITATS198E` | PVWA log | Mapping doesn't allow `saml` |
| "Access is denied", no code | PVWA log shows Rc=0 | Allowed Referrers missing |
| `ITATS004E` / user not found | Vault | NameID isn't the sAMAccountName |
| `DeleteAssertionCommand` / `EPVPA008E` in log | PVWA log | Assertion cache housekeeping, harmless |

## Rollback

1. Options > Authentication Methods > saml > Enabled `No`.
2. Set mapping `AllowedAuthenticationMethods` back to `[]` (send plain group names).
3. Disable the Conditional Access policy and the enterprise app.
4. LDAP login is unaffected throughout.

## Production notes *(documented only)*

- Make SAML the only method for admin mappings so MFA can't be skipped through LDAP, and keep one sealed CyberArk-auth break-glass account.
- Track the Entra signing certificate expiry. When Entra rolls it, update the serial in PVWA, the cert in the machine store, and `saml.config`.
- Use Exact group matching on mappings.

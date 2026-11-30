# Architecture: Meridian Safes, LDAP RBAC and REST Onboarding

This is the architecture record for Part 2 of the Meridian PAM Program series. The [README](README.md) has the story and the evidence. This file has the views, trust boundaries, ownership, failure modes and the full decision log.

Part 1 ([cyberark-self-hosted-pam-install](https://github.com/ZayLinux26/cyberark-self-hosted-pam-install)) built the platform: Vault, DR Vault, PVWA, CPM and PSM on `meridian.lab`. Part 2 adds identity (LDAP and Entra), the Safe model, automation, targets and monitoring.

## Component view

```mermaid
flowchart LR
    subgraph Cloud["Microsoft cloud"]
        ENTRA["Entra ID tenant<br/>Meridian Health Partners<br/>App: Meridian PVWA (SAML)<br/>CA: MER-PVWA-Require-MFA"]
        JIRA["Jira Cloud<br/>Space PAM"]
    end
    subgraph Lab["CALAB-HOST01, LabNAT 192.168.50.0/24"]
        subgraph Domain["meridian.lab"]
            DC01["DC01 .10<br/>AD DS, DNS, CA<br/>Cloud Sync agent"]
            PVWA["PVWA01 .30<br/>REST API, SAML SP"]
            CPM["CPM01 .31<br/>CPM"]
            APP01["APP01 .40<br/>WS2022 target"]
        end
        VAULT["VAULT01 .20<br/>Digital Vault (workgroup)"]
        LNX01["LNX01 .41<br/>RHEL 9.9 target"]
        HOST["Host PowerShell<br/>scripts 01-09"]
    end
    HOST -- "HTTPS REST" --> PVWA
    HOST -- "PowerShell Direct" --> DC01
    HOST -- "HTTPS REST v3" --> JIRA
    PVWA -- "1858" --> VAULT
    CPM -- "1858" --> VAULT
    VAULT -- "LDAPS 636" --> DC01
    CPM -- "LDAPS 636" --> DC01
    CPM -- "SMB/RPC" --> APP01
    CPM -- "SSH 22" --> LNX01
    DC01 -- "HTTPS outbound" --> ENTRA
    PVWA -. "browser redirect, SAML POST" .- ENTRA
```

## Sequence: an admin signs in with Entra SSO

```mermaid
sequenceDiagram
    participant U as a.reyes (browser)
    participant P as PVWA01
    participant E as Entra ID
    participant V as VAULT01
    participant D as DC01
    U->>P: Click "Entra ID SSO"
    P->>E: SAML AuthnRequest (SP: PasswordVault)
    E->>U: Password, then Conditional Access: MFA
    U->>E: Approve in Authenticator
    E->>P: Signed assertion, NameID = a.reyes (onPremisesSamAccountName)
    P->>P: Check signature (cert SN 118E8E...), Allowed Referrers
    P->>V: Logon as a.reyes via SAML (impersonate)
    V->>D: Find user and groups over LDAPS
    V->>V: Mapping "Vault admins" allows saml
    V-->>P: Session
    P-->>U: Accounts View
```

## Lifecycle: an account from CSV to ticket

```mermaid
flowchart LR
    CSV["data/meridian-accounts.csv"] --> ONB["04-onboard-accounts.ps1<br/>random 24-char pw<br/>Vault first, then AD"]
    ONB --> MANAGED["CPM managed<br/>Verify / Change"]
    MANAGED -- "out-of-band reset" --> DRIFT["Verify fails"]
    DRIFT --> REC["Reconcile with svc-cpm-reconcile"]
    REC --> MANAGED
    MANAGED -- "target down" --> FAIL["status = failure"]
    FAIL --> JIRA["09-jira-on-cpm-failure.ps1<br/>one ticket per account"]
    MANAGED --> REPORT["08-compliance-report.ps1<br/>CSV + HTML evidence"]
```

## Trust boundaries

| Boundary | Direction | Protocol | What crosses |
|---|---|---|---|
| Vault to DC01 | Vault out | LDAPS 636 (389 for CRL) | Bind as `svc-cyberark-ldap`, user and group lookups. Opened in the Vault firewall with `AllowNonStandardFWAddresses` |
| CPM to targets | CPM out | LDAPS 636 (domain), SMB/RPC (APP01), SSH 22 (LNX01) | Logon as the account or the reconcile account, password set |
| Host to PVWA | Host out | HTTPS 443 | REST logon token, Safe and account JSON. Never a password in output |
| Host to DC01 | Host to VM | PowerShell Direct (VMBus) | AD writes from scripts 01, 04, 05, 06, 07 |
| DC01 to Entra | Agent out | HTTPS 443 | Meridian OU users, groups, password hashes (Cloud Sync, PHS) |
| Browser between Entra and PVWA | Redirect | HTTPS, SAML 2.0 HTTP-POST | Signed assertion with NameID only. No password reaches PVWA |
| Host to Jira | Host out | HTTPS 443, Basic auth | Account name, Safe, platform, CPM reason. Token read from a DPAPI file |

## Who owns what

| Object | Owner (single writer) |
|---|---|
| People, groups, OUs in meridian.lab | AD (script 01, then admins) |
| Vault roles of LDAP users | LDAP directory mappings, not the user record (the API refuses user edits on external users) |
| Safe membership | Script 03 from `meridian-safe-members.csv` |
| Account passwords | CPM after onboarding. Script 04/06 write it once, Vault first |
| Entra copy of Meridian users | Cloud Sync (read-only in Entra) |
| MFA requirement | Entra Conditional Access |
| CPM failure tickets | Script 09 opens, a human closes |

## Failure modes

| If this fails | What happens | Fails |
|---|---|---|
| DC01 / LDAPS | LDAP logins fail. CyberArk-auth Administrator still works | Closed |
| Entra ID | SSO button fails. LDAP login still works (see F8) | Open, by design for the lab |
| CPM01 | No rotation or verify. Passwords stay usable from the Vault | Open for access, closed for rotation |
| Reconcile account broken | Drifted passwords stay drifted until fixed. The report shows it | Visible |
| Jira or its token | Script 09 errors. Failures still show in PVWA and the report | Visible |
| PVWA saml.config missing | SSO errors with CAWS00001E, LDAP unaffected | Closed |


## Safe model

| Tier | Safe | Who uses | Who approves | Who manages | Controls |
|---|---|---|---|---|---|
| 0 | MER-T0-DomainAdmins | CA-T0-ADAdmins | CA-T0-Approvers | CA-PAM-Admins (no Use/Retrieve) | Dual control, exclusive access, one-time password |
| 1 | MER-T1-WinServers-Local | CA-T1-WinOps | none | CA-PAM-Admins | CPM rotation |
| 1 | MER-T1-Linux-Root | CA-T1-LinuxOps | none | CA-PAM-Admins | CPM rotation |
| 1 | MER-T1-ServiceAccounts | CA-T1-AppOwners | none | CA-PAM-Admins | CPM rotation, reconcile |
| PAM | MER-PAM-ReconcileAccounts | nobody (CPM only) | none | CA-PAM-Admins | CPM rotation |

CA-Auditors has list and audit on every Safe. Full design: [docs/safe-design.md](docs/safe-design.md).

## Decision log

| ID | Decision | Why | Rejected alternative | Status |
|---|---|---|---|---|
| D1 | Tiered Safes named `MER-<Tier>-<Scope>` | Tier 0 gets its own members and stricter platform. The name says the risk | One Safe per team | Original |
| D2 | CA-PAM-Admins manage Tier 0 but can't use or retrieve | Separation of duties. The people who run the tool shouldn't hold domain admin | Admins with Full | Original |
| D3 | Safes, members and accounts from CSV over REST | Repeatable, reviewable in Git, safe to re-run | Clicking in PVWA | Original |
| D4 | Remove the Safe creator as the last step | CyberArk adds the creator with Full. On Tier 0 that breaks D2 | Leave it and document | New (found in build) |
| D5 | Write passwords to the Vault first, then AD | If the Vault write fails, AD is untouched and nothing drifts | AD first | Original |
| D6 | 24-character generated passwords, platform length 24 | PVWA rejects passwords that don't match platform policy, including longer ones | Default 12 | Revised (EPVWF061E) |
| D7 | Reconcile account with Reset Password on `OU=Service Accounts` only | Least privilege. A Domain Admin reconcile account is a Tier 0 credential in a Tier 1 workflow | Domain Admin | Original |
| D8 | Fine-grained PSO (min age 0) for CPM-managed domain accounts | Rotation needs to run right after onboarding. The domain default stays at 1 day | Lower the domain min age | New (8004) |
| D9 | OU=Servers GPO for local account policy on member servers | OU-linked account policy reaches only the local SAM, so domain accounts are untouched | Lower the domain min age | New (winRc 2245) |
| D10 | Link the reconcile account through REST | The 15.0 account page had no Linked Accounts section | Classic UI | New |
| D11 | Compliance report is read-only and never retrieves a password | An auditor role can run it, and it can't leak anything | Report built from retrieved secrets | Original |
| D12 | Accepted exceptions live in the report as data, shown in yellow | Auditors see the risk and the reason, not a silently hidden row | Exclude the account | New |
| D13 | Jira tickets deduplicated by label `cyberark-<account id>` | One ticket per broken account however often the script runs | Ticket per run | Original |
| D14 | Jira token in a DPAPI file, site URL in a file | No secrets or tenant names in scripts or screenshots | Token in script or env var | Original |
| D15 | Entra Cloud Sync instead of Entra Connect | The tenant already runs Connect for another forest. A second Connect server isn't supported. Cloud Sync runs beside it | Second Connect server | Revised |
| D16 | Scope sync to `OU=Meridian` only | Only lab identities reach the tenant | Whole domain | Original |
| D17 | NameID = `user.onpremisessamaccountname` | Entra sends `a.reyes`, which matches the LDAP user. No second Vault user | UPN | Original |
| D18 | Allow `saml` on the LDAP mappings | The API refuses to edit external users' properties | Per-user change | New (ITATS692E) |
| D19 | Send plain group names on every mapping PUT | Round-tripping the GET body double-wraps the regex and breaks all LDAP logins | Read-modify-write | New (outage) |
| D20 | Conditional Access scoped to CA-PAM-Admins and the PVWA app only | Smallest blast radius while testing | Tenant-wide MFA policy | Original |
| D21 | RHEL 9.9 for the Linux target | Matches what most enterprises run | Ubuntu 24.04 | Revised |
| D22 | Keep LDAP login alongside SAML in the lab | A failure in Entra shouldn't lock me out of the lab. Logged as finding F8 | SAML-only | Accepted tradeoff |

## Measured numbers

| Measure | Value | Measured or estimated |
|---|---|---|
| Time from first reconcile failure to root cause | About 91 minutes (5:50 PM to 7:21 PM) | Measured from screenshot timestamps |
| Reconcile account verify to svc-backup reconcile | 11 minutes (7:21 PM to 7:32 PM) | Measured |
| Compliance report before / after | 3 open issues / 0 open, 1 accepted | Measured |
| Accounts under CPM management | 7, plus 1 unmanaged bind account | Measured |
| Blast radius of the reconcile account | One OU, password reset and unlock only | By design |
| LDAP outage caused by the mapping round-trip | All LDAP users, until the mappings were rewritten | Measured (minutes, not timed) |

<a id="top"></a>

<div align="center">

# CyberArk Safes, LDAP and REST Onboarding: The Meridian PAM Program

**Five Safes, eight accounts, one CSV. Then I broke the passwords on purpose and made CyberArk find them, fix them, and open the ticket.**

![CyberArk](https://img.shields.io/badge/CyberArk-15.0-0A3D62?style=for-the-badge)
![PowerShell](https://img.shields.io/badge/PowerShell-REST_API-5391FE?style=for-the-badge&logo=powershell&logoColor=white)
![Active Directory](https://img.shields.io/badge/Active_Directory-LDAPS-003366?style=for-the-badge&logo=windows&logoColor=white)
![Microsoft Entra ID](https://img.shields.io/badge/Microsoft_Entra_ID-SAML_+_MFA-0078D4?style=for-the-badge&logo=microsoft&logoColor=white)
![Red Hat](https://img.shields.io/badge/RHEL-9.9-EE0000?style=for-the-badge&logo=redhat&logoColor=white)
![Windows Server](https://img.shields.io/badge/Windows_Server-2022-0078D4?style=for-the-badge&logo=windows&logoColor=white)
![Jira](https://img.shields.io/badge/Jira_Cloud-REST_v3-0052CC?style=for-the-badge&logo=jira&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)

[![Onboarding](https://img.shields.io/badge/Accounts_onboarded-8_across_5_Safes-2DA44E?style=for-the-badge)](#results)
[![Compliance](https://img.shields.io/badge/Open_findings-0_after_remediation-2DA44E?style=for-the-badge)](#results)
[![SSO](https://img.shields.io/badge/Entra_SSO_+_MFA-Working-2DA44E?style=for-the-badge)](#results)
[![What broke](https://img.shields.io/badge/Things_that_broke-19-CF222E?style=for-the-badge)](#what-broke-and-how-i-fixed-it)

*Part 2 of the Meridian PAM Program series. Previous: [Greenfield install + DR Vault](https://github.com/ZayLinux26/cyberark-self-hosted-pam-install). Next: CPM plugin, PSM connector and break-glass (in progress)*

</div>

---

I took an empty CyberArk Vault and turned it into a working privileged access program for a fictional company called Meridian. Admins log in with their Active Directory accounts. Five Safes split Tier 0 domain admin accounts from Tier 1 server and service accounts, and the people who run CyberArk can't pull a Tier 0 password. Every Safe, every permission and every account came from CSV files through the PVWA REST API, not from clicking. Then I broke things on purpose: changed passwords behind CyberArk's back, stopped a Linux server, and checked that the system caught each problem, fixed it or raised a Jira ticket for it.

Most companies that buy CyberArk get stuck right here. The install is done, but nobody has designed the Safes, onboarding is manual, rotation fails quietly, and the auditor asks for evidence nobody can produce. This repo is the design, the automation and the evidence. It was built in live systems over two days, it has a compliance report with a real before and after, admins sign in through Microsoft Entra ID with MFA, and every claim links to a screenshot from the build.

**Org scenario.** Meridian is a fictional organization standing up its first privileged access program. Its domain is `meridian.lab`, and its Entra tenant is named Meridian Health Partners. Repo 1 built the platform. This repo puts Safes, people, accounts and controls on it.

**Builds on.** [Part 1: CyberArk Self-Hosted PAM greenfield install with a live DR Vault](https://github.com/ZayLinux26/cyberark-self-hosted-pam-install). Same six servers, same `meridian.lab` domain, same enterprise CA. Two new target servers (APP01 and LNX01) were added here.

## Contents

- [What this gives a company](#what-this-gives-a-company)
- [What was asked for, and where it is](#what-was-asked-for-and-where-it-is)
- [Results](#results)
- [Architecture](#architecture)
- [Lab environment](#lab-environment)
- [Build walkthrough](#build-walkthrough)
- [What broke and how I fixed it](#what-broke-and-how-i-fixed-it)
- [Findings](#findings)
- [Design decisions](#design-decisions)
- [Configuration reference](#configuration-reference)
- [Honest wall](#honest-wall)
- [What I'd do next](#what-id-do-next)
- [Repo layout](#repo-layout)
- [Screenshot index](#screenshot-index)

---

## What this gives a company

| Enterprise problem | What this build does about it | Proof |
|---|---|---|
| Every admin has a separate CyberArk login to forget, share or never disable | LDAP integration: AD groups decide who is a Vault admin, auditor or user. Disable the AD account and CyberArk access goes with it | [04](screenshots/04-pvwa-ldap-domain-connection.png), [05](screenshots/05-pvwa-ldap-directory-mappings.png), [06](screenshots/06-pvwa-ldap-login-a-reyes.png) |
| The people who run the PAM tool can see every password in it | Tier 0 Safe gives CA-PAM-Admins manage rights only, no Use or Retrieve. The Vault itself blocked an admin from granting rights she doesn't hold | [09](screenshots/09-pvwa-t0-members-creator-full.png), [10](screenshots/10-pvwa-t0-members-after-cleanup.png) |
| Domain admin passwords get used with nobody watching | Tier 0 platform with dual control, exclusive access and one-time passwords | [11](screenshots/11-platform-mer-windomain-t0.png), [12](screenshots/12-master-policy-t0-exceptions.png) |
| Onboarding is a ticket queue and a week of clicking | Safes, members and accounts built from three CSVs through the REST API. Re-runs are safe | [07](screenshots/07-rest-bulk-safe-creation-output.png), [13](screenshots/13-rest-csv-onboarding-output.png) |
| Someone resets a service account password outside CyberArk and things break silently | Verify catches the drift, a least-privilege reconcile account puts it back | [20](screenshots/20-ad-out-of-band-password-reset.png), [21](screenshots/21-cpm-verify-failed-unsynced.png), [29](screenshots/29-cpm-reconcile-success.png) |
| Rotation fails and nobody hears about it | A script finds CPM failures and opens one Jira ticket per account, with no duplicates | [41](screenshots/41-jira-ticket-raised-console.png), [42](screenshots/42-jira-cpm-failure-ticket.png), [43](screenshots/43-jira-ticket-resolved.png) |
| The auditor asks "show me every privileged account and who can use it" | One command produces the account inventory, Safe membership review and an HTML summary | [38](screenshots/38-compliance-report-html.png), [39](screenshots/39-compliance-report-after-remediation.png) |
| Privileged access has weaker login security than email | Entra ID SAML SSO into PVWA with Conditional Access requiring MFA for CyberArk admins | [49](screenshots/49-pvwa-login-entra-sso-option.png), [51](screenshots/51-entra-ca-pvwa-require-mfa.png), [52](screenshots/52-entra-mfa-prompt-a-reyes.png) |

### Compliance mapping

| Framework | Control | How this build meets it |
|---|---|---|
| NIST SP 800-53 r5 | AC-2 Account Management | Vault access is driven by AD group membership through LDAP mappings. Leavers lose access when the AD account goes |
| NIST SP 800-53 r5 | AC-5 Separation of Duties | PAM admins manage Safes but can't use Tier 0 accounts. Tier 0 approvers can approve but not use. The Vault refused a self-grant and a self-edit |
| NIST SP 800-53 r5 | AC-6 Least Privilege | Reconcile account can only reset passwords in `OU=Service Accounts`. It is not a Domain Admin |
| NIST SP 800-53 r5 | IA-2(1) MFA for Privileged Accounts | Conditional Access policy `MER-PVWA-Require-MFA` on the PVWA app for CA-PAM-Admins |
| NIST SP 800-53 r5 | IA-5 Authenticator Management | CPM-managed passwords at 24 characters with all character classes, rotated by policy, never shown to a person at onboarding |
| NIST SP 800-53 r5 | AU-6 Audit Review | Compliance report flags unmanaged, failed, stale and old accounts, and lists who holds which Safe permission |
| NIST SP 800-53 r5 | IR-5 Incident Monitoring | CPM failures become Jira tickets automatically |
| PCI DSS v4.0 | 7.2.1 / 7.2.2 Access by job function | Per-tier Safes, one AD group per job function |
| PCI DSS v4.0 | 8.3.6 / 8.6.3 Password strength and protection for system accounts | Platform length 24, CPM rotation, service account passwords vaulted |
| PCI DSS v4.0 | 8.4.1 MFA for administrative access | Entra Conditional Access on PVWA |
| PCI DSS v4.0 | 10.2.1 Audit logs | CyberArk activity logs plus the report CSVs as dated evidence |
| SOX ITGC | Access to programs and data: provisioning, review | CSV-driven provisioning and a repeatable Safe membership review |
| SOX ITGC | Change management on privileged credentials | Out-of-band change detected by Verify and corrected by Reconcile |
| ISO 27001:2022 | A.5.15 / A.5.18 Access control and access rights | Group-based Vault roles and Safe permissions |
| ISO 27001:2022 | A.8.2 Privileged access rights | Tiered Safes, dual control on Tier 0 |
| ISO 27001:2022 | A.8.5 Secure authentication | SAML SSO with MFA |

---

## What was asked for, and where it is

| Requirement | Where it was delivered |
|---|---|
| Safe design for a fictional org (per-team Safes, dual control on the sensitive tier) | [Safe design](#phase-3-safe-design-and-bulk-creation), [docs/safe-design.md](docs/safe-design.md) |
| Vault RBAC from AD (LDAP) | [Phase 2](#phase-2-ldap-integration) |
| Bulk onboarding through the REST API | [Phase 3](#phase-3-safe-design-and-bulk-creation), [Phase 4](#phase-4-tier-0-controls-and-account-onboarding) |
| Rotation and reconciliation break/fix with before and after | [Phase 5](#phase-5-break-it-on-purpose-reconcile) |
| Linux SSH target | [Phase 6](#phase-6-windows-and-linux-targets). RHEL 9.9 instead of Ubuntu, by choice |
| Compliance reporting | [Phase 7](#phase-7-the-compliance-report) |
| Jira ticket on CPM failure | [Phase 8](#phase-8-jira-ticket-on-cpm-failure) |
| PVWA SAML SSO with Entra ID and MFA, plus syncing Meridian users to Entra | [Phase 9](#phase-9-entra-cloud-sync), [Phase 10](#phase-10-entra-saml-sso-and-mfa) |
| The plan said "Entra Connect sync of Meridian users" | **Revised.** The tenant already runs Entra Connect for another forest, and a second Connect server against the same tenant isn't supported. Used Entra Cloud Sync instead. See [D15](#design-decisions) |
| The plan listed ServiceNow break-glass and a PSM connector | Moved to Part 3 as planned, not dropped |

---

## Results

| Test | Result | Evidence |
|---|---|---|
| AD users log into PVWA with their AD password | a.reyes in via LDAP, mapped to Vault Admins by group | [06](screenshots/06-pvwa-ldap-login-a-reyes.png) |
| Safes and members from CSV | 5 Safes, 15 group memberships, created by one script | [07](screenshots/07-rest-bulk-safe-creation-output.png), [08](screenshots/08-pvwa-meridian-safes.png) |
| Accounts onboarded | 5 domain accounts from CSV, plus APP01 and LNX01 over REST: 7 managed accounts across 5 Safes. Passwords generated in memory, nobody saw them | [13](screenshots/13-rest-csv-onboarding-output.png), [14](screenshots/14-pvwa-accounts-onboarded.png), [50](screenshots/50-pvwa-sso-signed-in-a-reyes.png) |
| Out-of-band reset gets caught | Verify on svc-backup failed after I reset it in AD | [21](screenshots/21-cpm-verify-failed-unsynced.png) |
| Reconcile puts it back | Reconcile succeeded at 7:32:17 PM using a reconcile account with reset rights on one OU only | [29](screenshots/29-cpm-reconcile-success.png) |
| Time from first reconcile failure to root cause | About 91 minutes (5:50 PM to 7:21 PM, measured from the build log) | [What broke #8](#8-the-reconcile-account-was-rejected-and-never-reached-active-directory) |
| Windows local admin rotation | APP01\Administrator changed by CPM after the GPO fix | [33](screenshots/33-cpm-change-app01-local-admin.png), [34](screenshots/34-gpo-servers-local-password-policy.png) |
| Linux root rotation | LNX01 root verified and changed by CPM over SSH | [35](screenshots/35-rest-onboard-lnx01-root.png), [36](screenshots/36-cpm-change-lnx01-root-success.png) |
| Compliance report, before | Found 2 never-verified accounts, 1 unwanted Full membership, 1 unmanaged bind account | [38](screenshots/38-compliance-report-html.png) |
| Compliance report, after | 8 accounts: 7 compliant, 0 open findings, 1 accepted exception | [39](screenshots/39-compliance-report-after-remediation.png) |
| CPM failure opens a ticket | Stopped LNX01, Verify failed, script raised PAM-1 with the CPM's reason. Re-runs skip it. Closed after recovery | [41](screenshots/41-jira-ticket-raised-console.png), [42](screenshots/42-jira-cpm-failure-ticket.png), [43](screenshots/43-jira-ticket-resolved.png) |
| Meridian users in Entra | Cloud Sync agent on DC01, scoped to `OU=Meridian`, with password hash sync | [44](screenshots/44-cloud-sync-agent-configured.png), [45](screenshots/45-cloud-sync-config-scoped.png), [46](screenshots/46-entra-meridian-groups-synced.png) |
| Entra SSO into PVWA | a.reyes signs in through Entra and lands in PVWA as the same Vault user | [49](screenshots/49-pvwa-login-entra-sso-option.png), [50](screenshots/50-pvwa-sso-signed-in-a-reyes.png) |
| MFA enforced | Conditional Access sends a.reyes to an Authenticator number match | [51](screenshots/51-entra-ca-pvwa-require-mfa.png), [52](screenshots/52-entra-mfa-prompt-a-reyes.png) |

![39: Compliance report after remediation](screenshots/39-compliance-report-after-remediation.png)
<sub>Screenshot 39: The same report an hour later. Every red finding from screenshot 38 is gone, and the one thing left is a documented, accepted exception in yellow.</sub>

![52: MFA prompt](screenshots/52-entra-mfa-prompt-a-reyes.png)
<sub>Screenshot 52: Getting into the privileged access system now takes a second factor. The account name is blacked out because the tenant domain contains my real name.</sub>

---

## Architecture

The full record, with every decision and failure mode, is in [ARCHITECTURE.md](ARCHITECTURE.md).

### Component view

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

### Sequence: an admin signs in with Entra SSO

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

### Lifecycle: an account from CSV to ticket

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

### Trust boundaries

| Boundary | Direction | Protocol | What crosses |
|---|---|---|---|
| Vault to DC01 | Vault out | LDAPS 636 (389 for CRL) | Bind as `svc-cyberark-ldap`, user and group lookups. Opened in the Vault firewall with `AllowNonStandardFWAddresses` |
| CPM to targets | CPM out | LDAPS 636 (domain), SMB/RPC (APP01), SSH 22 (LNX01) | Logon as the account or the reconcile account, password set |
| Host to PVWA | Host out | HTTPS 443 | REST logon token, Safe and account JSON. Never a password in output |
| Host to DC01 | Host to VM | PowerShell Direct (VMBus) | AD writes from scripts 01, 04, 05, 06, 07 |
| DC01 to Entra | Agent out | HTTPS 443 | Meridian OU users, groups, password hashes (Cloud Sync, PHS) |
| Browser between Entra and PVWA | Redirect | HTTPS, SAML 2.0 HTTP-POST | Signed assertion with NameID only. No password reaches PVWA |
| Host to Jira | Host out | HTTPS 443, Basic auth | Account name, Safe, platform, CPM reason. Token read from a DPAPI file |

### Who owns what

| Object | Owner (single writer) |
|---|---|
| People, groups, OUs in meridian.lab | AD (script 01, then admins) |
| Vault roles of LDAP users | LDAP directory mappings, not the user record (the API refuses user edits on external users) |
| Safe membership | Script 03 from `meridian-safe-members.csv` |
| Account passwords | CPM after onboarding. Script 04/06 write it once, Vault first |
| Entra copy of Meridian users | Cloud Sync (read-only in Entra) |
| MFA requirement | Entra Conditional Access |
| CPM failure tickets | Script 09 opens, a human closes |

### Failure modes

| If this fails | What happens | Fails |
|---|---|---|
| DC01 / LDAPS | LDAP logins fail. CyberArk-auth Administrator still works | Closed |
| Entra ID | SSO button fails. LDAP login still works (see F8) | Open, by design for the lab |
| CPM01 | No rotation or verify. Passwords stay usable from the Vault | Open for access, closed for rotation |
| Reconcile account broken | Drifted passwords stay drifted until fixed. The report shows it | Visible |
| Jira or its token | Script 09 errors. Failures still show in PVWA and the report | Visible |
| PVWA saml.config missing | SSO errors with CAWS00001E, LDAP unaffected | Closed |

---

## Lab environment

| System | IP | Role here |
|---|---|---|
| DC01 | 192.168.50.10 | AD DS, DNS, enterprise CA, Entra Cloud Sync agent |
| VAULT01 | .20 | Digital Vault, workgroup, hardened |
| PVWA01 | .30 | PVWA 15.0.0 (15.0.0.27), REST API, SAML service provider |
| CPM01 | .31 | Central Policy Manager (PasswordManager) |
| PSM01 | .32 | Installed in Part 1, used in Part 3 |
| APP01 | .40 | New. Windows Server 2022, domain-joined, in `OU=Servers` |
| LNX01 | .41 | New. RHEL 9.9 minimal, manual DNS A record |

| Account | Type | Purpose |
|---|---|---|
| a.reyes | Person, CA-PAM-Admins | Vault admin, runs the scripts, SSO test user |
| k.brooks | Person, CA-Auditors | Auditor role |
| m.chen, d.okafor, s.patel, l.novak, r.silva | People, CA-PAM-Users | PVWA users |
| adm-mchen | Domain Admin | Tier 0 target |
| svc-backup, svc-reporting, svc-webapp | Service accounts | Tier 1 targets |
| svc-cpm-reconcile | Service account | Reconcile account, reset rights on `OU=Service Accounts` only |
| svc-cyberark-ldap | Service account | Vault LDAP bind |
| APP01\Administrator, LNX01 root | Local | Tier 1 server targets |

| AD group | Vault role / Safe role |
|---|---|
| CA-PAM-Admins | Vault Admins. Manager on every Safe, no Use/Retrieve on Tier 0 |
| CA-Auditors | Auditors. List and audit on every Safe |
| CA-PAM-Users | PVWA users |
| CA-T0-ADAdmins | Use/Retrieve on Tier 0, with approval |
| CA-T0-Approvers | Approve Tier 0 requests, can't use them |
| CA-T1-WinOps / CA-T1-LinuxOps / CA-T1-AppOwners | Use/Retrieve on their Tier 1 Safe |

---

## Build walkthrough

Every script is in [scripts/](scripts/) with a header saying what it does and how to run it. All of them run from the Hyper-V host.

### Phase 1: Seed the Meridian org in AD

1. **Ran [01-seed-meridian-ad.ps1](scripts/01-seed-meridian-ad.ps1)** over PowerShell Direct to DC01. It creates `OU=Meridian` with People, Admin Accounts, Service Accounts and `Groups\CyberArk`, 12 synthetic users, and the CA-* groups. Target accounts get random passwords because the CPM takes them over later. Screenshots [01](screenshots/01-ad-seed-script-output.png), [02](screenshots/02-ad-meridian-ou-structure.png).

   ![02: Meridian OU structure](screenshots/02-ad-meridian-ou-structure.png)
   <sub>Screenshot 02: One OU tree for the whole org, with the CyberArk groups in their own folder so group-based access is easy to audit.</sub>

### Phase 2: LDAP integration

1. **Opened the hardened Vault to DC01** with [02-prep-vault-for-ldaps.ps1](scripts/02-prep-vault-for-ldaps.ps1): trust the Meridian root CA, add a hosts entry, and allow 636 and 389 to DC01 in `dbparm.ini`. Hardening blocked PowerShell Direct and file copy, so this went in through a small transfer disk (What broke [#1](#1-the-hardened-vault-refused-powershell-and-file-copy)). Screenshot [03](screenshots/03-vault-ldaps-firewall-prep.png).
2. **Connected the domain in PVWA** under User Provisioning > LDAP Integration, binding as `svc-cyberark-ldap` over SSL. Screenshot [04](screenshots/04-pvwa-ldap-domain-connection.png).
3. **Mapped groups to Vault roles:** CA-PAM-Admins to Vault admins, CA-Auditors to Auditors, CA-PAM-Users to Users. Screenshot [05](screenshots/05-pvwa-ldap-directory-mappings.png).
4. **Logged in as a.reyes with her AD password.** Screenshot [06](screenshots/06-pvwa-ldap-login-a-reyes.png).

### Phase 3: Safe design and bulk creation

The design is in [docs/safe-design.md](docs/safe-design.md). Naming is `MER-<Tier>-<Scope>`. Tier 0 is anything that can take over the domain.

1. **Ran [03-new-meridian-safes.ps1](scripts/03-new-meridian-safes.ps1)** as a.reyes. It reads `meridian-safes.csv` and `meridian-safe-members.csv`, creates each Safe, and adds groups with role presets (Manager, User, UserWithApproval, Approver, Auditor). Screenshots [07](screenshots/07-rest-bulk-safe-creation-output.png), [08](screenshots/08-pvwa-meridian-safes.png).
2. **Removed the creator.** CyberArk adds whoever creates a Safe as a full member. On Tier 0 that meant the PAM admin could pull domain admin passwords. The script now deletes the creator's membership as its last step. Before [09](screenshots/09-pvwa-t0-members-creator-full.png) and after [10](screenshots/10-pvwa-t0-members-after-cleanup.png).

   | Before | After |
   |---|---|
   | ![09](screenshots/09-pvwa-t0-members-creator-full.png) | ![10](screenshots/10-pvwa-t0-members-after-cleanup.png) |

   <sub>Screenshots 09 and 10: Before, a.reyes sits on the Tier 0 Safe with every permission because she created it. After, only the designed groups are left.</sub>

### Phase 4: Tier 0 controls and account onboarding

1. **Built platform `MER-WinDomain-T0`** as a copy of the Windows domain platform, and added Master Policy exceptions for dual control, exclusive access and one-time passwords. Screenshots [11](screenshots/11-platform-mer-windomain-t0.png), [12](screenshots/12-master-policy-t0-exceptions.png).
2. **Ran [04-onboard-accounts.ps1](scripts/04-onboard-accounts.ps1)** from `meridian-accounts.csv`. For each account it generates a password in memory, writes it to the Vault first and then to AD, and turns on CPM management. Nothing is printed. Screenshots [13](screenshots/13-rest-csv-onboarding-output.png), [14](screenshots/14-pvwa-accounts-onboarded.png).
3. **Verified svc-backup with the CPM.** Screenshot [15](screenshots/15-cpm-verify-success.png). The first CPM Change failed on the domain's 1-day minimum password age (What broke [#7](#7-the-first-cpm-change-failed-on-a-one-day-rule)). Screenshot [16](screenshots/16-cpm-change-success.png) is the Change that went green at 7:37 PM, once the PSO and reconcile fixes were in.

### Phase 5: Break it on purpose, reconcile

1. **Created the reconcile account** with [05-new-reconcile-account.ps1](scripts/05-new-reconcile-account.ps1): `svc-cpm-reconcile`, delegated Reset Password and unlock on `OU=Service Accounts` only. Screenshot [17](screenshots/17-ad-reconcile-account-delegation.png). Re-running script 03 and 04 added its Safe `MER-PAM-ReconcileAccounts` and onboarded it. Screenshot [18](screenshots/18-rest-rerun-adds-reconcile-safe.png).
2. **Linked it to the three service accounts** through the REST API, because the 15.0 account page had no Linked Accounts section. Screenshot [19](screenshots/19-rest-link-reconcile-account.png).
3. **Broke svc-backup:** reset its password directly in AD, the way a helpdesk tech would. Screenshot [20](screenshots/20-ad-out-of-band-password-reset.png).
4. **Verify failed, as it should.** Screenshot [21](screenshots/21-cpm-verify-failed-unsynced.png).

   ![21: Verify failed after out-of-band reset](screenshots/21-cpm-verify-failed-unsynced.png)
   <sub>Screenshot 21: CyberArk notices the password in the Vault no longer works. This is the detection half of the control.</sub>

5. **Reconcile failed, which wasn't the plan.** That turned into a 91-minute investigation (What broke [#8](#8-the-reconcile-account-was-rejected-and-never-reached-active-directory)). Screenshots [22](screenshots/22-cpm-reconcile-failed-prereconcile.png) to [28](screenshots/28-reconcile-account-verified.png).
6. **Reconcile succeeded** once the real cause was fixed. Screenshot [29](screenshots/29-cpm-reconcile-success.png).

   ![29: Reconcile success](screenshots/29-cpm-reconcile-success.png)
   <sub>Screenshot 29: The reconcile account resets svc-backup and the Vault is back in sync. Detection plus correction, with an account that can't touch anything outside one OU.</sub>

### Phase 6: Windows and Linux targets

1. **Built APP01** (Windows Server 2022) and joined it to meridian.lab. Screenshot [30](screenshots/30-app01-domain-joined.png).
2. **Onboarded APP01\Administrator** to `MER-T1-WinServers-Local` on the WinServerLocal platform, Vault first, then the local password. Screenshots [31](screenshots/31-rest-onboard-app01-local-admin.png), [32](screenshots/32-cpm-verify-app01-local-admin.png).
3. **CPM Change failed with winRc 2245.** The domain's 1-day minimum password age applies to local accounts on member servers too. Screenshot [33](screenshots/33-cpm-change-app01-local-admin.png).
4. **Fixed it without weakening the domain** using [07-servers-ou-local-password-gpo.ps1](scripts/07-servers-ou-local-password-gpo.ps1): a new `OU=Servers` and a GPO with minimum age 0, length 14, complexity and history 24. Account policy in an OU-linked GPO doesn't touch domain accounts but does apply to the local SAM. The Change then succeeded. Screenshot [34](screenshots/34-gpo-servers-local-password-policy.png).

   | Failed | Fix |
   |---|---|
   | ![33](screenshots/33-cpm-change-app01-local-admin.png) | ![34](screenshots/34-gpo-servers-local-password-policy.png) |

   <sub>Screenshots 33 and 34: The CPM change fails on a policy meant for domain users. `net accounts` on APP01 after the GPO shows minimum age 0 for local accounts only.</sub>

5. **Built LNX01** (RHEL 9.9 minimal), added its DNS A record by hand, onboarded root to `MER-T1-Linux-Root` on UnixSSH, and the CPM verified and changed it. Screenshots [35](screenshots/35-rest-onboard-lnx01-root.png), [36](screenshots/36-cpm-change-lnx01-root-success.png).

### Phase 7: The compliance report

1. **Ran [08-compliance-report.ps1](scripts/08-compliance-report.ps1).** It pulls every account and every Safe member over REST and writes two CSVs and an HTML page. It flags UNMANAGED, CPM FAILURE, STALE VERIFY (over 7 days) and PASSWORD AGE (over 30 days). Documented exceptions show in yellow instead of red. It never retrieves a password. Screenshots [37](screenshots/37-compliance-report-console.png), [38](screenshots/38-compliance-report-html.png).

   ![38: Compliance report before](screenshots/38-compliance-report-html.png)
   <sub>Screenshot 38: The first run found real problems I didn't know about: two accounts that had never verified, the creator still sitting on the reconcile Safe, and the LDAP bind account unmanaged.</sub>

2. **Fixed what it found:** set `displayName` on adm-mchen and svc-webapp (the same trap as What broke [#8](#8-the-reconcile-account-was-rejected-and-never-reached-active-directory)), removed a.reyes from the reconcile Safe, and recorded the bind account as an accepted exception. Re-ran it. Screenshot [39](screenshots/39-compliance-report-after-remediation.png).

### Phase 8: Jira ticket on CPM failure

1. **Created a Jira Cloud space** "Meridian PAM", key PAM. Screenshot [40](screenshots/40-jira-pam-project-empty.png). Stored the API token once with DPAPI (`Export-Clixml`), so only the same Windows user on the same host can read it. The site URL lives in a file too, so it never shows on screen.
2. **Stopped LNX01 and asked the CPM to verify root.** It failed.
3. **Ran [09-jira-on-cpm-failure.ps1](scripts/09-jira-on-cpm-failure.ps1).** It finds every account whose CPM status is failure, checks Jira for an open ticket with label `cyberark-<id>`, and opens one if there isn't one, with the Safe, platform and the CPM's own reason. Screenshots [41](screenshots/41-jira-ticket-raised-console.png), [42](screenshots/42-jira-cpm-failure-ticket.png).

   ![42: Jira ticket](screenshots/42-jira-cpm-failure-ticket.png)
   <sub>Screenshot 42: The ticket an on-call engineer would get, written in plain language with the next step in it. Personal details cropped.</sub>

4. **Started LNX01, verified green, closed PAM-1.** Screenshot [43](screenshots/43-jira-ticket-resolved.png).

### Phase 9: Entra Cloud Sync

1. **Checked what was already there.** The tenant runs Entra Connect Sync for a separate forest. A second Connect server isn't supported, so I used Cloud Sync, which runs side by side.
2. **Installed the Cloud Sync agent on DC01** with a cloud-only Hybrid Identity Administrator and a gMSA. Screenshot [44](screenshots/44-cloud-sync-agent-configured.png).
3. **Scoped the sync to `OU=Meridian,DC=meridian,DC=lab`** with password hash sync on. Screenshot [45](screenshots/45-cloud-sync-config-scoped.png). Meridian users and groups appeared in Entra. Screenshot [46](screenshots/46-entra-meridian-groups-synced.png).

### Phase 10: Entra SAML SSO and MFA

The steps are in [docs/entra-saml-sso-runbook.md](docs/entra-saml-sso-runbook.md). In short:

1. **Added the gallery app** "CyberArk SAML Authentication" as "Meridian PVWA". Entity ID `PasswordVault`, reply URL `https://pvwa01.meridian.lab/PasswordVault/api/auth/saml/logon`, NameID `user.onpremisessamaccountname` so Entra sends `a.reyes`, the same name the Vault knows from LDAP. Assigned CA-PAM-Admins. Screenshots [47](screenshots/47-entra-gallery-cyberark-saml-app.png), [48](screenshots/48-entra-pvwa-saml-config.png).
2. **Configured PVWA:** the saml authentication method ("Entra ID SSO"), the SAML settings (login URL, cert serial, service provider `PasswordVault`), and the Entra signing cert in the machine store. Screenshot [49](screenshots/49-pvwa-login-entra-sso-option.png).
3. **Wrote `saml.config`** from CyberArk's template on PVWA01. PVWA 15 doesn't create it.
4. **Allowed `saml` on the LDAP mappings.** For LDAP users the mapping decides which login methods are allowed, not the user record.
5. **Added `https://login.microsoftonline.com` to Allowed Referrers.**
6. **Signed in through Entra as a.reyes.** Screenshot [50](screenshots/50-pvwa-sso-signed-in-a-reyes.png).

   ![50: Signed in via SSO](screenshots/50-pvwa-sso-signed-in-a-reyes.png)
   <sub>Screenshot 50: a.reyes in PVWA through Entra. Same Vault user, same permissions, no CyberArk password typed.</sub>

7. **Created Conditional Access policy `MER-PVWA-Require-MFA`:** CA-PAM-Admins, app Meridian PVWA, grant requires MFA, state On. The next sign-in asked for an Authenticator number match. Screenshots [51](screenshots/51-entra-ca-pvwa-require-mfa.png), [52](screenshots/52-entra-mfa-prompt-a-reyes.png).

   | Policy | Result |
   |---|---|
   | ![51](screenshots/51-entra-ca-pvwa-require-mfa.png) | ![52](screenshots/52-entra-mfa-prompt-a-reyes.png) |

   <sub>Screenshots 51 and 52: One policy, scoped to the people who run CyberArk and the one app, and the prompt it produces.</sub>

---

## What broke and how I fixed it

Nineteen things broke. Each one taught something that would bite a real deployment.

### 1. The hardened Vault refused PowerShell and file copy

- **Saw:** `New-PSSession` to VAULT01 failed, and `Copy-VMFile` returned `0x800710DF`.
- **Diagnosed:** Vault hardening turns off the guest services those depend on.
- **Cause:** Working as designed. The Vault is meant to be an island.
- **Fix:** Typed the few commands in the VM console, and moved files on a small VHDX (`xfer.vhdx`) attached to the VM.
- **Lesson:** Plan the file path into a hardened Vault before you need it. Don't weaken hardening to save time.

### 2. The 15.0 API rejected a permission that used to exist

- **Saw:** `PASWS168E` on Safe member creation.
- **Cause:** `importAccounts` isn't a valid permission in the 15.0 REST API.
- **Fix:** Removed it from the role presets in script 03.
- **Lesson:** Check member permission names against the version you run, not old examples.

### 3. Creating a Safe gave me every Tier 0 password

- **Saw:** a.reyes on the Tier 0 Safe with Full permissions. Screenshot [09](screenshots/09-pvwa-t0-members-creator-full.png).
- **Cause:** CyberArk adds the Safe creator as a full member.
- **Fix:** Script 03 deletes the creator's membership at the end. Screenshot [10](screenshots/10-pvwa-t0-members-after-cleanup.png).
- **Lesson:** Automation that creates Safes has to clean up after itself, or separation of duties is broken from day one.

### 4. The Vault wouldn't let an admin grant what she doesn't hold

- **Saw:** `SFWS0015` when script 03 re-ran against Tier 0.
- **Cause:** a.reyes has no Use/Retrieve on Tier 0 (by design), and you can't grant permissions you don't have.
- **Fix:** Script 03 compares current permissions before updating, and warns instead of failing.
- **Lesson:** This is the control working. I kept it and wrote it up.

### 5. The account page had no Linked Accounts section

- **Saw:** No place in the 15.0 UI to set the reconcile account.
- **Fix:** Linked it through REST with `extraPasswordIndex = 3`. Screenshot [19](screenshots/19-rest-link-reconcile-account.png).
- **Lesson:** When the UI is missing something, the API usually isn't.

### 6. PVWA hung after the VMs came back from saved state

- **Saw:** Ports 443 and 1858 answered, but the web app never loaded.
- **Fix:** `iisreset` on PVWA01.
- **Lesson:** After a host resume, restart IIS on PVWA before testing anything else.

### 7. The first CPM Change failed on a one-day rule

- **Saw:** CPM error 8004 on svc-backup, minutes after onboarding.
- **Diagnosed:** `pm_error.log` and the domain password policy. Screenshot [24](screenshots/24-cpm-error-log-diagnosis.png).
- **Cause:** Minimum password age 1 day. Onboarding had just set the password.
- **Fix:** Fine-grained password policy `PSO-CyberArk-Managed` (minimum age 0, length 20) on the CPM-managed accounts, in [06-fix-cpm-managed-accounts.ps1](scripts/06-fix-cpm-managed-accounts.ps1). Screenshot [25](screenshots/25-fix-pso-and-resync.png).
- **Lesson:** CPM-managed accounts need their own password policy. Don't weaken the domain default.

### 8. The reconcile account was rejected and never reached Active Directory

- **Saw:** Reconcile failed with `CACPM406E PreReconcile process failed`, code 8005, "invalid, expired, locked or disabled user". Verify on the reconcile account failed the same way. Screenshots [22](screenshots/22-cpm-reconcile-failed-prereconcile.png), [23](screenshots/23-reconcile-account-verify-failed.png).
- **Diagnosed, and what I ruled out:**
  - The account was enabled, unlocked, and its delegation was correct.
  - DC01 had **no** logon events for it at all (no 4624, 4625, 4768 or 4776), while svc-reporting on the same platform logged a normal 4776 and 4624. So the CPM was failing before it ever talked to AD.
  - Not special characters, not the OU, not Safe permissions, not path length (I renamed the object to test). The Vault JSON and AD attributes looked identical to svc-reporting.
  - Along the way, manual password updates were rejected with `EPVWF061E` because the platform's password length was 12 and my test passwords were longer. Raised it to 24. Screenshot [26](screenshots/26-platform-password-length-24.png).
  - A raw LDAPS bind from CPM01 as the reconcile account worked. So AD and the password were fine.
- **Found it:** Turned on `Debug=Yes` for the LDAP plugin. The debug log showed the plugin looks the user up by **displayName**. Screenshot [27](screenshots/27-cpm-debug-log-root-cause.png).
- **Cause:** Script 05 created `svc-cpm-reconcile` without a displayName. The plugin found nothing and returned LDAP 49, which CyberArk reports as 8005.
- **Fix:** `Set-ADUser svc-cpm-reconcile -DisplayName svc-cpm-reconcile`. Verify passed at 7:21 PM. Reconcile on svc-backup passed at 7:32 PM. Screenshots [28](screenshots/28-reconcile-account-verified.png), [29](screenshots/29-cpm-reconcile-success.png).

  | The clue | The fix |
  |---|---|
  | ![27](screenshots/27-cpm-debug-log-root-cause.png) | ![29](screenshots/29-cpm-reconcile-success.png) |

- **Lesson:** "Invalid user" from the CPM doesn't always mean the password. When the DC has no logon event, the failure is inside the plugin, and its debug log is the fastest way in. Set Debug back to No afterwards, because the log is verbose.

### 9. The platform rejected passwords that were too strong

- **Saw:** `EPVWF061E` on a 30-character manual password.
- **Cause:** The platform length was 12. PVWA rejects manual passwords that don't match the platform policy, including longer ones.
- **Fix:** Platform length 24. Scripts 04 and 06 now generate exactly 24 characters with every class and stop loudly if the Vault update fails.
- **Lesson:** Set platform password policy before onboarding, and make scripts check the Vault's answer.

### 10. Two accounts had never been verified, and nobody noticed

- **Saw:** The first compliance report flagged adm-mchen and svc-webapp. Screenshot [38](screenshots/38-compliance-report-html.png).
- **Cause:** Script 01 seeded them with full names as displayName. Same plugin trap as #8.
- **Fix:** displayName set to the sAMAccountName, verified, report re-run. Screenshot [39](screenshots/39-compliance-report-after-remediation.png).
- **Lesson:** This is why the report exists. Silent CPM failures are the normal state of an unmonitored vault.

### 11. Rotating a local admin failed on a domain rule

- **Saw:** APP01 Change failed with `winRc=2245`. Screenshot [33](screenshots/33-cpm-change-app01-local-admin.png).
- **Cause:** The domain's 1-day minimum password age applies to local accounts on member servers.
- **Fix:** `OU=Servers` plus GPO `MER-Servers-LocalAccount-PasswordPolicy`. Screenshot [34](screenshots/34-gpo-servers-local-password-policy.png).
- **Lesson:** OU-linked account policy only reaches local accounts. That is exactly what was needed.

### 12. The Linux VM couldn't see its disk, then couldn't be found

- **Saw:** The RHEL installer reported no usable disks, then "boot loader did not load".
- **Fix:** Rebuilt the VM with the ISO attached explicitly and the Microsoft UEFI CA Secure Boot template. After install, added a DNS A record by hand, because Linux doesn't register in AD DNS.
- **Lesson:** Gen 2 Linux on Hyper-V needs the right Secure Boot template from the start.

### 13. Removing a member named a.reyes returned 404

- **Saw:** IIS 404 on `DELETE .../Members/a.reyes`.
- **Cause:** IIS treats `.reyes` as a file extension.
- **Fix:** Trailing slash: `.../Members/a.reyes/`.
- **Lesson:** Usernames with dots need the trailing slash in every Safe member call.

### 14. My own browser login kicked my script out

- **Saw:** `ITACM040S` in the middle of a REST run.
- **Cause:** One Vault session per user. Logging into PVWA as a.reyes ended the script's session as a.reyes.
- **Lesson:** Give automation its own identity. In the lab I just didn't do both at once.

### 15. The Cloud Sync wizard couldn't register MFA

- **Saw:** "Unsupported browser" when the agent wizard tried to set up MFA for the admin account.
- **Fix:** Registered MFA first at aka.ms/mysecurityinfo in a normal browser, then ran the wizard.

### 16. The SSO button failed before reaching Entra

- **Saw:** "Failed to initiate SSO authn request to the identity provider" (`CAWS00001E`).
- **Diagnosed:** `PVWA.App.log` said `saml.config doesn't exist`.
- **Fix:** Built it from `saml.config.template` in the PVWA folder, with the Entra identifier, login URL and signing cert.
- **Lesson:** PVWA 15 needs this file and the installer doesn't create it. The log names the exact path.

### 17. Entra let her in, the Vault didn't

- **Saw:** `ITATS198E User a.reyes is not allowed to use this authentication method.`
- **What didn't work, and why:**
  - Adding SAML to her `authenticationMethod`: `PASWS168E`, not a valid value.
  - Adding `ldap` to `allowedAuthenticationMethods`: `PASWS347E`, that list only takes external methods.
  - a.reyes editing herself: `ITATS015E You cannot update your own account.`
  - The Vault Administrator editing her: `ITATS692E`, user properties of an external (LDAP) user can't be changed.
- **Cause:** For LDAP users, allowed login methods come from the directory mapping.
- **Fix:** `AllowedAuthenticationMethods = saml` on the three Meridian mappings.
- **Lesson:** Two of those refusals are separation of duties working. I kept them in the write-up.

### 18. I broke LDAP login for everyone while fixing SSO

- **Saw:** Right after the mapping update, LDAP logins failed with `PASWS013E Authentication failure`. AD showed zero bad password attempts.
- **Diagnosed:** Read the mappings back. The group filter had gone from `^CN=CA-PAM-Admins,` to `^\^CN=CA-PAM-Admins,$`.
- **Cause:** My command read each mapping and wrote the whole object back. The API returns the group filter in its internal form but expects a plain group name on write, so it wrapped it a second time. No user matched any mapping.
- **Fix:** Wrote the mappings again with plain group names (`CA-PAM-Admins`, `CA-Auditors`, `CA-PAM-Users`). LDAP came back, then SAML was added the same way.
- **Lesson:** Never round-trip a CyberArk mapping object. Send only the fields you mean to set, and test a normal login right after any mapping change.

### 19. "Access is denied", with no error code at all

- **Saw:** The full Entra round trip and MFA worked, the Vault logged a successful logon, and the browser showed a blank "Access is denied".
- **Cause:** PVWA checks where a login POST came from. Entra's sign-in site wasn't on the list.
- **Fix:** Options > Access Restrictions > Allowed Referrers: `https://login.microsoftonline.com`.
- **Lesson:** When the Vault says yes and the page says no, look at PVWA's own access restrictions.

---

## Findings

| ID | Finding | Risk | Status |
|---|---|---|---|
| F1 | Safe creator auto-added with Full rights, including Tier 0 | PAM admins could use Tier 0 accounts | Fixed. Script 03 removes the creator |
| F2 | Accounts created without displayName fail silently in the LDAP plugin | Passwords never verified or rotated | Fixed for all 4 affected accounts. Script 05 sets it |
| F3 | `svc-cyberark-ldap` (Vault bind account) is unmanaged | Static password | Accepted exception. Rotated manually per the Vault Operations Runbook |
| F4 | Root SSH password login allowed on LNX01 | Direct root logon possible | Open. Lab tradeoff. Production uses a logon account and `PermitRootLogin no` |
| F5 | LDAP plugin Debug was turned on for diagnosis | Verbose logs on CPM01 | Open until set back to No |
| F6 | WinServerLocal, UnixSSH and MER-WinDomain-T0 still use the default length 12 | Weaker generated passwords | Open |
| F7 | Mapping group filters now use match type Contains instead of Exact | A group named like `CA-PAM-Admins-Old` would also match | Open, low |
| F8 | Admins can still log in with LDAP and skip Entra MFA | MFA can be bypassed | Open. Production: SAML only for admins, keep a break-glass CyberArk account |
| F9 | Jira API token on the host in a DPAPI file, expires 2026-12-31 | Token theft by the same Windows user | Accepted for the lab. Production: a secrets manager, service account |
| F10 | PVWA logs `DeleteAssertionCommand` errors when cleaning old SAML assertions | Noise, possible replay-cache growth | Open, low |

---

## Design decisions

The full log is in [ARCHITECTURE.md](ARCHITECTURE.md).

| ID | Decision | Why | Rejected |
|---|---|---|---|
| D1 | Tiered Safes, `MER-<Tier>-<Scope>` | Tier 0 gets its own controls and members | One Safe per team |
| D2 | PAM admins manage Tier 0 but can't use it | Separation of duties | Admins with full rights |
| D3 | Everything from CSV through REST | Repeatable, reviewable, re-runnable | Clicking in PVWA |
| D5 | Vault first, then AD, when setting passwords | A failed Vault write never leaves AD out of sync | AD first |
| D7 | Reconcile account with OU-scoped reset rights | Least privilege | Domain Admin as reconcile account |
| D8, D9 | (New) PSO for CPM accounts, OU GPO for server local accounts | Fix rotation without weakening domain policy | Lowering the domain minimum age |
| D15 | (Revised) Entra Cloud Sync instead of Entra Connect | Tenant already runs Connect for another forest | Second Connect server |
| D17 | NameID = onPremisesSamAccountName | Entra sends the exact name the Vault knows from LDAP | UPN, which would need a separate SAML user |
| D18 | (New) Allow saml on the LDAP mappings, not per user | The Vault won't let anyone edit an LDAP user's properties | Per-user change |
| D14 | Jira token in DPAPI, site URL in a file | No secrets in scripts or screenshots | Token in the script |
| D21 | (Revised) RHEL 9.9 for the Linux target | Matches what most enterprises run | Ubuntu 24.04 |

---

## Configuration reference

### Safes

| Safe | Platform | Members (role) |
|---|---|---|
| MER-T0-DomainAdmins | MER-WinDomain-T0 | CA-PAM-Admins (Manager), CA-T0-ADAdmins (UserWithApproval), CA-T0-Approvers (Approver), CA-Auditors (Auditor) |
| MER-T1-WinServers-Local | WinServerLocal | CA-PAM-Admins, CA-T1-WinOps (User), CA-Auditors |
| MER-T1-Linux-Root | UnixSSH | CA-PAM-Admins, CA-T1-LinuxOps (User), CA-Auditors |
| MER-T1-ServiceAccounts | WindowsDomainLDAP | CA-PAM-Admins, CA-T1-AppOwners (User), CA-Auditors |
| MER-PAM-ReconcileAccounts | WindowsDomainLDAP | CA-PAM-Admins, CA-Auditors |

All Safes: CPM `PasswordManager`, 5 versions retained.

### Accounts

| Account | Address | Safe | Platform |
|---|---|---|---|
| adm-mchen | meridian.lab | MER-T0-DomainAdmins | MER-WinDomain-T0 |
| svc-backup, svc-reporting, svc-webapp | meridian.lab | MER-T1-ServiceAccounts | WindowsDomainLDAP |
| svc-cpm-reconcile | meridian.lab | MER-PAM-ReconcileAccounts | WindowsDomainLDAP |
| Administrator | app01.meridian.lab | MER-T1-WinServers-Local | WinServerLocal |
| root | lnx01.meridian.lab | MER-T1-Linux-Root | UnixSSH |
| svc-cyberark-ldap | DC01.meridian.lab | VaultInternal | WinDomain (created by the LDAP wizard, unmanaged) |

### Platforms and policy

| Setting | Value |
|---|---|
| WindowsDomainLDAP PasswordLength | 24 (was 12) |
| LDAP plugin | `CyberArk.Extensions.Plugin.LDAP.dll`, UseSSL Yes, Debug No after diagnosis |
| MER-WinDomain-T0 Master Policy exceptions | Dual control, exclusive access, one-time password |
| PSO-CyberArk-Managed | MinPasswordAge 0, MinLength 20, no expiry, applied to the 4 CPM-managed domain accounts |
| MER-Servers-LocalAccount-PasswordPolicy (OU=Servers) | MinimumPasswordAge 0, MinimumPasswordLength 14, complexity on, history 24 |
| Reconcile delegation | Reset Password, pwdLastSet, lockoutTime on `OU=Service Accounts` |

### LDAP

| Setting | Value |
|---|---|
| Directory | meridian.lab, LDAPS 636 to DC01, bind `svc-cyberark-ldap@meridian.lab` |
| Vault firewall | `AllowNonStandardFWAddresses=[192.168.50.10],Yes,636:outbound/tcp,389:outbound/tcp` |
| Mappings | Vault admins: CA-PAM-Admins. Auditors: CA-Auditors. Users: CA-PAM-Users. All with AllowedAuthenticationMethods `saml` |

### PVWA SAML

| Setting | Value |
|---|---|
| Authentication Methods > saml | DisplayName "Entra ID SSO", Enabled Yes, LogoffUrl = Entra logout URL |
| SAML Settings | SamlEnabled Yes, AuthorizeSAMLAuthOnly No, ServiceProviderName PasswordVault, IdentityProviderCertificateSN = Entra signing cert serial |
| saml.config | `C:\inetpub\wwwroot\PasswordVault\saml.config` from `saml.config.template` |
| Access Restrictions > Allowed Referrers | `https://login.microsoftonline.com` |

### Entra ID

| Setting | Value |
|---|---|
| Cloud Sync | Agent on DC01, gMSA, scope `OU=Meridian,DC=meridian,DC=lab`, password hash sync on |
| Enterprise app | Meridian PVWA (gallery: CyberArk SAML Authentication) |
| Identifier / Reply URL | `PasswordVault` / `https://pvwa01.meridian.lab/PasswordVault/api/auth/saml/logon` |
| Sign-on URL | `https://pvwa01.meridian.lab/PasswordVault/v10/logon/saml` |
| NameID | `user.onpremisessamaccountname` |
| Assigned | CA-PAM-Admins |
| Conditional Access | MER-PVWA-Require-MFA: CA-PAM-Admins, Meridian PVWA, require MFA, On |

### Jira

| Setting | Value |
|---|---|
| Space | Meridian PAM, key PAM, issue type Task |
| Dedupe label | `cyberark-<account id with _ as ->` |
| Auth | Basic (email + API token from DPAPI file) |

---

## Honest wall

**What this proves:** the Safe design holds separation of duties in practice, onboarding and reporting run from code, the CPM detects and repairs drift with a least-privilege account, failures reach a ticketing system, and admins can sign in with Entra SSO and MFA.

**What it doesn't:**

- One person played every role. Dual control on Tier 0 is configured, but I didn't run a real request and approval between two people.
- The scripts run as a.reyes, a human admin. Production would use a dedicated automation identity (CyberArk Secrets Manager or a scoped API user).
- Script 09 ran by hand, not on a schedule.
- LDAP login still works for admins, so MFA can be skipped (F8).
- Cloud Sync and Conditional Access ran in my own tenant, not a company tenant with existing policies to work around.
- No load, no performance numbers, one CPM.
- Root SSH password login is on for LNX01 (F4).

**What production would need:** SAML-only for admin roles with a sealed break-glass account, a service identity for automation, scheduled report and ticket runs, exact-match group filters, PasswordLength 24 on every platform, and a reconcile account for Linux.

---

## What I'd do next

1. Part 3: CPM plugin, PSM connector with session recording, ServiceNow break-glass, Accounts Discovery.
2. Close F5 to F8.
3. Run script 09 every 15 minutes from Task Scheduler with its own identity.
4. Run the Tier 0 dual control flow with two real users and capture the request, approval and audit trail.
5. Vault Operations Runbook: backup and restore, DR failover, Master Policy review, break-glass.

---

## Repo layout

```
.
├── README.md
├── ARCHITECTURE.md
├── LICENSE
├── .gitignore
├── data/
│   ├── meridian-safes.csv
│   ├── meridian-safe-members.csv
│   └── meridian-accounts.csv
├── docs/
│   ├── safe-design.md
│   └── entra-saml-sso-runbook.md
├── scripts/
│   ├── 01-seed-meridian-ad.ps1
│   ├── 02-prep-vault-for-ldaps.ps1
│   ├── 03-new-meridian-safes.ps1
│   ├── 04-onboard-accounts.ps1
│   ├── 05-new-reconcile-account.ps1
│   ├── 06-fix-cpm-managed-accounts.ps1
│   ├── 07-servers-ou-local-password-gpo.ps1
│   ├── 08-compliance-report.ps1
│   └── 09-jira-on-cpm-failure.ps1
└── screenshots/
    └── 01 to 52 (see index)
```

---

## Screenshot index

| # | File | What it shows |
|---|---|---|
| 01 | [01-ad-seed-script-output.png](screenshots/01-ad-seed-script-output.png) | Script 01 creating the Meridian org |
| 02 | [02-ad-meridian-ou-structure.png](screenshots/02-ad-meridian-ou-structure.png) | OU tree with the CyberArk groups |
| 03 | [03-vault-ldaps-firewall-prep.png](screenshots/03-vault-ldaps-firewall-prep.png) | Vault firewall opened to DC01 on 636 and 389 |
| 04 | [04-pvwa-ldap-domain-connection.png](screenshots/04-pvwa-ldap-domain-connection.png) | meridian.lab connected over LDAPS |
| 05 | [05-pvwa-ldap-directory-mappings.png](screenshots/05-pvwa-ldap-directory-mappings.png) | AD groups mapped to Vault roles |
| 06 | [06-pvwa-ldap-login-a-reyes.png](screenshots/06-pvwa-ldap-login-a-reyes.png) | a.reyes logged in with her AD account |
| 07 | [07-rest-bulk-safe-creation-output.png](screenshots/07-rest-bulk-safe-creation-output.png) | Safes and members created from CSV |
| 08 | [08-pvwa-meridian-safes.png](screenshots/08-pvwa-meridian-safes.png) | The Meridian Safes in PVWA |
| 09 | [09-pvwa-t0-members-creator-full.png](screenshots/09-pvwa-t0-members-creator-full.png) | Before: creator with Full rights on Tier 0 |
| 10 | [10-pvwa-t0-members-after-cleanup.png](screenshots/10-pvwa-t0-members-after-cleanup.png) | After: designed members only |
| 11 | [11-platform-mer-windomain-t0.png](screenshots/11-platform-mer-windomain-t0.png) | Tier 0 platform |
| 12 | [12-master-policy-t0-exceptions.png](screenshots/12-master-policy-t0-exceptions.png) | Dual control, exclusive access, one-time password |
| 13 | [13-rest-csv-onboarding-output.png](screenshots/13-rest-csv-onboarding-output.png) | Accounts onboarded from CSV |
| 14 | [14-pvwa-accounts-onboarded.png](screenshots/14-pvwa-accounts-onboarded.png) | Accounts in PVWA |
| 15 | [15-cpm-verify-success.png](screenshots/15-cpm-verify-success.png) | CPM verify on svc-backup |
| 16 | [16-cpm-change-success.png](screenshots/16-cpm-change-success.png) | CPM change on svc-backup, green at 7:37 PM after the fixes |
| 17 | [17-ad-reconcile-account-delegation.png](screenshots/17-ad-reconcile-account-delegation.png) | Reconcile account delegated on one OU |
| 18 | [18-rest-rerun-adds-reconcile-safe.png](screenshots/18-rest-rerun-adds-reconcile-safe.png) | Re-run adds the reconcile Safe and account |
| 19 | [19-rest-link-reconcile-account.png](screenshots/19-rest-link-reconcile-account.png) | Reconcile account linked over REST |
| 20 | [20-ad-out-of-band-password-reset.png](screenshots/20-ad-out-of-band-password-reset.png) | The break: reset in AD behind CyberArk's back |
| 21 | [21-cpm-verify-failed-unsynced.png](screenshots/21-cpm-verify-failed-unsynced.png) | Verify catches it |
| 22 | [22-cpm-reconcile-failed-prereconcile.png](screenshots/22-cpm-reconcile-failed-prereconcile.png) | Reconcile fails with 8005 |
| 23 | [23-reconcile-account-verify-failed.png](screenshots/23-reconcile-account-verify-failed.png) | The reconcile account itself fails verify |
| 24 | [24-cpm-error-log-diagnosis.png](screenshots/24-cpm-error-log-diagnosis.png) | pm_error.log during diagnosis |
| 25 | [25-fix-pso-and-resync.png](screenshots/25-fix-pso-and-resync.png) | PSO for CPM accounts and resync |
| 26 | [26-platform-password-length-24.png](screenshots/26-platform-password-length-24.png) | Platform length raised to 24 |
| 27 | [27-cpm-debug-log-root-cause.png](screenshots/27-cpm-debug-log-root-cause.png) | Plugin debug log: lookup by displayName |
| 28 | [28-reconcile-account-verified.png](screenshots/28-reconcile-account-verified.png) | Reconcile account verifies after the fix |
| 29 | [29-cpm-reconcile-success.png](screenshots/29-cpm-reconcile-success.png) | svc-backup reconciled |
| 30 | [30-app01-domain-joined.png](screenshots/30-app01-domain-joined.png) | APP01 joined to meridian.lab |
| 31 | [31-rest-onboard-app01-local-admin.png](screenshots/31-rest-onboard-app01-local-admin.png) | APP01\Administrator onboarded |
| 32 | [32-cpm-verify-app01-local-admin.png](screenshots/32-cpm-verify-app01-local-admin.png) | CPM verifies APP01\Administrator |
| 33 | [33-cpm-change-app01-local-admin.png](screenshots/33-cpm-change-app01-local-admin.png) | Change fails on minimum password age |
| 34 | [34-gpo-servers-local-password-policy.png](screenshots/34-gpo-servers-local-password-policy.png) | OU GPO fixes local account policy |
| 35 | [35-rest-onboard-lnx01-root.png](screenshots/35-rest-onboard-lnx01-root.png) | LNX01 root onboarded |
| 36 | [36-cpm-change-lnx01-root-success.png](screenshots/36-cpm-change-lnx01-root-success.png) | CPM changes root over SSH |
| 37 | [37-compliance-report-console.png](screenshots/37-compliance-report-console.png) | Report run in the console |
| 38 | [38-compliance-report-html.png](screenshots/38-compliance-report-html.png) | Report before remediation |
| 39 | [39-compliance-report-after-remediation.png](screenshots/39-compliance-report-after-remediation.png) | Report after: 0 open findings |
| 40 | [40-jira-pam-project-empty.png](screenshots/40-jira-pam-project-empty.png) | Empty PAM space |
| 41 | [41-jira-ticket-raised-console.png](screenshots/41-jira-ticket-raised-console.png) | Script 09 raises PAM-1 |
| 42 | [42-jira-cpm-failure-ticket.png](screenshots/42-jira-cpm-failure-ticket.png) | The ticket |
| 43 | [43-jira-ticket-resolved.png](screenshots/43-jira-ticket-resolved.png) | Ticket closed after recovery |
| 44 | [44-cloud-sync-agent-configured.png](screenshots/44-cloud-sync-agent-configured.png) | Cloud Sync agent on DC01 |
| 45 | [45-cloud-sync-config-scoped.png](screenshots/45-cloud-sync-config-scoped.png) | Sync scoped to OU=Meridian |
| 46 | [46-entra-meridian-groups-synced.png](screenshots/46-entra-meridian-groups-synced.png) | Meridian groups in Entra |
| 47 | [47-entra-gallery-cyberark-saml-app.png](screenshots/47-entra-gallery-cyberark-saml-app.png) | Gallery app |
| 48 | [48-entra-pvwa-saml-config.png](screenshots/48-entra-pvwa-saml-config.png) | SAML configuration |
| 49 | [49-pvwa-login-entra-sso-option.png](screenshots/49-pvwa-login-entra-sso-option.png) | Entra ID SSO on the PVWA login page |
| 50 | [50-pvwa-sso-signed-in-a-reyes.png](screenshots/50-pvwa-sso-signed-in-a-reyes.png) | Signed in through Entra |
| 51 | [51-entra-ca-pvwa-require-mfa.png](screenshots/51-entra-ca-pvwa-require-mfa.png) | Conditional Access policy |
| 52 | [52-entra-mfa-prompt-a-reyes.png](screenshots/52-entra-mfa-prompt-a-reyes.png) | MFA number match |

---

<div align="center">

## By the numbers

[![Accounts](https://img.shields.io/badge/Accounts_onboarded-8-0A3D62?style=for-the-badge)](#results)
[![Safes](https://img.shields.io/badge/Safes-5-0A3D62?style=for-the-badge)](#configuration-reference)
[![Findings](https://img.shields.io/badge/Open_findings_after_fix-0-2DA44E?style=for-the-badge)](#results)
[![Broke](https://img.shields.io/badge/Things_that_broke-19-CF222E?style=for-the-badge)](#what-broke-and-how-i-fixed-it)
[![Screenshots](https://img.shields.io/badge/Screenshots-52-6E40C9?style=for-the-badge)](#screenshot-index)

## The Meridian PAM Program series

[![Part 1](https://img.shields.io/badge/Part_1-Install_+_DR_Vault-30363D?style=for-the-badge)](https://github.com/ZayLinux26/cyberark-self-hosted-pam-install)
 &#8594; 
[![Part 2, you are here](https://img.shields.io/badge/Part_2-You_are_here-0078D4?style=for-the-badge)](#top)
 &#8594; 
![Part 3](https://img.shields.io/badge/Part_3-CPM_PSM_Break--glass-30363D?style=for-the-badge)

<sub>Part 1 builds the platform. Part 2 puts Safes, accounts and controls on it. Part 3 extends rotation, sessions and break-glass.</sub>

## Let's talk identity

I'm Zay, and I build identity and privileged access systems end to end, then document them so someone else can run them. If you're working on PAM or IGA, I'd like to hear about it.

[![LinkedIn](https://img.shields.io/badge/Connect_on-LinkedIn-0A66C2?style=for-the-badge&logo=linkedin&logoColor=white)](https://www.linkedin.com/in/isaiah-herard)
[![GitHub](https://img.shields.io/badge/Follow_on-GitHub-181717?style=for-the-badge&logo=github&logoColor=white)](https://github.com/ZayLinux26)
[![Email](https://img.shields.io/badge/Email-isaiahherard26%40gmail.com-EA4335?style=for-the-badge&logo=gmail&logoColor=white)](mailto:isaiahherard26@gmail.com)
[![Portfolio](https://img.shields.io/badge/Full-IAM_Portfolio-6E40C9?style=for-the-badge&logo=github&logoColor=white)](https://github.com/ZayLinux26/iam-analyst-portfolio)

[![Stars](https://img.shields.io/github/stars/ZayLinux26/cyberark-safes-rbac-rest-onboarding?style=for-the-badge&logo=github&label=Stars&color=F5C518)](https://github.com/ZayLinux26/cyberark-safes-rbac-rest-onboarding/stargazers)
[![Last commit](https://img.shields.io/github/last-commit/ZayLinux26/cyberark-safes-rbac-rest-onboarding?style=for-the-badge&logo=git&logoColor=white&label=Last_updated)](https://github.com/ZayLinux26/cyberark-safes-rbac-rest-onboarding/commits/main)
[![License: MIT](https://img.shields.io/badge/License-MIT-green?style=for-the-badge)](LICENSE)

<sub>Meridian is a fictional organization. All users and data in this lab are synthetic. CyberArk software was used under license and is not included in this repo.</sub>

[![Back to top](https://img.shields.io/badge/Back_to_top-555555?style=for-the-badge&logo=github&logoColor=white)](#top)

</div>

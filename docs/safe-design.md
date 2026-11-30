# Meridian Safe design (draft, build reference)

Fictional org: **Meridian Health Partners**, a healthcare company. Domain `meridian.lab`.

## Naming

`MER-<Tier>-<Scope>` . Tier 0 = identity plane (can take over the domain). Tier 1 = servers and apps.

## Safes

| Safe | Holds | Platform | Controls |
|---|---|---|---|
| MER-T0-DomainAdmins | `adm-mchen` (Domain Admins) | WinDomain | Dual control (1 approver), exclusive access, one-time password, 1-day rotation |
| MER-T1-WinServers-Local | Local Administrator on Windows member servers | WinServerLocal | 30-day rotation, daily verify |
| MER-T1-Linux-Root | root / sudo accounts on Linux targets | UnixSSH | 30-day rotation, reconcile account set |
| MER-T1-ServiceAccounts | `svc-backup`, `svc-reporting`, `svc-webapp` | WinDomain | 90-day rotation, owner group only |

All Safes: CPM `PasswordManager`, versions retained = 5, audit retention = 90 days (lab).

## AD group to Vault role mapping (LDAP)

| AD group (OU=CyberArk) | Vault role | Members (synthetic) |
|---|---|---|
| CA-PAM-Admins | Vault Admins | a.reyes |
| CA-Auditors | Auditors | k.brooks |
| CA-PAM-Users | Users (PVWA login only) | m.chen, d.okafor, s.patel, l.novak, r.silva |

## Safe permissions matrix

U = Use, R = Retrieve, L = List, A = Authorize requests, M = Manage Safe/members, V = View audit/members

| Group | T0-DomainAdmins | T1-WinServers-Local | T1-Linux-Root | T1-ServiceAccounts |
|---|---|---|---|---|
| CA-PAM-Admins | L M V (no U/R) | L M V | L M V | L M V |
| CA-T0-ADAdmins | U R L (needs approval) | - | - | - |
| CA-T0-Approvers | L A V (no U/R) | - | - | - |
| CA-T1-WinOps | - | U R L | - | - |
| CA-T1-LinuxOps | - | - | U R L | - |
| CA-T1-AppOwners | - | - | - | U R L |
| CA-Auditors | L V | L V | L V | L V |

Separation of duties: the people who run the PAM platform can't pull Tier 0 passwords, and the approver for Tier 0 can't use the accounts they approve.

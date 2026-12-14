# LDAP / AD query reference (generalized)

This page records the **shape** of the LDAP queries used to look up a
student's login-related data on the central directory (`EDU.GVA.ES`).
It is generalized on purpose: no hostnames, credentials, center
identifiers or personal names. Replace the `<placeholders>` with real
values only in a private, uncommitted working copy.

## Servers

- `<ldap-server-primary>` (directory controller, LDAP port)
- `<ldap-server-secondary>` (alternative server for the same domain)

## Search base

- Domain base: `dc=edu,dc=gva,dc=es`
- Organizational unit: `ou=<unit>,dc=edu,dc=gva,dc=es`
- User entry: `cn=<user-id>,ou=<unit>,dc=edu,dc=gva,dc=es`

## Bind account

- A dedicated read-only consultation account, of the form
  `cn=<consultation-account>,ou=<unit>,dc=edu,dc=gva,dc=es`.
- Its password is never stored in this repository. It must not be placed
  on client machines or used for individual lookups; see
  [RISKS.md](RISKS.md) point 8. Access to a specific student's data goes
  through the center's ICT coordinator and the CDC, under named accounts.

## Group search

Groups a user belongs to:

```
(&(member={0})(objectCategory=group))
```

Restricted to one center's group:

```
(&(member={0})(objectCategory=group)(CN=<center-group>))
```

Restricted to student and teacher groups:

```
(&(member={0})(objectCategory=group)(|(cn=ALU_*)(cn=Docente)))
```

## User search

Look up one user by account name within one center:

```
(&(sAMAccountName={0})(objectCategory=person)(objectClass=user)(centro1=<center-id>))
```

List all persons of one center:

```
(&(objectClass=person)(centro1=<center-id>))
```

## Notes

- `{0}` is substituted by the account DN or account name being checked.
- `centro1` is the attribute that ties a person to a center in this
  directory. Its value is a center identifier, not a personal identifier.
- These filters only read data. Nothing here modifies the directory.
- Attributes relevant to login denial (`userWorkstations`, `lockoutTime`,
  `logonHours`, `userAccountControl`, `memberOf`, password expiry) are
  listed in `diagnose/diagnose_login_wifigva.md`.

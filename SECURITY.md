# Security

Report vulnerabilities privately through GitHub Security Advisories if enabled. Keep credentials, actual database dumps and personal data out of issues and workflow logs.

- A plugin can read application data and execute code during migration. Review and pin every source. A valid checksum establishes identity only.
- Use an existing Secret or an external secret controller. Protect Secret access with namespace RBAC. Rails settings and plugin credentials can enter the database and backups. Restrict access to both and enable storage encryption.
- Keep local administrator recovery access. The OIDC preset disables automated linking by email and self-registration. Register a confidential client with a single exact HTTPS callback.
- Validate your own LDAP server, HTTP routing, SMTP and CA bundle. Restrict egress to trusted repositories and endpoints. The optional ingress policy covers the web pods only.
- Backups require a private, versioned bucket with restricted write access and a separate read-only recovery identity. A checksum detects accidental corruption. Restore only trusted snapshots to new isolated targets.
- Freeze database writers and back up the database and files before incompatible migrations. Test a restore before replacing live data.

# Redmine Helm 1.0.0

- Run Redmine 6.1.7 from the Docker Official Image with an external PostgreSQL, MySQL or SQL Server database.
- Pin plugins and themes by Git commit or archive digest. Load archives from HTTPS, OCI or S3-compatible storage.
- Apply database migrations and Redmine settings through ordered hooks. Configure SMTP, LDAPS and Keycloak OIDC using existing Secrets.
- Run scheduled IMAP and repository tasks, PostgreSQL backups and isolated restores.
- Configure an Ingress or HTTPRoute, shared attachments, horizontal scaling, disruption budgets and a Prometheus login probe.

Review the deployment guide before upgrading. Database changes survive rollback. The chart requires an external database and a Secret before the first installation.

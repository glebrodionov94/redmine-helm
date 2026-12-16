# Redmine Helm 2.0.0

- Change the default Docker Official Image to `docker.io/library/redmine:7.0.4-trixie`. This is a major application upgrade from 6.1.7.
- Keep the existing image entrypoint, attachment PVC and Secret layout. Update the Argo CD and Flux examples.
- Check fresh installation and upgrade from chart 1.1.0 with PostgreSQL, the pinned OIDC plugin and a saved attachment.

**Before upgrading** review [the migration checklist](https://github.com/glebrodionov94/redmine-helm/blob/v2.0.0/docs/operations.md#upgrading-to-redmine-7). Rehearse with your plugins. Stop writers and back up the database and attachments before the pre-upgrade hook. Check custom image tags, digests and gem locks. Helm rollback alone cannot revert database migrations.

# Redmine Helm 1.1.0

The application stays on the official Redmine 6.1.7-trixie image. Existing Deployment selectors and attachment claim names are unchanged.

- Split the pod template into configuration, extension and runtime helpers. Added separate resource budgets and read-only helper root filesystems. S3 jobs now read only the two AWS credential keys and optional session token.
- Set availability and termination timings under `rollout`. Single-writer volumes retain Recreate. Rolling updates keep all desired replicas available and need capacity for one extra pod.
- Added per-release scheduling with `spreadAcrossNodes`, an existing service account option and opt-in outbound NetworkPolicy rules. Changes to backup schedules no longer trigger a web rollout.
- Added a Service-level HTTP test, stricter input checks and a development profile. CI exercises a clean installation and an upgrade from the published 1.0.0 package under restricted Pod Security admission.

Before upgrading, back up the database and attachments and reapply your values file with the new defaults. Check custom annotations and environment variables for duplicates or non-string values. Check helper resource quotas and the configured S3 keys. Review the [upgrade procedure](https://github.com/glebrodionov94/redmine-helm/blob/v1.1.0/docs/operations.md#upgrading-from-100).

# Redmine Helm 1.0.0

- Run Redmine 6.1.7 from the Docker Official Image with an external PostgreSQL, MySQL or SQL Server database.
- Pin plugins and themes by Git commit or archive digest. Load archives from HTTPS, OCI or S3-compatible storage.
- Apply database migrations and Redmine settings through ordered hooks. Configure SMTP, LDAPS and Keycloak OIDC using existing Secrets.
- Run scheduled IMAP and repository tasks, PostgreSQL backups and isolated restores.
- Configure an Ingress or HTTPRoute, shared attachments, horizontal scaling, disruption budgets and a Prometheus login probe.

Review the deployment guide before upgrading. Database changes survive rollback. The chart requires an external database and a Secret before the first installation.

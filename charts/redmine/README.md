# Redmine Helm chart

Deploy Redmine 7.0.4 with the Docker Official Image. Use an existing database, Secret and persistent volume. The chart has no subcharts. The default installation runs one web replica on a ClusterIP service.

**Upgrading from 1.x** requires a maintenance window. Back up the database and attachments together, verify plugins with Redmine 7 and stop writers before the migration hook. Follow the [upgrade checklist](https://github.com/glebrodionov94/redmine-helm/blob/v2.0.0/docs/operations.md#upgrading-to-redmine-7).

## Install

Create an empty PostgreSQL database owned by the application user, and a Secret named `redmine-credentials` with these keys in namespace `redmine`.

| Key | Purpose |
| --- | --- |
| `database-password` | Password for the Redmine database user |
| `secret-key-base` | Stable, high-entropy Rails session key shared by all replicas |
| `admin-password` | Initial administrator password, at least 16 characters |

```bash
helm repo add redmine https://raw.githubusercontent.com/glebrodionov94/redmine-helm/gh-pages
helm repo update redmine
helm upgrade --install redmine redmine/redmine --version 2.0.0 \
  --namespace redmine --wait --timeout 30m \
  --set database.host=postgres.database.svc.cluster.local \
  --set secrets.existingSecret=redmine-credentials
helm test redmine -n redmine
kubectl -n redmine port-forward service/redmine-redmine 8080:80
```

Sign in at http://localhost:8080 with the initial admin password. The bootstrap hook changes the factory password once. It leaves an existing custom password alone.

## Configuration map

| Values | Behavior |
| --- | --- |
| `image.repository`, `image.tag`, `image.digest` | Docker Official Image by default. A digest takes precedence. Keep the matching version in the tag for compatibility checks. |
| `database` | `postgresql`, `mysql` or `sqlserver`. Port 0 selects the engine default. Use `sslMode: verify-full` for PostgreSQL with a trusted CA. |
| `configuration`, `smtp` | Supply one external configuration.yml or managed SMTP with mandatory STARTTLS. Use `configuration.revision` for a rollout after external changes. |
| `extensions.plugins`, `extensions.themes` | HTTPS Git commits or .tar.gz/.zip archives pinned by SHA256 from HTTPS, S3 or an OCI registry. |
| `gems.extra`, `gems.mirror`, `gems.lockConfigMap` | Exact Gem versions, Bundler mirror and optional compatible Gemfile.lock. |
| `database.migrations`, `bootstrap` | Ordered pre-install and pre-upgrade hooks. Settings use native Redmine keys and strings for scalar values. |
| `ldap`, `oidc` | LDAPS with certificate verification and optional Keycloak login through pinned redmine_oidc. |
| `persistence` | A 10 GiB RWO claim by default. Use RWX for multiple replicas, backup or IMAP. A managed claim has Helm's keep policy. |
| `ingress`, `gatewayAPI` | External routing, both disabled initially. HTTPRoute requires Gateway API v1. |
| `networkPolicy` | Optional ingress. Empty peer lists allow the local namespace. Explicitly allow a Helm test through custom peers with `allowHelmTest`. |
| `networkPolicy.egress` | Independent opt-in web pod allowlist. Include DNS and the database, plus every external dependency. |
| `serviceAccountName` | An optional pre-existing account used by every role. Token automount is disabled. |
| `resources`, `helperResources` | Redmine processes share one budget. Separate budgets cover configuration, extensions, transfers, PostgreSQL, metrics and the HTTP test. |
| `strategy`, `rollout` | Auto selects Recreate on single-writer persistent storage. Web pods drain for 5 seconds within a 60-second termination grace period. |
| `spreadAcrossNodes`, `topologySpreadConstraints` | Soft hostname spread using the release selector or custom placement rules. Choose one. |
| `tests.enabled` | Render a Helm test pod. It checks /login on the HTTP Service without mounting application credentials. |
| `autoscaling`, `podDisruptionBudget` | Optional CPU scaling and disruption budget. Use a metrics provider and RWX. |
| `monitoring` | Probe /login and export availability and latency on port 9394. ServiceMonitor needs the Prometheus Operator CRD. |
| `maintenance.imap`, `maintenance.scm` | Scheduled ticket ingestion and changeset sync. |
| `backup`, `restore` | PostgreSQL logical dump and files to S3, or one recovery Job in a fresh release. |
| `helpers` | Override the optional helper images for private mirrors. |

## Example

```yaml
bootstrap:
  settings:
    app_title: Engineering
    default_language: ru
    login_required: "1"
    self_registration: "0"
extensions:
  plugins:
    - name: redmine_oidc
      type: git
      url: https://github.com/enricohuang/redmine_oidc.git
      ref: 3d3eaaf6c17cd37b861306938fe33baabdd7b690
      redmine: "=7.0.4"
```

This example installs the plugin only. When using the managed OIDC preset, remove the manual item to avoid a duplicate.

Back up the database and attachments before any upgrade. Helm rollback leaves schema changes in place. See the [operations guide](https://github.com/glebrodionov94/redmine-helm/blob/main/docs/operations.md) and [examples](https://github.com/glebrodionov94/redmine-helm/tree/main/examples).

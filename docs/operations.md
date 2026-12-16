# Operating Redmine

## Prerequisites and secrets

Precreate the database, user, Secret, optional ConfigMaps and image pull credentials before installation. External Secrets synced from Vault work as ordinary existing Secrets. For Argo CD, provision them in a separate prerequisite application and wait for them to become ready before hooks run. A Secret created alongside this release in the normal Sync phase will arrive too late for PreSync hooks. Pin a reviewed Git tag for Argo CD. Install ServiceMonitor and Gateway API CRDs only when using those options.

| Value | Expected Secret keys |
| --- | --- |
| secrets.existingSecret | database-password, secret-key-base, admin-password |
| ldap.existingSecret | bindDN, password |
| oidc.existingSecret | client-secret |
| smtp.existingSecret, maintenance.imap.existingSecret | username, password |
| bootstrap.pluginSettingsSecret | plugins.json containing a map keyed by plugin ID |
| backup.existingSecret or S3 extension secret | AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY and optional AWS_SESSION_TOKEN |
| restore.targetSecret | database-password |

The admin key is needed only for a bootstrap hook with initializeAdmin enabled. For an already secured system this initialization can be disabled. Never expose a new instance before changing the default password. Keep the Rails key stable. After rotating credentials or changing referenced ConfigMaps, increment `configuration.revision` and upgrade. This restarts the web pods and reruns the hooks. Keep DB and SMTP credentials out of Helm values.

The app container keeps the image entrypoint and default server command. The preparation step provides database.yml with a fixed adapter and an ERB reference to a Secret-backed environment variable. This avoids SQLite fallback and quoting problems. For private certificates supply a ConfigMap with key `ca.crt` via `configuration.customCAConfigMap`. For the backup AWS CLI client include all required CA roots in that file. Managed SMTP uses STARTTLS and peer verification. For a custom configuration supply a ConfigMap or Secret containing configuration.yml and disable managed SMTP. Treat configuration files as trusted, since Redmine evaluates ERB.

## Plugins, themes and gems

Use complete commit IDs or lowercase SHA256 values. A theme must include stylesheets/application.css. A plugin must include init.rb and its directory name must match the plugin ID. HTTPS archives may have one wrapper directory. Symlinks, devices and traversal paths are rejected. The following entries illustrate the shape of the values. Replace the sample digests with real checksums.

```yaml
extensions:
  s3: {endpoint: https://rgw.example.org, region: us-east-1}
  plugins:
    - name: private_plugin
      type: git
      url: https://git.example.org/redmine/private_plugin.git
      ref: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      existingSecret: git-readonly
      redmine: "=7.0.4"
    - name: license_plugin
      type: s3
      url: s3://plugins/license_plugin.zip
      existingSecret: extensions-readonly
      sha256: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  themes:
    - name: internal
      type: oci
      url: oci://ghcr.io/example/themes
      sha256: "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
      existingSecret: registry-readonly
    - name: blue
      type: archive
      url: https://repo.example.org/themes/blue.tar.gz
      sha256: "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"
bootstrap:
  settings: {ui_theme: blue}
```

- Git uses HTTPS and a Secret containing username and password or a read-only token as password. Git submodules and SSH URLs are unsupported. For private HTTPS archives use a Secret with key token for a Bearer header.
- OCI fetches a single **archive blob**. Use the layer digest of the zip or tar.gz without the sha256 prefix. For private registries use a dockerconfigjson Secret. S3 credentials must be scoped to the source object prefix.
- The optional redmine range checks declared version compatibility. It cannot establish runtime compatibility. Test upgrades with a database copy. A digest override must correspond to the image tag.
- Each pod downloads the configured files. The helper uses full Python with Git and writes only to emptyDir. A configured group replaces the image's corresponding plugins or themes directory. There is no shared mutable plugin PVC.
- `gems.extra` accepts exact versions such as `[{name: example, version: "1.2.3"}]`. The official entrypoint runs Bundler in each container. For a frozen install supply a complete matching Gemfile.lock ConfigMap. Use an internal mirror for source downloads. Native dependencies may require an image derived from the official one. In offline clusters, mirror every helper image too.
- To disable a plugin, remove its configuration and source together. This keeps its data. Run any intentional down migration with the old code present and a tested backup before removing that code.

## Identity and settings

Redmine settings use native keys and string scalars. Mode reconcile applies each declared setting on install and upgrade. Mode bootstrap skips persisted settings and existing LDAP sources. Mode disabled skips the entire settings Job. Settings absent from the values are left unchanged. The managed OIDC profile controls its listed settings. LDAPS binds with certificate validation. Users need an email attribute when creating Redmine accounts through LDAP.

For Keycloak use a confidential client with the authorization code flow. Register exactly `https://redmine.example.org/oidc/callback` for the real host, set the realm's HTTPS issuer and configure the proxy to forward the correct host and scheme. The pinned [redmine_oidc plugin](https://github.com/enricohuang/redmine_oidc/tree/3d3eaaf6c17cd37b861306938fe33baabdd7b690) obtains credentials from settings stored in the database. Existing users should sign in locally and link their account from My Account. Matching by email and automatic registration are disabled. Keep a working administrator login. To decommission LDAP or SSO, remove stored configuration deliberately after confirming recovery access.

## Availability and operations

Set replicaCount or HPA above one only after verifying RWX, session secrets and plugin compatibility. The chart checks the declared access mode, so verify actual existing claims. A single replica with minAvailable set to one can block voluntary drains. Use spreadAcrossNodes to select the web replicas of the current release automatically. For a custom zone or rack policy, disable it and supply topologySpreadConstraints. Set networkPolicy.from and metricsFrom to the actual ingress and monitoring peers. When using custom HTTP peers, explicitly permit the local test pod with networkPolicy.allowHelmTest if appropriate. This adds a label-based peer on port 3000 only. Namespace users able to label pods can match it.

Outbound filtering is independent of ingress. The optional [egress overlay](../examples/egress.yaml) assumes CoreDNS pods in kube-system and PostgreSQL pods in database. Adapt it to the real CNI, Service routing and DNS configuration. NodeLocal DNS or an external database may need different rules. Include required Git, archive, registry, gem mirror, SMTP, directory and OIDC destinations before enabling filtering. The policy covers web pods including init containers. Protect Jobs, CronJobs and the test pod with separate namespace policies. The CNI must implement NetworkPolicy.

The metrics sidecar exposes `redmine_http_up` and `redmine_http_duration_seconds` on port 9394 for the local login endpoint. These measure HTTP availability and elapsed time to headers. Add database and application instrumentation separately for deeper monitoring. Use IMAP only with a dedicated mailbox and a configured Redmine project. SCM tasks need repositories already accessible inside each pod. Schedules use UTC.

## Upgrading to Redmine 7

Chart 2.0.0 changes the default application from 6.1.7 to 7.0.4. The official trixie image now uses Ruby 4.0, and Redmine 7 uses Rails 8.1. Keep the existing Secret, session key, release name, namespace and attachment claim. Follow the [Redmine upgrade guide](https://www.redmine.org/projects/redmine/wiki/RedmineUpgrade) and verify your database version against the [requirements](https://www.redmine.org/projects/redmine/wiki/RedmineInstall).

The chart checks a fresh PostgreSQL installation and the upgrade from chart 1.1.0 with the pinned OIDC plugin. The plugin author lists Redmine 5 and 6. CI checks the login button, settings and a stored identity link on 7.0.4. Verify the complete sign-in and callback flow against your own provider before opening traffic. Keep a working local administrator account.

1. Rehearse in isolation with copies of both the database and attachments. Check every plugin, theme, extra gem and custom configuration. Regenerate any external Gemfile.lock for the target image. Keep the old image, previous chart revision and user values available for recovery.
2. Start with your user overrides and the new defaults. Remove the old image tag or select 7.0.4-trixie. Replace any image digest with the matching 7.0.4 digest or clear it. A digest takes precedence. Remove any copied OIDC version range limited to 6.1 after testing the new version. Avoid `--reuse-values`.
3. If coming from chart 1.0.0, review the [1.1.0 release changes](https://github.com/glebrodionov94/redmine-helm/releases/tag/v1.1.0) for resource budgets, annotation types and AWS Secret keys.
4. Render the intended release and review the diff. Substitute the current release, namespace and overrides. Check schema and plugin compatibility before the upgrade. A diff exit code of 1 means differences were found.

```bash
helm repo update redmine
helm template redmine redmine/redmine --version 2.0.0 -n redmine \
  -f values.yaml --is-upgrade --no-hooks | kubectl -n redmine diff -f -
helm upgrade redmine redmine/redmine --version 2.0.0 -n redmine \
  -f values.yaml --dry-run=server
```

After reviewing the changes, pause GitOps and autoscaling, stop web writers, suspend scheduled tasks and wait for active jobs to finish. Take and verify a coordinated database and attachment backup. **Recreate alone cannot stop old writers before the pre-upgrade hook.** Run the upgrade in the maintenance window, then check login, projects, attachments and plugins before restoring traffic and schedules.

```bash
helm upgrade redmine redmine/redmine --version 2.0.0 -n redmine \
  -f values.yaml --wait --timeout 30m
helm test redmine -n redmine
```

Only changes to the pod template trigger a web rollout. Increment configuration.revision when rotating external data. If recovery is required after migration, keep writers stopped. Restore the pre-upgrade database and attachments together into isolated targets and validate with the previous chart, image, plugins and values before cutover. Helm rollback alone cannot undo schema or data changes.

## Database migrations and recovery

Helm and Flux run pre-install and pre-upgrade hooks in weight order. Argo CD maps Helm hooks to sync phases. Verify hook execution on your controller and avoid selective sync for schema changes. The jobs use the same extension spec as the application and do not mount the live files volume. Plugins with migrations that require files need separate migration planning. Disable automatic chart Jobs only when migration and bootstrap are handled externally.

An upgrade hook runs **before** Deployment changes. Recreate does not stop existing writers before a hook. Pause reconciliation, suspend background tasks, disable the HPA and stop web writers before an incompatible change. Make a backup, verify a rehearsal, upgrade, test, then resume traffic. A Helm rollback does not revert SQL.

For the built-in PostgreSQL backup use a server-compatible pg_dump version, size the emptyDir and node disk for both archives, and provide RWX. The job takes a logical DB dump followed by a files archive. Live writes can make them inconsistent. For a coordinated recovery point, quiesce writers and trigger one backup manually. With the default release name, run

```bash
kubectl -n redmine create job --from=cronjob/redmine-redmine-backup "snapshot-$(date +%s)"
```

The job uploads database.dump, files.tar.gz and finally SHA256SUMS at `s3://BUCKET/PREFIX/YYYYMMDDTHHMMSSZ/`. A missing completion manifest indicates an incomplete snapshot. Configure bucket retention and encryption outside the chart. The job does not delete old backups. Store the chart values, image digests, plugin versions, stable Rails key and external configuration separately. MySQL and SQL Server require their own backup tools.

Restore into a **fresh release**, dedicated recovery database, restricted user and empty PVC with the same Redmine version. Prefer a separate namespace and a read-only snapshot identity. Set target fields in examples/restore.yaml and supply the actual snapshot timestamp.

```bash
helm install recovery-01 ./charts/redmine -n recovery \
  -f examples/restore.yaml \
  --set-string restore.snapshot=20261201T023000Z \
  --set-string restore.confirmation=RESTORE_TO_EMPTY_TARGET \
  --wait --wait-for-jobs --timeout 125m
```

This renders only a Job. It checks hashes, refuses existing files or application relations and restores the database in a single transaction. An interruption can leave files in the recovery PVC. Use new empty targets for a retry. Validate projects, login and sample attachments with an isolated Redmine release before planning any cutover.

# Redmine Helm

[![Verify Redmine](https://github.com/glebrodionov94/redmine-helm/actions/workflows/ci.yaml/badge.svg)](https://github.com/glebrodionov94/redmine-helm/actions/workflows/ci.yaml)

Deploy Redmine with the [Docker Official Image](https://github.com/docker-library/redmine), versioned plugins, separate migration and settings Jobs, and a persistent attachments volume. Designed for Helm, Argo CD and Flux.

**Chart 2.0.0** targets Redmine **7.0.4-trixie**. PostgreSQL is the integration test target. MySQL and SQL Server have manifest tests. The built-in backup workflow uses PostgreSQL.

[Values](charts/redmine/values.yaml) · [Chart guide](charts/redmine/README.md) · [Operations](docs/operations.md) · [Release guide](docs/publishing.md) · [Changelog](CHANGELOG.md)

## First installation

Use Kubernetes 1.27 or newer with a default StorageClass and Helm 3. Create a database and an application user with migration rights. Supply an existing Secret from your secret manager. For a test installation, run the following in Bash with kubectl and OpenSSL.

```bash
kubectl create namespace redmine
read -rsp 'Database password > ' DB_PASSWORD
echo
read -rsp 'New administrator password (16+ characters) > ' ADMIN_PASSWORD
echo
kubectl -n redmine create secret generic redmine-credentials \
  --from-file=database-password=<(printf %s "$DB_PASSWORD") \
  --from-file=admin-password=<(printf %s "$ADMIN_PASSWORD") \
  --from-file=secret-key-base=<(openssl rand -hex 64 | tr -d '\n')
unset DB_PASSWORD ADMIN_PASSWORD
```

Set the database host, username and database name in a copy of [minimal.yaml](examples/minimal.yaml). The defaults are user `redmine`, database `redmine`, port 5432. For a source checkout, use `./charts/redmine` in place of the repository reference.

```bash
helm repo add redmine https://raw.githubusercontent.com/glebrodionov94/redmine-helm/gh-pages
helm repo update redmine
helm upgrade --install redmine redmine/redmine --version 2.0.0 \
  --namespace redmine --values minimal.yaml --wait --timeout 30m
helm test redmine -n redmine
kubectl -n redmine port-forward service/redmine-redmine 8080:80
```

Open [localhost:8080](http://localhost:8080) and sign in as `admin`. The initial password is applied only if the factory credentials still work.

## Choose a configuration

| File | What to customize |
| --- | --- |
| [Development](examples/development.yaml) | Disposable database target and ephemeral attachments |
| [Egress](examples/egress.yaml) | Optional DNS and PostgreSQL rules for the minimal profile |
| [Minimal](examples/minimal.yaml) | Database host and Secret |
| [Production example](examples/production.yaml) | Shared CephFS storage, PostgreSQL CA, Traefik, TLS, HPA, disruption budget, NetworkPolicy and Rancher monitoring |
| [HTTPRoute](examples/gateway.yaml) | Gateway and HTTPS listener, as an overlay |
| [Keycloak](examples/keycloak.yaml) | Realm issuer, confidential client and Secret |
| [LDAP, email and S3](examples/integrations.yaml) | Directory, IMAP project, SMTP, SCM and Ceph RGW |
| [Recovery](examples/restore.yaml) | New database and empty PVC for an isolated rehearsal |
| [Argo CD](examples/argocd.yaml) · [Flux](examples/flux.yaml) | Git tag or published chart version |

For example, layer the Keycloak configuration onto the production example after replacing the example domains, providing the Secrets, installing the necessary CRDs and confirming RWX support.

```bash
helm template redmine ./charts/redmine -n redmine \
  -f examples/production.yaml -f examples/keycloak.yaml
```

## Upgrade model

**Upgrading from chart 1.x changes the Redmine major version.** Rehearse on a copy of the database and attachments. Check plugins and stop old writers before running Helm. The migration hook runs before the Deployment changes. See the [Redmine 7 upgrade checklist](docs/operations.md#upgrading-to-redmine-7).

1. Helm runs schema migrations in a pre-install or pre-upgrade Job.
2. A second Job applies selected settings, credentials and directory configuration.
3. The web Deployment starts with automatic migrations disabled. Maintenance jobs use the same Redmine runtime and plugins.
4. Plugin source and themes are rebuilt per pod. Only attachments and the external database hold application state.

Read the [upgrade and recovery instructions](docs/operations.md) before changing schema or plugins. The release workflow checks a real install and upgrade in a disposable cluster before creating the GitHub release, Helm index and OCI package.

## License

The chart is distributed under [Apache-2.0](LICENSE). Redmine and third-party extensions retain their own licenses. This project is independent of Redmine and the Docker Official Images team.

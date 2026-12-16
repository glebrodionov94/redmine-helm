#!/usr/bin/env bash
# Run only against an ephemeral Kind cluster.
set -euo pipefail
[[ "$(kubectl config current-context)" == kind-* ]] || exit 2
ns="redmine-ci-$RANDOM"
kubectl create namespace "$ns"
k() { kubectl -n "$ns" "$@"; }
diagnose() {
  k get pods,jobs,pvc || true
  k get events --sort-by=.lastTimestamp | tail -25 || true
  for pod in $(k get pods -l app.kubernetes.io/instance=ci -o name); do
    k logs "$pod" --all-containers --tail=80 || true
  done
}
trap diagnose ERR
k create secret generic creds --from-literal=database-password="$(openssl rand -hex 18)" \
  --from-literal=admin-password="$(openssl rand -hex 18)" --from-literal=secret-key-base="$(openssl rand -hex 64)"
k apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata: {name: pg}
spec:
  selector: {matchLabels: {app: pg}}
  template:
    metadata: {labels: {app: pg}}
    spec:
      containers:
        - name: postgres
          image: postgres:17-trixie
          env:
            - {name: POSTGRES_USER, value: redmine}
            - name: POSTGRES_PASSWORD
              valueFrom: {secretKeyRef: {name: creds, key: database-password}}
          readinessProbe:
            exec: {command: [pg_isready, -h, "127.0.0.1", -U, redmine]}
            periodSeconds: 3
YAML
k expose deployment pg --port=5432
k rollout status deployment/pg --timeout=3m
# Enforce restricted admission on all subsequently created Redmine pods.
kubectl label namespace "$ns" pod-security.kubernetes.io/enforce=restricted
k create serviceaccount redmine-ci
helm template preview charts/redmine -n "$ns" -f examples/minimal.yaml \
  --set monitoring.enabled=true,networkPolicy.enabled=true | k apply --dry-run=server -f -
helm install preview charts/redmine -n "$ns" -f examples/minimal.yaml --dry-run=server >/dev/null

# Use a dedicated fresh database and install the new package independently.
k exec deploy/pg -- createdb -U redmine redmine_fresh
mkdir -p dist
helm package charts/redmine -d dist
version=$(awk '/^version: /{print $2}' charts/redmine/Chart.yaml)
package="dist/redmine-$version.tgz"
helm install fresh "$package" -n "$ns" --wait --timeout 12m \
  --set database.host=pg,database.name=redmine_fresh,secrets.existingSecret=creds \
  --set networkPolicy.enabled=true,serviceAccountName=redmine-ci,service.port=8090
helm test fresh -n "$ns" --timeout 3m
helm uninstall fresh -n "$ns" --wait
k get pvc fresh-redmine

# Exercise an upgrade across releases using the immutable 1.0.0 artifact.
curl --connect-timeout 10 --max-time 60 --retry 4 --retry-all-errors -fsSL \
  https://raw.githubusercontent.com/glebrodionov94/redmine-helm/gh-pages/redmine-1.0.0.tgz -o dist/baseline.tgz
echo 'cb352e4281a9139b8c6e20f34e344f78132480fabc00bc2818ebaee848a07fff  dist/baseline.tgz' | sha256sum -c -
deploy() {
  local chart=$1
  shift
  helm upgrade --install ci "$chart" -n "$ns" --wait --timeout 12m \
    --set database.host=pg,secrets.existingSecret=creds,monitoring.enabled=true \
    --set-string bootstrap.settings.app_title=RedmineCI "$@"
  k rollout status deploy/ci-redmine --timeout=3m
  k exec deploy/ci-redmine -c redmine -- ruby -rnet/http -e \
    'abort unless Net::HTTP.get(URI("http://127.0.0.1:9394/metrics")).include?("redmine_http_up 1")'
  k exec deploy/pg -- psql -U redmine -Atc "select value from settings where name='app_title'" | grep -Fx RedmineCI
}
deploy dist/baseline.tgz
claim_uid=$(k get pvc ci-redmine -o jsonpath="{.metadata.uid}")
k exec deploy/ci-redmine -c redmine -- sh -ec 'echo ok > files/ci-check'
k create secret generic redmine-keycloak --from-literal=client-secret="$(openssl rand -hex 18)"
deploy "$package" -f examples/keycloak.yaml
helm test ci -n "$ns" --timeout 3m
test "$claim_uid" = "$(k get pvc ci-redmine -o jsonpath='{.metadata.uid}')"
k exec deploy/ci-redmine -c redmine -- sh -ec 'test -f plugins/redmine_oidc/init.rb && grep -Fx ok files/ci-check'
k exec deploy/pg -- psql -U redmine -Atc "select count(*) from settings where name='plugin_redmine_oidc'" | grep -Fx 1
bash tests/rehearse.sh "$ns"
helm uninstall ci -n "$ns"
k get pvc ci-redmine
kubectl delete namespace "$ns" --wait=false

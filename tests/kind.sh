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
deploy() {
  helm upgrade --install ci charts/redmine -n "$ns" --wait --timeout 12m \
    --set database.host=pg,secrets.existingSecret=creds,monitoring.enabled=true \
    --set-string bootstrap.settings.app_title=RedmineCI "$@"
  k rollout status deploy/ci-redmine --timeout=3m
  k exec deploy/ci-redmine -c redmine -- ruby -rnet/http -e \
    'abort unless Net::HTTP.get(URI("http://127.0.0.1:9394/metrics")).include?("redmine_http_up 1")'
  k exec deploy/pg -- psql -U redmine -Atc "select value from settings where name='app_title'" | grep -Fx RedmineCI
}
deploy
k exec deploy/ci-redmine -c redmine -- sh -ec 'echo ok > files/ci-check'
k create secret generic redmine-keycloak --from-literal=client-secret="$(openssl rand -hex 18)"
deploy -f examples/keycloak.yaml
k exec deploy/ci-redmine -c redmine -- sh -ec 'test -f plugins/redmine_oidc/init.rb && grep -Fx ok files/ci-check'
k exec deploy/pg -- psql -U redmine -Atc "select count(*) from settings where name='plugin_redmine_oidc'" | grep -Fx 1
bash tests/rehearse.sh "$ns"
helm uninstall ci -n "$ns"
k get pvc ci-redmine
kubectl delete namespace "$ns" --wait=false

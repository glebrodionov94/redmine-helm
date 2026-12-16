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
  for pod in $(k get pods -l app.kubernetes.io/name=redmine -o name); do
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
k exec deploy/fresh-redmine -c redmine -- printenv REDMINE_VERSION | grep -Fx 7.0.4
helm test fresh -n "$ns" --timeout 3m
helm uninstall fresh -n "$ns" --wait
k get pvc fresh-redmine

# Exercise an upgrade across releases using the immutable 1.1.0 artifact.
curl --connect-timeout 10 --max-time 60 --retry 4 --retry-all-errors -fsSL \
  https://raw.githubusercontent.com/glebrodionov94/redmine-helm/gh-pages/redmine-1.1.0.tgz -o dist/baseline.tgz
echo '40564293dc62de747be9f9b4732fa9c90ab55417b07db4c99946caaeae39d722  dist/baseline.tgz' | sha256sum -c -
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
k create secret generic redmine-keycloak --from-literal=client-secret="$(openssl rand -hex 18)"
deploy dist/baseline.tgz -f examples/keycloak.yaml
k exec deploy/ci-redmine -c redmine -- printenv REDMINE_VERSION | grep -Fx 6.1.7
# Persist a synthetic identity for a locked test user in the disposable DB.
k exec deploy/ci-redmine -c redmine -- bundle exec rails runner '
  user = User.new(login: "upgrade-test", firstname: "Test", lastname: "Upgrade")
  user.status = User::STATUS_LOCKED
  user.mail = "upgrade@example.invalid"
  user.save!
  OidcUserLink.create!(user: user, issuer: "https://id.example.invalid", uid: "ci-upgrade")
'
claim_uid=$(k get pvc ci-redmine -o jsonpath="{.metadata.uid}")
k exec deploy/ci-redmine -c redmine -- sh -ec 'echo ok > files/ci-check'
# Quiesce the old application before its replacement runs migration hooks.
k scale deployment ci-redmine --replicas=0
k wait --for=delete pod -l app.kubernetes.io/instance=ci,app.kubernetes.io/component=web --timeout=2m
deploy "$package" -f examples/keycloak.yaml
k exec deploy/ci-redmine -c redmine -- printenv REDMINE_VERSION | grep -Fx 7.0.4
k exec deploy/ci-redmine -c redmine -- ruby -rnet/http -e '
  response = Net::HTTP.get_response(URI("http://127.0.0.1:3000/login"))
  abort "Missing OIDC login link" unless response.code == "200" &&
    response.body.include?("/oidc/authorize") && response.body.include?("Sign in with Keycloak")
  puts "Redmine 7 OIDC login link present"
'
k exec deploy/pg -- psql -U redmine -Atc "SELECT u.login FROM users u JOIN oidc_user_links l ON l.user_id=u.id WHERE l.uid='ci-upgrade' AND l.issuer='https://id.example.invalid'" | grep -Fx upgrade-test
helm test ci -n "$ns" --timeout 3m
test "$claim_uid" = "$(k get pvc ci-redmine -o jsonpath='{.metadata.uid}')"
k exec deploy/ci-redmine -c redmine -- sh -ec 'test -f plugins/redmine_oidc/init.rb && grep -Fx ok files/ci-check'
k exec deploy/pg -- psql -U redmine -Atc "select count(*) from settings where name='plugin_redmine_oidc'" | grep -Fx 1
bash tests/rehearse.sh "$ns"
helm uninstall ci -n "$ns"
k get pvc ci-redmine
kubectl delete namespace "$ns" --wait=false

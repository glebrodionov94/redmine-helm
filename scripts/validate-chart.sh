#!/usr/bin/env bash
# Validate and package the chart with its required external inputs, without a cluster.
set -euo pipefail
cd "$(dirname "$0")/.."
chart=charts/redmine
version=$(awk '/^version: /{print $2}' "$chart/Chart.yaml")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
for file in Chart.yaml values.yaml values.schema.json templates/_helpers.tpl templates/NOTES.txt templates/tests/http.yaml; do
  test -s "$chart/$file"
done
for profile in development minimal production; do
  helm lint --strict "$chart" -f "examples/$profile.yaml"
done
helm lint --strict "$chart" -f examples/production.yaml -f examples/keycloak.yaml -f examples/integrations.yaml
python3 tests/render.py
helm package "$chart" -d dist
package="dist/redmine-$version.tgz"
helm show values "$package" >/dev/null
helm template ci "$package" -f examples/minimal.yaml >/dev/null
python3 - "$package" <<'PY'
import sys
import tarfile
from pathlib import Path
with tarfile.open(sys.argv[1]) as archive:
    paths = {Path(p) for p in archive.getnames()}
    assert Path('redmine/templates/tests/http.yaml') in paths
    assert not any('__pycache__' in p.parts or p.suffix in ('.pyc', '.key', '.pem') or
                   p.name.startswith('.env') or p.name.endswith(('.local.yaml','.local.yml')) for p in paths)
PY

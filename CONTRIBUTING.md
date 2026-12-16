# Contributing

Run the following checks from the repository root with Python 3.11+, PyYAML, jsonschema, Ruby, git, Helm 3 and kubectl.

```bash
python3 -m unittest discover -s tests -v
for script in charts/redmine/files/*.rb; do ruby -c "$script"; done
helm lint --strict charts/redmine -f examples/minimal.yaml
python3 tests/render.py
```

Use a disposable Kind cluster with a default StorageClass for `bash tests/kind.sh`. The test deploys PostgreSQL, installs Redmine, adds an OIDC plugin on upgrade and checks settings, an attachment, the metrics endpoint and PVC retention. The cluster helper assumes a disposable GitHub runner.

Update the values schema, documentation and tests with any value change. Chart content is immutable after publication. Increment the chart version for the next release and document it in CHANGELOG.md. A push to main with a new chart version publishes only after CI passes. A manual run on main can repair an interrupted publication using the existing release package.

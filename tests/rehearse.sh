#!/usr/bin/env bash
# Run only in the integration namespace with a disposable Postgres container.
set -euo pipefail
ns=$1
[[ "$ns" == redmine-ci-* && "$(kubectl config current-context)" == kind-* ]]
pg() { kubectl -n "$ns" exec -i deploy/pg -- "$@"; }
pg sh -ec 'mkdir -p /stage /files; echo rehearsal > /files/example; createdb -U redmine redmine_restore'
pg env PGUSER=redmine PGDATABASE=redmine sh -e <charts/redmine/files/dump.sh
pg sh -ec 'mv /files /original; mkdir /files'
pg env PGUSER=redmine PGDATABASE=redmine_restore sh -e <charts/redmine/files/restore.sh
pg psql -U redmine -d redmine_restore -Atc "select value from settings where name='app_title'" | grep -Fx RedmineCI
pg sh -ec 'grep -Fx rehearsal /files/example'

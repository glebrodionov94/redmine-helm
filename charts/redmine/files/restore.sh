set -eu
cd /stage
sha256sum database.dump files.tar.gz > measured
test "$(cat measured)" = "$(cat SHA256SUMS)" || { echo "Recovery checksum mismatch" >&2; exit 1; }
test -z "$(ls -A /files)" || { echo "Recovery PVC must be empty" >&2; exit 1; }
test "$(psql -XAt -v ON_ERROR_STOP=1 -c "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname !~ '^pg_' AND n.nspname <> 'information_schema' AND c.relkind IN ('r','p','v','m','S','f')")" = 0 || { echo "Target database must be empty" >&2; exit 1; }
pg_restore --list database.dump >/dev/null
tar -tzf files.tar.gz >/dev/null
tar --no-same-owner --no-same-permissions -xzf files.tar.gz -C /files
pg_restore --single-transaction --exit-on-error --no-owner --no-acl --dbname="$PGDATABASE" database.dump
echo "Recovery complete. Validate the isolated database and attachments before cutover."

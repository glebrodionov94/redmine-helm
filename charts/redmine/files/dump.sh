set -eu
umask 077
cd /stage
pg_dump --format=custom --no-owner --no-acl --file=database.dump
pg_restore --list database.dump >/dev/null
tar -C /files -czf files.tar.gz .
sha256sum database.dump files.tar.gz > SHA256SUMS
date -u +%Y%m%dT%H%M%SZ > snapshot

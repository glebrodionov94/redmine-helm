set -eu
cd /stage
for file in SHA256SUMS database.dump files.tar.gz; do
  aws s3 cp "$S3_ROOT/$SNAPSHOT/$file" "$file" --only-show-errors
done

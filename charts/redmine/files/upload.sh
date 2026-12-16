set -eu
cd /stage
destination="$S3_ROOT/$(cat snapshot)"
for file in database.dump files.tar.gz SHA256SUMS; do
  aws s3 cp "$file" "$destination/$file" --only-show-errors
done
echo "Uploaded snapshot $destination"

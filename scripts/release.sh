#!/usr/bin/env bash
# Called only by the release workflow on a verified push to main.
set -euo pipefail
version=$(awk '/^version: /{print $2}' charts/redmine/Chart.yaml)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
tag="v$version"
package="redmine-$version.tgz"
mkdir -p packages
if gh release view "$tag" >/dev/null 2>&1; then
  base=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/$tag" --jq .object.sha)
  git diff --exit-code "$base" HEAD -- charts/redmine || { echo "Bump Chart.yaml before changing a published chart"; exit 1; }
  gh release download "$tag" -p "$package" -D packages
else
  helm package charts/redmine -d packages
  (cd packages && sha256sum "$package" > SHA256SUMS)
  awk 'NR > 1 && /^# Redmine Helm / {exit} {print}' CHANGELOG.md > packages/notes.md
  gh release create "$tag" --target "$GITHUB_SHA" --title "Redmine Helm $version" \
    --notes-file packages/notes.md "packages/$package" packages/SHA256SUMS
fi
echo "package=packages/$package" >> "$GITHUB_OUTPUT"
echo "version=$version" >> "$GITHUB_OUTPUT"
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
if git ls-remote --exit-code --heads origin gh-pages >/dev/null; then
  git fetch origin gh-pages
  git worktree add --detach site FETCH_HEAD
else
  git worktree add --detach site HEAD
  git -C site switch --orphan gh-pages
fi
cp "packages/$package" site/
helm repo index site
# Keep the release asset as a second URL for the identical package.
sed -i -E "s|^( +)- (redmine-([0-9]+\\.[0-9]+\\.[0-9]+)\\.tgz)$|\\1- \\2\\n\\1- https://github.com/$GITHUB_REPOSITORY/releases/download/v\\3/\\2|" site/index.yaml
touch site/.nojekyll
if [[ -n "${ARTIFACTHUB_REPOSITORY_ID:-}" ]]; then
  [[ "$ARTIFACTHUB_REPOSITORY_ID" =~ ^[a-fA-F0-9-]{36}$ ]]
  printf 'repositoryID: "%s"\n' "$ARTIFACTHUB_REPOSITORY_ID" >site/artifacthub-repo.yml
elif [[ "$GITHUB_REPOSITORY" == "glebrodionov94/redmine-helm" ]]; then
  cp artifacthub-repo.yml site/artifacthub-repo.yml
fi
printf '<h1>Redmine Helm</h1><p><a href="index.yaml">Helm index</a> · <a href="https://github.com/%s">Installation guide</a></p>\n' "$GITHUB_REPOSITORY" >site/index.html
git -C site add -f -- .nojekyll index.* redmine-*.tgz
if test -f site/artifacthub-repo.yml; then git -C site add artifacthub-repo.yml; fi
if ! git -C site diff --cached --quiet; then
  git -C site commit -m "Index Redmine $version"
  git -C site push origin HEAD:refs/heads/gh-pages
fi
# Git worktrees contain a .git pointer. Publish a clean directory only.
mkdir public
cp site/{*.tgz,index.yaml,index.html,.nojekyll} public/
if test -f site/artifacthub-repo.yml; then cp site/artifacthub-repo.yml public/; fi

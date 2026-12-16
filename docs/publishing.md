# Publishing

The pipeline runs lint, template assertions, kubeconform for built-in resources and a Kind installation and upgrade. After successful verification on main, GitHub Actions creates a GitHub Release, pushes the same chart to GHCR and maintains a public Helm index on the gh-pages branch. Changes to charts/redmine require a new version after the first release. Review all changes to workflows before merging. Only trusted maintainers should have push access to main.

- Public Helm URL is https://raw.githubusercontent.com/glebrodionov94/redmine-helm/gh-pages
- GitHub Pages URL is https://glebrodionov94.github.io/redmine-helm when the Actions publishing source is enabled.
- OCI location is `oci://ghcr.io/glebrodionov94/charts/redmine`. Make the GHCR package public in package settings to allow anonymous pulls. The release check uses authenticated access.

If Pages is unavailable, choose GitHub Actions in Settings → Pages and rerun Verify Redmine on main. The raw Helm URL works independently of Pages. Set up Renovate separately to activate renovate.json.

## Artifact Hub

Check that the public index and release package are downloadable first. Register the Helm repository **once** at https://artifacthub.io/ via Control Panel → Repositories → Add, kind Helm charts. Use the public Helm URL above and a unique repository name such as glebrodionov94-redmine. Future versions will be indexed from the same URL.

Alternatively, configure repository Actions secrets ARTIFACTHUB_API_KEY_ID and ARTIFACTHUB_API_KEY_SECRET from your own Artifact Hub account. Run Register Helm repository on Artifact Hub once from main. Do not send API keys in chat, issues or commits. The workflow adds a user-owned repository. If using an organization, register via its dashboard instead.

For publisher verification, set the GitHub Actions variable ARTIFACTHUB_REPOSITORY_ID to the assigned repository UUID and rerun Verify Redmine. The workflow writes artifacthub-repo.yml beside index.yaml. Do not guess this identifier or register a second copy of the same chart.

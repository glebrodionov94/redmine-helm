#!/usr/bin/env bash
# Preload the same upstream images used by the chart. Shared runners can hit
# the Docker Hub anonymous quota, so also try public caches of those images.
set -euo pipefail
node=kindest/node:v1.37.0
node_hash=sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
pull() {
  local target=$1 digest=${2:-} registry ref
  for registry in docker.io mirror.gcr.io public.ecr.aws/docker; do
    ref="$registry/$target"
    if [[ -n "$digest" ]]; then ref="${ref%:*}@$digest"; fi
    if docker pull --quiet "$ref"; then
      docker tag "$ref" "docker.io/$target"
      return 0
    fi
  done
  echo "No mirror supplied $target" >&2
  return 1
}
pull "$node" "$node_hash"
kind create cluster --name chart-testing --image "$node" --wait 120s
images=(library/postgres:17-trixie library/redmine:6.1.7-trixie library/redmine:7.0.4-trixie library/python:3.13-slim-trixie library/python:3.13-trixie)
preload() {
  local image=$1 registry ref
  for registry in mirror.gcr.io docker.io public.ecr.aws/docker; do
    ref="$registry/$image"
    if docker exec chart-testing-control-plane crictl pull "$ref"; then
      if [[ $registry != docker.io ]]; then
        docker exec chart-testing-control-plane ctr -n k8s.io images tag "$ref" "docker.io/$image"
      fi
      return 0
    fi
  done
  echo "No mirror supplied $image" >&2
  return 1
}
pids=()
for image in "${images[@]}"; do
  preload "$image" &
  pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done

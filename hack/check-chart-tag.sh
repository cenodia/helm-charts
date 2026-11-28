#!/usr/bin/env bash
# Refuse a publish whose tag does not match the chart: the tag chart-v<semver> must equal the
# `version` in charts/cenodia/Chart.yaml. Used by .github/workflows/release.yml and runnable
# locally with GITHUB_REF_NAME=chart-v0.1.0 hack/check-chart-tag.sh
set -euo pipefail

cd "$(dirname "$0")/.."
tag="${GITHUB_REF_NAME:?GITHUB_REF_NAME must be set (for example chart-v0.1.0)}"
[[ "$tag" == chart-v* ]] || { echo "tag ${tag} does not start with chart-v" >&2; exit 1; }
tag_version="${tag#chart-v}"
chart_version="$(awk '/^version:/ {gsub(/"/, "", $2); print $2; exit}' charts/cenodia/Chart.yaml)"
if [[ "$tag_version" != "$chart_version" ]]; then
  echo "tag ${tag} says ${tag_version}, but charts/cenodia/Chart.yaml says ${chart_version}" >&2
  exit 1
fi
echo "$chart_version"

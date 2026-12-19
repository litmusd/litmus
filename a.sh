#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIRS=(
  "."
  "litmus-engine"
  "litmus-mods"
  "litmus-proto"
)

usage() {
  echo "Usage: $0 sync" >&2
  exit 2
}

require_remote() {
  local path="$1"
  local remote="$2"
  if ! git -C "$path" remote get-url "$remote" >/dev/null 2>&1; then
    echo "error: $path is missing remote '$remote'" >&2
    exit 1
  fi
}

default_branch() {
  local path="$1"
  local remote="$2"
  git -C "$path" ls-remote --symref "$remote" HEAD |
    awk '$1 == "ref:" && $2 ~ /^refs\/heads\// { sub("^refs/heads/", "", $2); print $2; exit }'
}

sync_repo() {
  local repo_dir="$1"
  local path="$ROOT_DIR/$repo_dir"
  local label="${repo_dir#./}"
  local origin_default github_default

  echo "==> syncing $label"

  require_remote "$path" origin
  require_remote "$path" github

  # Pull all refs from Forgejo, which is the source of truth.
  git -C "$path" fetch --prune --force --tags origin

  origin_default="$(default_branch "$path" origin)"
  github_default="$(default_branch "$path" github)"

  local refspecs=()
  local refname branch target tagref

  while IFS= read -r refname; do
    branch="${refname#refs/remotes/origin/}"
    if [ "$branch" = "HEAD" ]; then
      continue
    fi
    target="$branch"
    if [ -n "$origin_default" ] && [ -n "$github_default" ] &&
      [ "$branch" = "$origin_default" ] && [ "$origin_default" != "$github_default" ]; then
      target="$github_default"
    fi
    refspecs+=("$refname:refs/heads/$target")
  done < <(git -C "$path" for-each-ref --format='%(refname)' refs/remotes/origin)

  while IFS= read -r tagref; do
    if [ -n "$tagref" ]; then
      refspecs+=("$tagref:$tagref")
    fi
  done < <(git -C "$path" ls-remote --tags --refs origin | awk '{print $2}')

  if [ "${#refspecs[@]}" -gt 0 ]; then
    git -C "$path" push --force github "${refspecs[@]}"
  else
    echo "no refs to push for $label"
  fi
}

main() {
  [ "$#" -eq 1 ] || usage
  case "$1" in
    sync)
      local repo_dir
      for repo_dir in "${REPO_DIRS[@]}"; do
        sync_repo "$repo_dir"
      done
      ;;
    *)
      usage
      ;;
  esac
}

main "$@"

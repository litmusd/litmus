#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIRS=(
  "."
  "litmus-controller"
  "litmus-engine"
  "litmus-server"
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

sync_repo() {
  local repo_dir="$1"
  local path="$ROOT_DIR/$repo_dir"
  local label="${repo_dir#./}"
  local branch

  if [[ ! -e "$path/.git" ]]; then
    echo "==> skipping $label (not checked out)"
    return
  fi
  echo "==> syncing $label"

  require_remote "$path" origin

  branch="$(git -C "$path" symbolic-ref --quiet --short HEAD)" || {
    echo "error: $label is not on a branch" >&2
    exit 1
  }

  git -C "$path" fetch --prune origin

  if git -C "$path" rev-parse --verify --quiet "refs/remotes/origin/$branch" >/dev/null; then
    if ! git -C "$path" merge-base --is-ancestor "origin/$branch" HEAD; then
      git -C "$path" pull --rebase --autostash origin "$branch"
    fi
  fi

  git -C "$path" push --set-upstream origin "$branch"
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

#!/bin/sh
# Build and audit the Lean model, then replay actual refactorings.
set -eu
cd "$(dirname "$0")/.."

build() (
  cd verification/lean
  lake build
  lake env lean -DwarningAsError=true Audit.lean
)

replay() {
  echo "Checking $*"
  replay_path=$1
  shift
  ruby -S bundle exec ruby "verification/$replay_path" "$@"
}

run_group() {
  . "verification/$1/check.sh"
}

case "${1:-all}" in
  all)
    build
    for group in rename locals calls constants signatures source; do
      run_group "$group"
    done
    ;;
  build) build ;;
  rename|locals|calls|constants|signatures|source) run_group "$1" ;;
  *)
    echo "Usage: $0 [all|build|rename|locals|calls|constants|signatures|source]" >&2
    exit 2
    ;;
esac

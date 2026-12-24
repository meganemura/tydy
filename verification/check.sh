#!/bin/sh
# Build and audit the Lean model, then replay actual refactorings. The
# replays share nothing but the built model, so as many run at once as the
# machine has processors (TYDY_REPLAYS_AT_ONCE sets another number).
set -eu
cd "$(dirname "$0")/.."

build() (
  cd verification/lean
  lake build
  lake env lean -DwarningAsError=true Audit.lean
)

# A group's check.sh names its replays with this, one line of the list each.
replay() {
  echo "$*" >> "$list"
}

# Runs one replay, and prints what it said in one piece when it is done.
run_replay() {
  replay_path=$1
  shift
  if said=$(ruby -S bundle exec ruby "verification/$replay_path" "$@" 2>&1); then
    printf 'Checking %s\n%s\n' "$replay_path $*" "$said"
  else
    printf 'Checking %s\n%s\nFAILED: %s\n' "$replay_path $*" "$said" "$replay_path $*"
    return 1
  fi
}

run_groups() {
  list=$(mktemp)
  trap 'rm -f "$list"' EXIT
  for group in "$@"; do
    . "verification/$group/check.sh"
  done
  # xargs runs every replay, also after one failed, and then fails itself.
  xargs -L 1 -P "${TYDY_REPLAYS_AT_ONCE:-$(getconf _NPROCESSORS_ONLN)}" sh verification/check.sh replay < "$list"
}

case "${1:-all}" in
  all)
    build
    # The groups with the longest replays go first, so none is left to run
    # alone at the end.
    run_groups signatures source rename locals calls constants
    ;;
  build) build ;;
  rename|locals|calls|constants|signatures|source) run_groups "$1" ;;
  replay)
    shift
    run_replay "$@"
    ;;
  *)
    echo "Usage: $0 [all|build|rename|locals|calls|constants|signatures|source]" >&2
    exit 2
    ;;
esac

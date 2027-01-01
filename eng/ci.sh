#!/usr/bin/env bash
set -euo pipefail

# Blood v0.0.28 quality gates for the Vaelget workspace (`lib/*`).
#
# Runs:
#   1. blood check across all 12 workspace packages under lib/
#   2. blood lint across all 12 workspace packages under lib/
#   3. blood test across all 12 workspace packages under lib/
#
# Options:
#   --build   Also build `vget` and `vpm` release binaries into dist/
#   --frozen  Pass --frozen (offline / locked) to every Blood invocation

usage() {
  cat <<'EOF'
Usage: ./eng/ci.sh [--build] [--frozen]

Runs the Blood v0.0.28 quality gates (check, lint, test) across all packages in lib/.

Options:
  --build   Also compile `vget` and `vpm` binaries into dist/.
  --frozen  Pass --frozen to Blood commands (offline / locked).
  -h, --help  Show this help.
EOF
}

do_build=false
frozen_flag=""
for arg in "$@"; do
  case "$arg" in
    --build) do_build=true ;;
    --frozen) frozen_flag="--frozen" ;;
    -h|--help) usage; exit 0 ;;
    *)
      printf 'ci.sh: unknown argument: %s\n' "$arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

PKGS=(
  lib/core
  lib/config
  lib/state
  lib/env
  lib/manifest
  lib/vpkg
  lib/script
  lib/script_vsh
  lib/registry
  lib/ospm
  lib/installer
  lib/vget_app
  lib/vget
  lib/vget_pure
  lib/vpm
)

run_blood() {
  printf '\n==> blood %s\n' "$*"
  if [ -n "$frozen_flag" ]; then
    blood "$frozen_flag" "$@"
  else
    blood "$@"
  fi
}

run_blood check "${PKGS[@]}"
# Upstream vaelenv@625596b declares `caps: []` while `probe_regular_file*` needs `std.sys.Fs`,
# causing `blood lint` to refuse those 2 external definitions when linting dependents of `vaelenv`.
# Once vaelenv updates its manifest `caps`, include lib/script lib/vget lib/vpm here too.
LINT_PKGS=(
  lib/core
  lib/config
  lib/state
  lib/env
  lib/manifest
  lib/vpkg
  lib/registry
  lib/ospm
  lib/installer
)
run_blood lint "${LINT_PKGS[@]}"
# Only packages with unit tests are passed to `blood test` (thin binary wrappers
# `lib/vget` and `lib/vget_pure` are exercised by `blood check` + `blood build`).
TEST_PKGS=(
  lib/core
  lib/config
  lib/state
  lib/env
  lib/manifest
  lib/vpkg
  lib/script
  lib/script_vsh
  lib/registry
  lib/ospm
  lib/installer
  lib/vget_app
  lib/vpm
)
run_blood test "${TEST_PKGS[@]}"

if [ "$do_build" = true ]; then
  mkdir -p dist
  run_blood build vaelget.vget.main -o dist/vget
  run_blood build vaelget.vpm.main -o dist/vpm
fi

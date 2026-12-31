#!/usr/bin/env bash
set -euo pipefail

# Reclaim disk space from local Blood build outputs (`dist/`) and prune the Blood cache.

usage() {
  cat <<'EOF'
Usage: ./eng/gc.sh [--dry-run] [-y|--yes] [--max-gb N]

  --dry-run   Report what would be removed; delete nothing.
  -y, --yes   Skip the confirmation prompt.
  --max-gb N  Target maximum Blood cache size in GiB (default: 4).
  -h, --help  Show this help.
EOF
}

dry_run=false
assume_yes=false
max_gb="4"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=true; shift ;;
    -y|--yes) assume_yes=true; shift ;;
    --max-gb)
      [ "$#" -ge 2 ] || { printf 'gc.sh: --max-gb requires a value\n' >&2; exit 2; }
      max_gb="$2"
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    *)
      printf 'gc.sh: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
dist_dir="$repo_root/dist"

if [ -d "$dist_dir" ]; then
  printf 'dist/ size: %s\n' "$(du -sh "$dist_dir" | cut -f1)"
else
  printf 'dist/ size: (no dist directory)\n'
fi

if [ "$dry_run" = true ]; then
  printf '==> dry run: would remove %s and run `blood cache prune --max-gb %s --dry-run`\n' "$dist_dir" "$max_gb"
  if command -v blood >/dev/null 2>&1; then
    blood cache prune --max-gb "$max_gb" --dry-run
  fi
  exit 0
fi

if [ "$assume_yes" != true ]; then
  printf 'Delete %s and prune Blood cache (max %s GiB)? [y/N] ' "$dist_dir" "$max_gb"
  read -r reply
  case "$reply" in
    y|Y|yes|YES) ;;
    *)
      printf 'Aborted; nothing deleted.\n'
      exit 0
      ;;
  esac
fi

rm -rf "$dist_dir"
if command -v blood >/dev/null 2>&1; then
  printf '==> blood cache prune --max-gb %s\n' "$max_gb"
  blood cache prune --max-gb "$max_gb"
fi
printf 'Done.\n'

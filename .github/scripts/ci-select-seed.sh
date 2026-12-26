#!/usr/bin/env bash
# Selects the compiled-package seed for the Lex ISO pipeline.
#
# The build mode is iso: images are assembled from an already compiled package set, so
# changes under src/ and build/recipes/ are NOT built into them. The one exception is a
# manual run with the "rebuild" box ticked (INPUT_REBUILD=true), which recompiles changed
# packages on top of the seed. Pushes and pull requests can never do that.
#
# Seed priority:
#   1. explicit workflow_dispatch run id, or a reuse-run-<id> pull request label
#   2. the lex-pkg-cache package release
#   3. the newest green run with a usable package set, else the newest run with one
#
# A seed must match this checkout's toolchain and host-tools fingerprints (the later
# compiled-state check rejects anything else). The recipe fingerprint may differ.
# With no usable seed the step fails.
#
# Environment: REPO, CURRENT_RUN_ID, GITHUB_TOKEN, TOOLCHAIN_FP, TOOLS_FP, INPUT_RUN_ID,
#   PR_LABELS; SEED_RUNS_JSON and SEED_ARTIFACTS_DIR are offline test fixtures.
# Outputs: run_id, mode (always iso), source, reason, release

set -euo pipefail
# shellcheck source=ci-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"

API="https://api.github.com/repos/${REPO:-}"

api() {
  curl -fsSL --retry 3 --retry-delay 5 \
    -H "Authorization: Bearer ${GITHUB_TOKEN:?GITHUB_TOKEN is required}" \
    -H "Accept: application/vnd.github+json" "$API$1"
}

list_runs() { # "<run id> <conclusion>" per completed run, newest first
  local filter='.workflow_runs[] | "\(.id) \(.conclusion // "unknown")"'
  if [[ -n "${SEED_RUNS_JSON:-}" ]]; then
    jq -r "$filter" "$SEED_RUNS_JSON"
  else
    api "/actions/workflows/lex-iso-builder.yml/runs?status=completed&per_page=50" | jq -r "$filter"
  fi
}

artifacts_for() { # "<name> <id>" per unexpired artifact
  local filter='.artifacts[] | select(.expired != true) | "\(.name) \(.id)"'
  if [[ -n "${SEED_ARTIFACTS_DIR:-}" ]]; then
    [[ -f "$SEED_ARTIFACTS_DIR/$1/artifacts.json" ]] || return 0
    jq -r "$filter" "$SEED_ARTIFACTS_DIR/$1/artifacts.json"
  else
    api "/actions/runs/$1/artifacts?per_page=100" | jq -r "$filter"
  fi
}

build_info() { # build_info RUN_ID ARTIFACT_ID
  if [[ -n "${SEED_ARTIFACTS_DIR:-}" ]]; then
    cat "$SEED_ARTIFACTS_DIR/$1/BUILD-INFO.txt"
    return
  fi
  local zip rc=0
  zip="$(mktemp)"
  curl -fsSL --retry 3 --retry-delay 5 -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    "$API/actions/artifacts/$2/zip" -o "$zip" && unzip -p "$zip" '*BUILD-INFO.txt' || rc=1
  rm -f "$zip"
  return "$rc"
}

# check_run RUN_ID: succeeds if usable, otherwise prints why not.
check_run() {
  local artifacts name meta info
  artifacts="$(artifacts_for "$1")"
  for name in lex-compiled-packages lex-toolchain-prefix lex-iso-metadata; do
    grep -q "^$name " <<<"$artifacts" || { echo "no $name artifact"; return 1; }
  done
  meta="$(awk '$1 == "lex-iso-metadata" { print $2; exit }' <<<"$artifacts")"
  info="$(build_info "$1" "$meta")" || { echo "build metadata unreadable"; return 1; }
  grep -qxF "Toolchain fingerprint: ${TOOLCHAIN_FP:?}" <<<"$info" || { echo "toolchain fingerprint mismatch"; return 1; }
  grep -qxF "Host tools fingerprint: ${TOOLS_FP:?}" <<<"$info" || { echo "host tools fingerprint mismatch"; return 1; }
}

emit() { # emit RUN_ID SOURCE RELEASE
  local mode=iso reason="compiled packages are reused; nothing is rebuilt"
  if [[ "${INPUT_REBUILD:-}" == true ]]; then
    mode=both reason="manual rebuild of changed packages"
  fi
  ci_output run_id "$1"
  ci_output mode "$mode"
  ci_output source "$2"
  ci_output reason "$reason"
  ci_output release "$3"
  ci_note "package seed: ${1:-release} ($2); build mode=$mode; $reason"
}

explicit="${INPUT_RUN_ID:-}"
if [[ -z "$explicit" ]]; then
  explicit="$(jq -r '(if type == "array" then . else [] end) | map(select(test("^reuse-run-[0-9]+$")) | sub("^reuse-run-"; "")) | first // ""' <<<"${PR_LABELS:-null}")"
fi
if [[ -n "$explicit" ]]; then
  [[ "$explicit" =~ ^[0-9]+$ ]] || { ci_fail "reuse run id must be numeric"; exit 1; }
  why="$(check_run "$explicit")" || { ci_fail "run $explicit cannot seed this build: $why"; exit 1; }
  emit "$explicit" "requested run" false
  exit 0
fi

if manifest="$("$(dirname "${BASH_SOURCE[0]}")/ci-release-cache.sh" manifest 2>/dev/null)" &&
  [[ "$(jq -r '.toolchain_fp // empty' <<<"$manifest")" == "${TOOLCHAIN_FP:-}" ]] &&
  [[ "$(jq -r '.tools_fp // empty' <<<"$manifest")" == "${TOOLS_FP:-}" ]]; then
  emit "" "package release" true
  exit 0
fi

runs="$(list_runs)" || { ci_fail "could not list earlier runs; check GITHUB_TOKEN and the Actions API"; exit 1; }
for want in success any; do
  while read -r id conclusion; do
    [[ -n "$id" && "$id" != "${CURRENT_RUN_ID:-}" ]] || continue
    [[ "$want" == any || "$conclusion" == success ]] || continue
    if why="$(check_run "$id")"; then
      emit "$id" "earlier run, conclusion $conclusion" false
      exit 0
    fi
    ci_note "run $id skipped: $why"
  done <<<"$runs"
done

ci_fail "no compiled package set matches this toolchain and host tools; this pipeline does not compile"
exit 1

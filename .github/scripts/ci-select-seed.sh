#!/usr/bin/env bash
# Chooses the compiled-package seed and build mode for the Lex ISO pipeline.
#
# Priority:
#   1. explicit workflow_dispatch run id (recovery / reproducibility)
#   2. reuse-run-<id> pull request label
#   3. the rolling package release (tag lex-pkg-cache, see ci-release-cache.sh), published
#      only after a green UEFI validation on main
#   4. newest fully green run (workflow conclusion success) with a complete,
#      fingerprint-compatible package set; if none exists, the newest completed run with
#      such a package set (ordinary pull requests never need to name a run id)
#
# A seed is only usable when the toolchain fingerprint in its BUILD-INFO metadata matches
# this checkout: those packages were produced by the same compiler. A host-tools mismatch
# is allowed with an incremental rebuild, because the host tools are rebuilt from this
# checkout and the compiled packages do not depend on their ABI. When the recipe set also
# matches, the images are assembled from the frozen packages (mode=iso). When it does not,
# the packages are restored as a starting point and only stale packages are rebuilt
# (mode=both). No seed at all also means mode=both, so a first run still works.
#
# Environment:
#   REPO, CURRENT_RUN_ID, GITHUB_TOKEN     repository and run identity
#   TOOLCHAIN_FP, TOOLS_FP, RECIPES_FP     fingerprints of this checkout
#   INPUT_RUN_ID, INPUT_MODE, PR_LABELS    workflow inputs and labels
#   SEED_RUNS_JSON, SEED_ARTIFACTS_DIR     optional offline fixtures for tests
#
# Outputs (via ci_output): run_id, mode, source, reason, release (true when the seed is
# the package release rather than an earlier run's artifacts)

set -euo pipefail
# shellcheck source=ci-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"

WORKFLOW_FILE="lex-iso-builder.yml"
API="https://api.github.com/repos/${REPO:-}"

api() { # api PATH -> JSON
  curl -fsSL --retry 3 --retry-delay 5 \
    -H "Authorization: Bearer ${GITHUB_TOKEN:?GITHUB_TOKEN is required}" \
    -H "Accept: application/vnd.github+json" \
    "$API$1"
}

list_candidate_runs() {
  # One "<run id><TAB><conclusion>" line per completed run, newest first.
  if [[ -n "${SEED_RUNS_JSON:-}" ]]; then
    jq -r '.workflow_runs[] | "\(.id)\t\(.conclusion // "unknown")"' "$SEED_RUNS_JSON"
    return 0
  fi
  api "/actions/workflows/$WORKFLOW_FILE/runs?status=completed&per_page=50" |
    jq -r '.workflow_runs[] | "\(.id)\t\(.conclusion // "unknown")"'
}

artifacts_for() { # artifacts_for RUN_ID -> "name id" lines
  local id="$1"
  if [[ -n "${SEED_ARTIFACTS_DIR:-}" ]]; then
    [[ -f "$SEED_ARTIFACTS_DIR/$id/artifacts.json" ]] || return 0
    jq -r '.artifacts[] | "\(.name) \(.id)"' "$SEED_ARTIFACTS_DIR/$id/artifacts.json"
    return 0
  fi
  api "/actions/runs/$id/artifacts?per_page=100" | jq -r '.artifacts[] | "\(.name) \(.id)"'
}

build_info_for() { # build_info_for RUN_ID ARTIFACT_ID -> BUILD-INFO.txt on stdout
  local run_id="$1" artifact_id="$2" work zip
  if [[ -n "${SEED_ARTIFACTS_DIR:-}" ]]; then
    cat "$SEED_ARTIFACTS_DIR/$run_id/BUILD-INFO.txt" 2>/dev/null
    return 0
  fi
  work="$(mktemp -d)"
  zip="$work/metadata.zip"
  # The zip endpoint redirects to signed blob storage, which needs no Authorization header.
  curl -fsSL --retry 3 --retry-delay 5 \
    -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    "$API/actions/artifacts/$artifact_id/zip" -o "$zip" || { rm -rf "$work"; return 1; }
  python3 - "$zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as archive:
    for name in archive.namelist():
        if name.endswith("BUILD-INFO.txt"):
            sys.stdout.write(archive.read(name).decode("utf-8", "replace"))
            break
PY
  local rc=$?
  rm -rf "$work"
  return $rc
}

info_value() { # info_value KEY  (reads BUILD-INFO on stdin)
  awk -v key="$1" -F': *' '$1 == key { print $2; exit }'
}

seed_status() { # seed_status RUN_ID -> "fingerprints|reason"; prints nothing usable on failure
  local id="$1" artifacts art_id info toolchain tools recipes
  artifacts="$(artifacts_for "$id")"
  art_id="$(awk '$1 == "lex-compiled-packages" { print $2; exit }' <<<"$artifacts")"
  [[ -n "$art_id" ]] || { echo "no compiled-package artifact"; return 1; }
  local prefix_id
  prefix_id="$(awk '$1 == "lex-toolchain-prefix" { print $2; exit }' <<<"$artifacts")"
  [[ -n "$prefix_id" ]] || { echo "no toolchain-prefix artifact"; return 1; }
  art_id="$(awk '$1 == "lex-iso-metadata" { print $2; exit }' <<<"$artifacts")"
  [[ -n "$art_id" ]] || { echo "no build metadata artifact"; return 1; }
  info="$(build_info_for "$id" "$art_id")" || { echo "build metadata unreadable"; return 1; }
  toolchain="$(info_value 'Toolchain fingerprint' <<<"$info")"
  tools="$(info_value 'Host tools fingerprint' <<<"$info")"
  recipes="$(info_value 'Recipes fingerprint' <<<"$info")"
  [[ -n "$toolchain" && -n "$tools" ]] || { echo "build metadata has no fingerprints"; return 1; }
  if [[ "$toolchain" != "${TOOLCHAIN_FP:-}" ]]; then
    echo "toolchain fingerprint mismatch"; return 1
  fi
  if [[ "$tools" != "${TOOLS_FP:-}" ]]; then
    printf '%s\thost-tools-mismatch\n' "$recipes"
  else
    printf '%s\tmatch\n' "$recipes"
  fi
}

emit() { # emit RUN_ID MODE SOURCE REASON [RELEASE]
  ci_output release "${5:-false}"
  ci_output run_id "$1"
  ci_output mode "$2"
  ci_output source "$3"
  ci_output reason "$4"
  if [[ -n "$1" ]]; then
    ci_note "package seed: run $1 ($3); build mode=$2; $4"
  else
    ci_note "package seed: none ($3); build mode=$2; $4"
  fi
}

explicit_id="${INPUT_RUN_ID:-}"
explicit_source="workflow input"
if [[ -z "$explicit_id" ]]; then
  explicit_id="$(jq -r '(if type == "array" then . else [] end) | map(select(test("^reuse-run-[0-9]+$")) | sub("^reuse-run-"; "")) | first // ""' <<<"${PR_LABELS:-null}")"
  explicit_source="PR label"
fi

requested_mode="${INPUT_MODE:-}"
[[ "$requested_mode" == auto ]] && requested_mode=""
case "$requested_mode" in
  ""|iso|both|compile) ;;
  *) ci_fail "unknown build mode '$requested_mode' (expected auto, iso, both or compile)"; exit 1 ;;
esac

if [[ -n "$explicit_id" ]]; then
  [[ "$explicit_id" =~ ^[0-9]+$ ]] || { ci_fail "reuse run id must be numeric"; exit 1; }
  if ! result="$(seed_status "$explicit_id")"; then
    ci_fail "run $explicit_id cannot seed this build: $result"
    ci_fail "pick a run whose toolchain matches this checkout, or run with mode=both"
    exit 1
  fi
  IFS=$'\t' read -r recipes tools_status <<<"$result"
  mode="${requested_mode:-iso}"
  if [[ "$tools_status" != "match" ]]; then
    if [[ -z "$requested_mode" ]]; then mode=both; fi
    ci_warn "run $explicit_id was built with different host tools; restoring its packages and rebuilding host tools (mode=$mode)"
  fi
  if [[ "$recipes" != "${RECIPES_FP:-}" ]]; then
    if [[ "$mode" == iso ]]; then
      ci_warn "run $explicit_id was built from a different recipe set; freezing it is an explicit choice ($explicit_source)"
    fi
  fi
  emit "$explicit_id" "$mode" "$explicit_source" "selected explicitly"
  exit 0
fi

if [[ "$requested_mode" == compile ]]; then
  emit "" compile "workflow input" "compile-only run requested"
  exit 0
fi

# The package release is the preferred default: it only ever holds a package set that was
# built and passed UEFI validation on main, and it does not expire like artifacts do.
# A foreign toolchain, a missing release or an unreadable manifest falls through to the
# older run-artifact seeds below.
release_seed() {
  local manifest toolchain tools recipes mode reason
  manifest="$("$(dirname "${BASH_SOURCE[0]}")/ci-release-cache.sh" manifest 2>/dev/null)" || return 1
  toolchain="$(jq -r '.toolchain_fp // empty' <<<"$manifest")"
  tools="$(jq -r '.tools_fp // empty' <<<"$manifest")"
  recipes="$(jq -r '.recipes_fp // empty' <<<"$manifest")"
  if [[ -z "$toolchain" || "$toolchain" != "${TOOLCHAIN_FP:-}" ]]; then
    ci_warn "package release was built with a different toolchain; ignoring it"
    return 1
  fi
  mode="${requested_mode:-}"
  if [[ -z "$mode" ]]; then
    if [[ "$recipes" == "${RECIPES_FP:-}" && "$tools" == "${TOOLS_FP:-}" ]]; then
      mode=iso
      reason="package release matches this checkout; nothing to rebuild"
    else
      mode=both
      reason="package release restored; only packages whose inputs changed are rebuilt"
    fi
  else
    reason="requested explicitly"
  fi
  emit "" "$mode" "package release" "$reason" true
}
if release_seed; then exit 0; fi

# Next: the newest run that finished completely green (its overall conclusion is
# success, so the images were built and every UEFI boot passed) and whose fingerprints are
# compatible. Only when no green run is usable does selection fall back to the newest run
# that merely left a complete, compatible package set (for example a UEFI-only failure),
# and that fallback is announced as a warning.
# Resolve the candidate list first: a missing token or a failed API call must fail the
# step, not silently fall through to a full recompile.
if ! candidates="$(list_candidate_runs)"; then
  ci_fail "could not list candidate runs; check GITHUB_TOKEN and the Actions API"
  exit 1
fi
pick_seed() { # pick_seed GREEN_ONLY(1|0): emit the first usable candidate, return 1 if none
  local green_only="$1" candidate conclusion result recipes tools_status mode reason label
  while IFS=$'\t' read -r candidate conclusion; do
    [[ -n "$candidate" ]] || continue
    [[ "$candidate" != "${CURRENT_RUN_ID:-}" ]] || continue
    if [[ "$green_only" == 1 && "$conclusion" != success ]]; then
      continue
    fi
    if ! result="$(seed_status "$candidate")"; then
      [[ "$green_only" == 1 ]] && ci_warn "green seed candidate $candidate skipped: $result"
      continue
    fi
    IFS=$'\t' read -r recipes tools_status <<<"$result"
    mode="${requested_mode:-}"
    if [[ -z "$mode" ]]; then
      if [[ "$recipes" == "${RECIPES_FP:-}" && "$tools_status" == "match" ]]; then
        mode=iso
        reason="frozen package set matches this checkout"
      else
        mode=both
        if [[ "$recipes" != "${RECIPES_FP:-}" ]]; then
          reason="recipe set changed; stale packages will be rebuilt"
        else
          reason="host tools changed; packages restored and stale packages rebuilt"
        fi
      fi
    else
      if [[ "$mode" == iso && "$tools_status" != "match" ]]; then
        ci_warn "run $candidate was built with different host tools; freezing its packages was requested"
      fi
      reason="requested explicitly"
    fi
    label="latest compatible run"
    if [[ "$green_only" == 1 ]]; then label="latest fully green run"; fi
    emit "$candidate" "$mode" "$label" "$reason"
    return 0
  done <<<"$candidates"
  return 1
}
pick_seed 1 && exit 0
ci_warn "no fully green run has a compatible package set; falling back to the newest compatible run"
pick_seed 0 && exit 0
emit "" "${requested_mode:-both}" "no compatible run" "no reusable package set for this toolchain; compiling from the restored cache"

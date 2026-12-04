#!/usr/bin/env bash
# Package-cache integrity helpers for the Lex ISO workflow.
#
# Cook decides whether a restored package is current purely by file mtimes. Recipe
# sources are re-fetched on every run (they are not cached), so their mtimes are
# always newer than any restored package and a naive restore rebuilds everything.
# Marking every restored package "current" with touch avoids that, but it also hides
# real changes. This script replaces the blanket touch with an explicit check: each
# package output carries a stamp of every input that determines its content, and a
# restored package is only marked current when its stamp still matches.
#
# Stamp inputs: recipe.toml, source identifier and patch identifier recorded by the
# fetch step, the package-signing public key, and the toolchain and host-tool
# fingerprints (TOOLCHAIN_FP / TOOLS_FP).
#
# Commands (run from the repository root):
#   validate         after `make fetch`: keep + mark current only packages whose stamp
#                    still matches; delete outputs that are stale or unstamped.
#   stamp            after a build (also after a failed one): stamp packages that were
#                    completed in this run, so they survive in the cache.
#   prefix-complete  report whether the cross toolchain prefix is fully built.
#   manifest         write build/ci-state.txt describing the compiled state.
#   check-state      compare build/ci-state.txt (unpacked from an archive) with this run.
#   verify-archive F integrity and path-safety checks for a tar.zst archive.

set -euo pipefail
cd "${GITHUB_WORKSPACE:-$(pwd)}"
# shellcheck source=ci-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"

STAMP_NAME="ci-inputs.sha256"
KEY_PUB="build/build/id_ed25519.pub.toml"
KEY_SEC="build/build/id_ed25519.toml"

# One path per line: build/recipes/<category>/<recipe>/target/<arch>
each_target_dir() {
  [[ -d build/recipes ]] || return 0
  find build/recipes \( -path '*/source' -o -path '*/source.tmp' \) -prune -o \
    -type d -name target -prune -print0 |
    while IFS= read -r -d '' target; do
      local arch
      for arch in "$target"/*/; do
        [[ -d "$arch" ]] && printf '%s\n' "${arch%/}"
      done
    done
}

has_outputs() {
  local a="$1"
  [[ -e "$a/auto_deps.toml" ]] && return 0
  compgen -G "$a/stage*" >/dev/null
}

key_fingerprint() {
  if [[ -f "$KEY_PUB" ]]; then sha256sum "$KEY_PUB" | cut -d' ' -f1; else echo "no-key"; fi
}

# Cook records the constant identity "local_source" for recipes built from this repository's
# own src/ tree, so edits there are invisible to source_identifier. Recipes that reference
# src/ therefore also depend on a content hash of the whole tree (computed once per run).
LOCAL_SRC_HASH=""
local_src_hash() {
  if [[ -z "$LOCAL_SRC_HASH" ]]; then
    if [[ -d src ]]; then
      LOCAL_SRC_HASH="$(find src -type f -not -path '*/.git/*' -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum | sha256sum | cut -d' ' -f1)"
    else
      LOCAL_SRC_HASH="no-src"
    fi
  fi
  printf '%s' "$LOCAL_SRC_HASH"
}

# inputs_hash ARCH_DIR -> sha256 over everything that determines the package.
inputs_hash() {
  local a="$1" recipe_dir
  recipe_dir="$(dirname "$(dirname "$a")")"
  {
    if [[ -f "$recipe_dir/recipe.toml" ]]; then sha256sum "$recipe_dir/recipe.toml" | cut -d' ' -f1; else echo "no-recipe"; fi
    grep -hE '^(source_identifier|patch_identifier)[[:space:]]*=' "$a/source_info.toml" 2>/dev/null || echo "no-source-info"
    if grep -qE '(^|[^[:alnum:]_.-])src/' "$recipe_dir/recipe.toml" 2>/dev/null; then echo "local-src=$(local_src_hash)"; fi
    key_fingerprint
    echo "toolchain=${TOOLCHAIN_FP:-unset}"
    echo "tools=${TOOLS_FP:-unset}"
  } | sha256sum | cut -d' ' -f1
}

mark_current() {
  local a="$1"
  find "$a" -maxdepth 1 -type f \( -name 'stage*.pkgar' -o -name 'stage*.toml' -o -name 'stage*.files' -o -name 'auto_deps.toml' \) -exec touch {} +
}

drop_outputs() {
  local a="${1:?target dir required}"
  rm -rf "${a:?}"/stage "${a:?}"/stage.* "${a:?}/auto_deps.toml" "${a:?}/$STAMP_NAME"
}

cmd_validate() {
  local valid=0 stale=0 unstamped=0 deferred=0 a
  local stale_names=()
  while IFS= read -r a; do
    has_outputs "$a" || continue
    # source_info.toml is not cached: it only exists once this run has fetched the
    # recipe. Recipes not fetched yet are validated after a later fetch.
    if [[ ! -f "$a/source_info.toml" ]]; then
      deferred=$((deferred + 1))
      continue
    fi
    if [[ ! -f "$a/$STAMP_NAME" ]]; then
      unstamped=$((unstamped + 1))
      stale_names+=("${a#build/recipes/} (unstamped)")
      drop_outputs "$a"
    elif [[ "$(<"$a/$STAMP_NAME")" != "$(inputs_hash "$a")" ]]; then
      stale=$((stale + 1))
      stale_names+=("${a#build/recipes/} (inputs changed)")
      drop_outputs "$a"
    else
      valid=$((valid + 1))
      mark_current "$a"
    fi
  done < <(each_target_dir)
  ci_note "package cache: $valid reusable, $stale changed, $unstamped unstamped, $deferred not fetched yet"
  if ((${#stale_names[@]} > 0)); then
    ci_note "will rebuild (first 25 of ${#stale_names[@]}): $(printf '%s; ' "${stale_names[@]:0:25}")"
  fi
}

cmd_stamp() {
  local changed=0 a
  while IFS= read -r a; do
    [[ -f "$a/stage.toml" && -f "$a/source_info.toml" && ! -f "$a/$STAMP_NAME" ]] || continue
    inputs_hash "$a" >"$a/$STAMP_NAME"
    changed=$((changed + 1))
  done < <(each_target_dir)
  ci_note "package cache: stamped $changed newly completed package(s)"
  ci_output changed "$changed"
}

cmd_prefix_complete() {
  local root="build/prefix/x86_64-unknown-redox" complete=false
  if [[ -d "$root/sysroot" ]] && ! find build/prefix -maxdepth 3 -name '*.partial' 2>/dev/null | grep -q .; then
    complete=true
  fi
  ci_output complete "$complete"
  echo "$complete"
}

cmd_manifest() {
  {
    echo "commit=${GITHUB_SHA:-unknown}"
    echo "toolchain_fp=${TOOLCHAIN_FP:-unset}"
    echo "tools_fp=${TOOLS_FP:-unset}"
    echo "recipes_fp=${RECIPES_FP:-unset}"
    echo "signing_key_sha256=$(key_fingerprint)"
    echo "packages=$(find build/repo -name '*.pkgar' 2>/dev/null | wc -l | tr -d ' ')"
  } >build/ci-state.txt
}

cmd_check_state() {
  [[ -f build/ci-state.txt ]] || { ci_fail "archive has no ci-state.txt; it was not produced by this pipeline"; return 1; }
  [[ -f "$KEY_PUB" && -f "$KEY_SEC" ]] || { ci_fail "archive does not contain the package-signing key; its packages cannot be verified by the installer"; return 1; }
  local recorded
  recorded="$(grep '^signing_key_sha256=' build/ci-state.txt | cut -d= -f2)"
  if [[ "$recorded" != "$(key_fingerprint)" ]]; then
    ci_fail "signing key does not match the key recorded for the archived packages"
    return 1
  fi
  local field have want
  for field in toolchain_fp tools_fp; do
    have="$(grep "^$field=" build/ci-state.txt | cut -d= -f2)"
    want="${TOOLCHAIN_FP:-}"; [[ "$field" == tools_fp ]] && want="${TOOLS_FP:-}"
    if [[ -n "$want" && "$have" != "$want" ]]; then
      ci_warn "reused packages were built with a different $field than this checkout; ISO contents follow the archive, not this commit"
    fi
  done
  ci_note "reused state verified: $(grep '^packages=' build/ci-state.txt | cut -d= -f2) packages, commit $(grep '^commit=' build/ci-state.txt | cut -d= -f2 | cut -c1-7)"
}

cmd_verify_archive() {
  local f="$1"
  [[ -s "$f" ]] || { ci_fail "archive $f is missing or empty"; return 1; }
  zstd -t -q "$f" || { ci_fail "archive $f failed the zstd integrity test"; return 1; }
  local listing
  listing="$(mktemp)"
  zstd -dc "$f" | tar -tf - >"$listing" || { ci_fail "archive $f is not a readable tar"; rm -f "$listing"; return 1; }
  if [[ ! -s "$listing" ]]; then ci_fail "archive $f contains no files"; rm -f "$listing"; return 1; fi
  if grep -qE '^/|(^|/)\.\.(/|$)' "$listing"; then
    ci_fail "archive $f contains absolute or parent-relative paths"
    grep -E '^/|(^|/)\.\.(/|$)' "$listing" | head -n 5
    rm -f "$listing"
    return 1
  fi
  ci_note "archive verified: $(basename "$f"), $(wc -l <"$listing" | tr -d ' ') entries"
  rm -f "$listing"
}

case "${1:-}" in
  validate) cmd_validate ;;
  stamp) cmd_stamp ;;
  prefix-complete) cmd_prefix_complete ;;
  manifest) cmd_manifest ;;
  check-state) cmd_check_state ;;
  verify-archive) cmd_verify_archive "${2:?archive path required}" ;;
  *) echo "usage: $0 {validate|stamp|prefix-complete|manifest|check-state|verify-archive FILE}" >&2; exit 2 ;;
esac

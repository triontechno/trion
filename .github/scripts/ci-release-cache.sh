#!/usr/bin/env bash
# Release-backed package cache for the Lex ISO workflow.
#
# One rolling GitHub release (tag lex-pkg-cache) holds the newest validated compiled-package
# set, so every later run starts from it instead of an earlier run's expiring artifact.
#
#   manifest.json                       what the release holds (fingerprints, asset names, sha256)
#   lex-compiled-packages-<sha12>.tar.zst   build/repo, state manifest, public key, stamps
#   lex-toolchain-prefix-<sha12>.tar.zst    optional cross toolchain prefix
#
# Assets carry their own hash in the name and the manifest is uploaded last, so a reader
# always sees a manifest whose assets exist and match, even while a publish is running.
# The private signing key is never published: it comes from an Actions secret.
#
# Commands:
#   manifest                    print the release manifest JSON (exit 1 when there is none)
#   fetch packages|toolchain DIR  download one asset named by the manifest, verify its sha256
#   publish PACKAGES.tar.zst [TOOLCHAIN.tar.zst]
#                               upload new assets, then the manifest, then drop superseded assets
#
# Environment:
#   REPO, GH_TOKEN (or GITHUB_TOKEN)   repository and credentials
#   TOOLCHAIN_FP, TOOLS_FP, RECIPES_FP fingerprints recorded by publish
#   CACHE_TAG                          release tag (default lex-pkg-cache)
#   GH_BIN                             gh executable (tests substitute a stub)

set -euo pipefail
# shellcheck source=ci-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/ci-lib.sh"

TAG="${CACHE_TAG:-lex-pkg-cache}"
GH="${GH_BIN:-gh}"
MANIFEST_ASSET="manifest.json"
# GitHub rejects release assets above 2 GiB.
MAX_ASSET_BYTES=$((2 * 1024 * 1024 * 1024 - 1))
export GH_TOKEN="${GH_TOKEN:-${GITHUB_TOKEN:-}}"

gh_repo() { "$GH" "$@" --repo "${REPO:?REPO is required}"; }

cmd_manifest() {
  local dir
  dir="$(mktemp -d)"
  if ! gh_repo release download "$TAG" --pattern "$MANIFEST_ASSET" --dir "$dir" >/dev/null 2>&1 ||
    [[ ! -s "$dir/$MANIFEST_ASSET" ]]; then
    rm -rf "$dir"
    return 1
  fi
  if ! jq -e '.schema == 1 and (.packages.name | type == "string") and (.packages.sha256 | type == "string")' \
    "$dir/$MANIFEST_ASSET" >/dev/null 2>&1; then
    rm -rf "$dir"
    ci_warn "package release manifest is not a valid schema-1 manifest; ignoring it"
    return 1
  fi
  cat "$dir/$MANIFEST_ASSET"
  rm -rf "$dir"
}

cmd_fetch() {
  local kind="${1:?packages or toolchain required}" dest="${2:?destination directory required}"
  local manifest name sha got
  [[ "$kind" == packages || "$kind" == toolchain ]] || { ci_fail "unknown asset kind '$kind'"; return 2; }
  manifest="$(cmd_manifest)" || { ci_fail "the $TAG release has no usable manifest"; return 1; }
  name="$(jq -r --arg k "$kind" '.[$k].name // empty' <<<"$manifest")"
  sha="$(jq -r --arg k "$kind" '.[$k].sha256 // empty' <<<"$manifest")"
  [[ -n "$name" && -n "$sha" ]] || { ci_fail "the $TAG release holds no $kind asset"; return 1; }
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || { ci_fail "release asset name '$name' is not a plain file name"; return 1; }
  mkdir -p "$dest"
  rm -f "$dest/$name"
  gh_repo release download "$TAG" --pattern "$name" --dir "$dest" >/dev/null ||
    { ci_fail "could not download $name from the $TAG release"; return 1; }
  got="$(sha256sum "$dest/$name" | cut -d' ' -f1)"
  if [[ "$got" != "$sha" ]]; then
    rm -f "$dest/$name"
    ci_fail "$name does not match the sha256 in the release manifest"
    return 1
  fi
  # A stable name for the workflow, independent of the hash in the asset name.
  local stable=lex-compiled-packages
  [[ "$kind" == toolchain ]] && stable=lex-toolchain-prefix
  mv "$dest/$name" "$dest/$stable.tar.zst"
  ci_note "downloaded and verified the $kind asset ($name)"
}

size_of() { stat -c %s "$1"; }

# describe_asset FILE PREFIX -> JSON object for the manifest; also copies FILE to a hashed name in WORK.
describe_asset() {
  local file="$1" prefix="$2" sha size name
  [[ -s "$file" ]] || { ci_fail "$file is missing or empty"; return 1; }
  size="$(size_of "$file")"
  if ((size > MAX_ASSET_BYTES)); then
    ci_fail "$(basename "$file") is $((size / 1048576)) MiB; GitHub release assets are limited to 2 GiB"
    return 1
  fi
  sha="$(sha256sum "$file" | cut -d' ' -f1)"
  name="$prefix-${sha:0:12}.tar.zst"
  cp -f "$file" "$WORK/$name"
  jq -n --arg name "$name" --arg sha "$sha" --argjson size "$size" '{name: $name, sha256: $sha, size: $size}'
}

cmd_publish() {
  local packages="${1:?compiled-package archive required}" toolchain="${2:-}"
  local old new_pkg new_tc="null" tc_fp="" asset keep
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' RETURN
  : "${TOOLCHAIN_FP:?TOOLCHAIN_FP is required}" "${TOOLS_FP:?TOOLS_FP is required}" "${RECIPES_FP:?RECIPES_FP is required}"

  new_pkg="$(describe_asset "$packages" lex-compiled-packages)" || return 1
  old="$(cmd_manifest 2>/dev/null || true)"
  if [[ -n "$toolchain" ]]; then
    new_tc="$(describe_asset "$toolchain" lex-toolchain-prefix)" || return 1
    tc_fp="$TOOLCHAIN_FP"
  elif [[ -n "$old" ]] && [[ "$(jq -r '.toolchain.fingerprint // empty' <<<"$old")" == "$TOOLCHAIN_FP" ]]; then
    # An assembled run does not repack the prefix; keep the one already published when it
    # still belongs to this toolchain.
    new_tc="$(jq -c '.toolchain | {name, sha256, size}' <<<"$old")"
    tc_fp="$TOOLCHAIN_FP"
  fi

  # Runs finish in any order: never replace a package set built from a newer commit.
  if [[ -n "$old" ]]; then
    local published_commit
    published_commit="$(jq -r '.commit // empty' <<<"$old")"
    if [[ -n "$published_commit" && "$published_commit" != "${GITHUB_SHA:-}" ]] &&
      git cat-file -e "$published_commit^{commit}" 2>/dev/null &&
      git merge-base --is-ancestor "${GITHUB_SHA:-HEAD}" "$published_commit" 2>/dev/null; then
      ci_note "the $TAG release already holds a package set from a newer commit ($published_commit); not replacing it"
      return 0
    fi
  fi

  if ! gh_repo release view "$TAG" >/dev/null 2>&1; then
    gh_repo release create "$TAG" --prerelease --latest=false \
      --target "${GITHUB_SHA:-HEAD}" \
      --title "Lex package cache" \
      --notes "Rolling cache of validated compiled packages for the Lex ISO workflow. Updated automatically after a green UEFI validation on main; not a product release." >/dev/null
    ci_note "created the $TAG release"
  fi

  # Assets first (unique names, so nothing in use is overwritten), manifest last.
  local pkg_name tc_name
  pkg_name="$(jq -r .name <<<"$new_pkg")"
  gh_repo release upload "$TAG" "$WORK/$pkg_name" --clobber >/dev/null
  if [[ "$new_tc" != null ]]; then
    tc_name="$(jq -r .name <<<"$new_tc")"
    if [[ -f "$WORK/$tc_name" ]]; then
      gh_repo release upload "$TAG" "$WORK/$tc_name" --clobber >/dev/null
    fi
  fi

  jq -n \
    --argjson packages "$new_pkg" --argjson toolchain "$new_tc" --arg tcfp "$tc_fp" \
    --arg toolchain_fp "$TOOLCHAIN_FP" --arg tools_fp "$TOOLS_FP" --arg recipes_fp "$RECIPES_FP" \
    --arg commit "${GITHUB_SHA:-unknown}" \
    --arg run "${GITHUB_SERVER_URL:-https://github.com}/${REPO}/actions/runs/${GITHUB_RUN_ID:-0}" \
    --arg published "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema: 1, commit: $commit, run: $run, published_utc: $published,
      toolchain_fp: $toolchain_fp, tools_fp: $tools_fp, recipes_fp: $recipes_fp,
      packages: $packages,
      toolchain: (if $toolchain == null then null else ($toolchain + {fingerprint: $tcfp}) end)}' \
    >"$WORK/$MANIFEST_ASSET"
  gh_repo release upload "$TAG" "$WORK/$MANIFEST_ASSET" --clobber >/dev/null

  # Drop assets the new manifest no longer references.
  keep="$(jq -r '[.packages.name, .toolchain.name // empty] | .[]' "$WORK/$MANIFEST_ASSET")"
  while IFS= read -r asset; do
    [[ -n "$asset" && "$asset" != "$MANIFEST_ASSET" ]] || continue
    grep -qxF "$asset" <<<"$keep" && continue
    gh_repo release delete-asset "$TAG" "$asset" --yes >/dev/null 2>&1 || ci_warn "could not delete superseded asset $asset"
  done < <(gh_repo release view "$TAG" --json assets --jq '.assets[].name')

  ci_note "published $pkg_name to the $TAG release"
}

case "${1:-}" in
  manifest) cmd_manifest ;;
  fetch) shift; cmd_fetch "$@" ;;
  publish) shift; cmd_publish "$@" ;;
  *) echo "usage: $0 {manifest|fetch packages|toolchain DIR|publish PACKAGES.tar.zst [TOOLCHAIN.tar.zst]}" >&2; exit 2 ;;
esac

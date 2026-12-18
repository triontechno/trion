#!/usr/bin/env bash
# Package-cache integrity helpers for the Lex ISO workflow.
#
# The default image workflow treats the selected compiled-package archive as a frozen
# build input: it reuses those exact packages instead of rebuilding because upstream
# sources, recipe mtimes or fingerprints changed. An explicit manual "both"/"compile"
# run may still fetch sources and validate per-package stamps before compiling.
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

state_value() {
  local file="$1" key="$2"
  awk -F= -v key="$key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$file"
}

cmd_manifest() {
  local state="${1:-incomplete}"
  [[ "$state" == complete || "$state" == incomplete ]] || {
    ci_fail "manifest state must be complete or incomplete"
    return 2
  }
  mkdir -p build
  {
    echo "state=$state"
    echo "commit=${GITHUB_SHA:-unknown}"
    echo "toolchain_fp=${TOOLCHAIN_FP:-unset}"
    echo "tools_fp=${TOOLS_FP:-unset}"
    echo "recipes_fp=${RECIPES_FP:-unset}"
    echo "signing_key_sha256=$(key_fingerprint)"
    echo "packages=$(find build/repo -type f -name '*.pkgar' 2>/dev/null | wc -l | tr -d ' ')"
  } >build/ci-state.txt
  ci_note "compiled-state manifest: $state"
}

cmd_check_state() {
  local allow_stale="${ALLOW_STALE_CACHE:-0}"
  if [[ ! -f build/ci-state.txt && "$allow_stale" != 1 ]]; then
    ci_fail "compiled-state manifest is missing"
    return 1
  fi
  if [[ -f build/ci-state.txt && "$(state_value build/ci-state.txt state)" != complete ]]; then
    ci_fail "compiled state is explicitly incomplete"
    return 1
  fi
  [[ -f "$KEY_PUB" ]] || { ci_fail "package-signing public key is missing"; return 1; }
  if [[ "${REQUIRE_SIGNING_PRIVATE_KEY:-0}" == 1 && ! -f "$KEY_SEC" ]]; then
    ci_fail "package-signing private key is missing for a compile-capable cache"
    return 1
  fi

  if [[ "$allow_stale" != 1 ]]; then
    local field have want
    for field in toolchain_fp tools_fp; do
      have="$(state_value build/ci-state.txt "$field")"
      want="${TOOLCHAIN_FP:-}"
      [[ "$field" == tools_fp ]] && want="${TOOLS_FP:-}"
      if [[ -z "$want" || "$have" != "$want" ]]; then
        ci_fail "compiled state has an incompatible $field"
        return 1
      fi
    done
    if [[ "${REQUIRE_RECIPES_FP:-0}" == 1 ]]; then
      have="$(state_value build/ci-state.txt recipes_fp)"
      [[ -n "${RECIPES_FP:-}" && "$have" == "$RECIPES_FP" ]] || {
        ci_fail "compiled state does not match this checkout's recipe fingerprint"
        return 1
      }
    fi
  fi

  if [[ -f build/ci-state.txt ]]; then
    local recorded
    recorded="$(state_value build/ci-state.txt signing_key_sha256)"
    [[ -n "$recorded" && "$recorded" == "$(key_fingerprint)" ]] || {
      ci_fail "package-signing key does not match the compiled-state manifest"
      return 1
    }
    packages="$(state_value build/ci-state.txt packages)"
  else
    packages=""
  fi
  local actual
  actual="$(find build/repo -type f -name '*.pkgar' 2>/dev/null | wc -l | tr -d ' ')"
  if [[ -n "$packages" ]]; then
    [[ "$packages" =~ ^[0-9]+$ && "$packages" -gt 0 && "$packages" == "$actual" ]] || {
      ci_fail "compiled repository package count is missing or inconsistent"
      return 1
    }
  else
    [[ "$actual" =~ ^[0-9]+$ && "$actual" -gt 0 ]] || {
      ci_fail "compiled repository contains no packages"
      return 1
    }
  fi
  for config in desktop installer; do
    [[ -f "build/build/x86_64/$config/repo.tag" ]] || {
      ci_fail "compiled repository is missing the $config repo.tag"
      return 1
    }
  done
  ci_note "compiled package set accepted: $actual packages (frozen cache reuse)"
}
cmd_restore_packages() {
  local archive="$1" stage manifest state have want recorded packages actual file rel field
  cmd_verify_archive "$archive"
  stage="$(mktemp -d)"
  if ! tar -I zstdmt -xpf "$archive" -C "$stage"; then
    rm -rf "$stage"
    ci_fail "could not extract compiled-package archive into staging"
    return 1
  fi
  manifest="$stage/build/ci-state.txt"

  # Reuse the frozen package set even when it predates ci-state.txt or was built
  # with a different recipe/tool fingerprint. The image path deliberately does not
  # fetch sources or rebuild recipes. Explicitly incomplete manifests are still rejected.
  if [[ -f "$manifest" ]]; then
    state="$(state_value "$manifest" state)"
    if [[ "$state" != complete ]]; then
      rm -rf "$stage"
      ci_fail "compiled-package archive is explicitly marked incomplete"
      return 1
    fi
  else
    ci_warn "using legacy compiled-package archive without a state manifest"
  fi

  [[ -d "$stage/build/repo" ]] || {
    rm -rf "$stage"
    ci_fail "compiled-package archive is missing build/repo"
    return 1
  }
  local archive_pub="$stage/build/build/id_ed25519.pub.toml"
  if [[ ! -f "$archive_pub" ]]; then
    archive_pub="$KEY_PUB"
  fi
  [[ -f "$archive_pub" ]] || {
    rm -rf "$stage"
    ci_fail "legacy package archive has no public key; the matching legacy signing-key cache was not restored"
    return 1
  }
  actual="$(sha256sum "$archive_pub" | cut -d' ' -f1)"
  if [[ -f "$manifest" ]]; then
    recorded="$(state_value "$manifest" signing_key_sha256)"
    [[ -n "$recorded" && "$recorded" == "$actual" ]] || {
      rm -rf "$stage"
      ci_fail "compiled-package archive signing key does not match its manifest"
      return 1
    }
    packages="$(state_value "$manifest" packages)"
  else
    packages=""
  fi
  actual="$(find "$stage/build/repo" -type f -name '*.pkgar' | wc -l | tr -d ' ')"
  if [[ -n "$packages" ]]; then
    [[ "$packages" =~ ^[0-9]+$ && "$packages" -gt 0 && "$packages" == "$actual" ]] || {
      rm -rf "$stage"
      ci_fail "compiled-package archive package count is missing or inconsistent"
      return 1
    }
  else
    [[ "$actual" =~ ^[0-9]+$ && "$actual" -gt 0 ]] || {
      rm -rf "$stage"
      ci_fail "legacy package archive contains no compiled packages"
      return 1
    }
  fi
  for config in desktop installer; do
    [[ -f "$stage/build/build/x86_64/$config/repo.tag" ]] || {
      rm -rf "$stage"
      ci_fail "compiled-package archive is missing the $config repo.tag"
      return 1
    }
  done

  # Replace rather than overlay: files absent from the archive must not survive
  # from another cache generation or from a different signing-key state.
  rm -rf build/repo
  rm -f build/ci-state.txt
  find build/build/x86_64 -type f -name repo.tag -delete 2>/dev/null || true
  find build/recipes -type f -path '*/target/*' \
    ! -path '*/source/*' ! -path '*/source.tmp/*' \
    \( -name 'stage*.pkgar' -o -name 'stage*.toml' -o -name 'stage*.files' -o -name 'auto_deps.toml' -o -name "$STAMP_NAME" \) -delete

  cp -a "$stage/build/repo" build/repo
  # ISO-only package artifacts need the public key, not the private signing key.
  # Clear any unrelated cached private key so it cannot be paired with this archive.
  rm -f "$KEY_SEC"
  if [[ -f "$stage/build/build/id_ed25519.pub.toml" ]]; then
    install -D -m 644 "$stage/build/build/id_ed25519.pub.toml" "$KEY_PUB"
  fi
  [[ -f "$KEY_PUB" ]] || { rm -rf "$stage"; ci_fail "signing public key is missing after package restore"; return 1; }
  while IFS= read -r -d '' file; do
    rel="${file#"$stage/"}"
    mkdir -p "$(dirname "$rel")"
    cp -p "$file" "$rel"
  done < <(find "$stage/build/build/x86_64" -type f -name repo.tag -print0)
  while IFS= read -r -d '' file; do
    rel="${file#"$stage/"}"
    mkdir -p "$(dirname "$rel")"
    cp -p "$file" "$rel"
  done < <(find "$stage/build/recipes" \( -path '*/source' -o -path '*/source.tmp' \) -prune -o \
    -type f -path '*/target/*' \
    \( -name 'stage*.pkgar' -o -name 'stage*.toml' -o -name 'stage*.files' -o -name 'auto_deps.toml' -o -name "$STAMP_NAME" \) -print0)
  if [[ -f "$manifest" ]]; then
    cp "$manifest" build/ci-state.txt
  else
    rm -f build/ci-state.txt
  fi
  rm -rf "$stage"
  ci_note "restored $actual compiled packages from the selected frozen package set"
  ci_output restored true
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
  manifest) cmd_manifest "${2:-incomplete}" ;;
  check-state) cmd_check_state ;;
  verify-archive) cmd_verify_archive "${2:?archive path required}" ;;
  restore-packages) cmd_restore_packages "${2:?archive path required}" ;;
  *) echo "usage: $0 {validate|stamp|prefix-complete|manifest [complete|incomplete]|check-state|verify-archive FILE|restore-packages FILE}" >&2; exit 2 ;;
esac

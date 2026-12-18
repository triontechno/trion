#!/usr/bin/env bash
# Offline tests for the CI helper scripts. No QEMU, no network, no container runtime.
#   - boot-stage analyser against synthetic serial logs (built from strings that exist
#     in the kernel, bootstrap and getty sources — NOT captured from a real boot)
#   - the full boot harness against a fake QEMU, covering pass / panic / hang / early exit
#   - package-cache stamping and validation on a synthetic recipe tree
#   - smart-logging behaviour (quiet success, bounded failure output, retries)
#
# Usage: .github/scripts/tests/run-tests.sh

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
FIX="$HERE/fixtures"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS=0 FAIL=0

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
expect_rc() { # DESC EXPECTED CMD...
  local desc="$1" want="$2" rc; shift 2
  "$@" >"$WORK/out.txt" 2>&1; rc=$?
  if ((rc == want)); then ok "$desc"; else bad "$desc (exit $rc, wanted $want)"; sed 's/^/       | /' "$WORK/out.txt" | head -n 15; fi
}
expect_grep() { # DESC PATTERN FILE
  if grep -qE -- "$2" "$3"; then ok "$1"; else bad "$1 (no match for: $2)"; sed 's/^/       | /' "$3" | head -n 15; fi
}
expect_no_grep() {
  if grep -qE -- "$2" "$3"; then bad "$1 (unexpected match for: $2)"; else ok "$1"; fi
}

BOOT="$SCRIPTS/qemu-boot-test.sh"

echo "== boot-stage analyser"
expect_rc "good boot passes" 0 "$BOOT" --analyze "$FIX/good-boot.log"
expect_rc "good boot passes with the Lex banner" 0 "$BOOT" --analyze "$FIX/good-boot-lex-banner.log"
expect_rc "kernel evidence implies firmware (inferred)" 0 "$BOOT" --analyze "$FIX/good-boot-no-firmware-marker.log"
expect_grep "inferred firmware is labelled as such" 'firmware=inferred' "$WORK/out.txt"
expect_rc "userspace daemon panic is a warning, not a failure" 0 "$BOOT" --analyze "$FIX/good-with-userspace-warning.log"
expect_rc "a daemon that faults is a warning, not a failure" 0 "$BOOT" --analyze "$FIX/good-with-userspace-exception.log"
expect_rc "kernel panic is fatal" 11 "$BOOT" --analyze "$FIX/kernel-panic.log"
expect_rc "init startup exhaustion is nonfatal" 10 "$BOOT" --analyze "$FIX/init-failure.log"
expect_grep "init startup exhaustion leaves userspace reached but operational stage missing" 'userspace=direct operational=missing' "$WORK/out.txt"
expect_no_grep "init startup exhaustion is not reported as fatal" '^fatal:' "$WORK/out.txt"
expect_rc "UEFI shell (no bootable image) is fatal" 11 "$BOOT" --analyze "$FIX/firmware-no-boot.log"
expect_rc "REAL OVMF output with no bootable image is fatal" 11 "$BOOT" --analyze "$FIX/real-ovmf-no-bootable-image.log"
expect_grep "real OVMF fallback to the EFI shell does not count as firmware loading the image" 'firmware=missing' "$WORK/out.txt"
expect_grep "fatal reason is printable text" 'fatal: .*(EFI Internal Shell|UEFI Interactive Shell)' "$WORK/out.txt"
expect_no_grep "fatal reason has no raw escape bytes" "$(printf '\033')" "$WORK/out.txt"
expect_rc "a failed first entry followed by a working entry is not fatal" 0 "$BOOT" --analyze "$FIX/firmware-fallthrough-good.log"
expect_rc "getty that cannot start login is fatal, not a prompt" 11 "$BOOT" --analyze "$FIX/getty-login-missing.log"
expect_rc "kernel reached but no operational state is not a pass" 10 "$BOOT" --analyze "$FIX/stalled-after-kernel.log"
# A bootstrap panic aborts with `ud2`, so the kernel reports an invalid-opcode exception
# in PID 0 and keeps dumping it: the run must end as a fatal failure, not a 900s timeout.
expect_rc "userspace panic before init is fatal" 11 "$BOOT" --analyze "$FIX/userspace-panic.log"
expect_grep "userspace panic is quoted as the reason" 'fatal: panicked at src/exec\.rs' "$WORK/out.txt"
expect_rc "a userspace exception in PID 0 is fatal" 11 "$BOOT" --analyze "$FIX/userspace-exception.log"
expect_grep "the exception names the dying process" 'fatal: .*NAME initfs' "$WORK/out.txt"
expect_rc "empty console is not a pass" 10 "$BOOT" --analyze "$FIX/empty.log"
expect_rc "login prompt before the kernel banner is not a pass" 10 "$BOOT" --analyze "$FIX/prompt-before-kernel.log"

echo "== boot harness with a fake QEMU"
FAKEBIN="$WORK/bin"; mkdir -p "$FAKEBIN" "$WORK/ovmf"
touch "$WORK/ovmf/OVMF_CODE_4M.fd" "$WORK/ovmf/OVMF_VARS_4M.fd"
head -c 4096 /dev/zero >"$WORK/image.img"
cat >"$FAKEBIN/fake-qemu" <<'EOF'
#!/usr/bin/env bash
# Minimal stand-in for qemu-system-x86_64: emulate a console, driven by FAKE_SCENARIO.
serial=""
for a in "$@"; do case "$a" in file:*) [[ -z "$serial" ]] && serial="${a#file:}" ;; esac; done
emit() { printf '%b' "$1" >>"$serial"; }
case "${FAKE_SCENARIO:?}" in
  pass) emit 'BdsDxe: starting Boot0001 "x"\r\nRedox OS starting...\r\n'; sleep 1
        emit 'bootstrap: starting initfs scheme\r\n'; sleep 1; emit 'redox login: '; sleep 60 ;;
  panic) emit 'Redox OS starting...\r\nKERNEL PANIC: boom\r\n'; sleep 60 ;;
  hang) emit 'Redox OS starting...\r\n'; sleep 60 ;;
  # A boot stuck re-dumping a fault fills the disk; the harness must cap the log.
  overflow) emit 'Redox OS starting...\r\n'; emit "$(head -c 2097152 /dev/zero | tr '\0' 'x')"; sleep 60 ;;
  exit) emit 'Redox OS starting...\r\n'; sleep 1; exit 3 ;;
  silent) sleep 60 ;;
esac
EOF
chmod +x "$FAKEBIN/fake-qemu"
run_harness() { # SCENARIO EXTRA_ARGS...
  local sc="$1"; shift
  FAKE_SCENARIO="$sc" QEMU_BIN="$FAKEBIN/fake-qemu" OVMF_DIRS="$WORK/ovmf" \
    "$BOOT" --name "t-$sc" --iso "$WORK/image.img" --outdir "$WORK/out-$sc" "$@"
}
expect_rc "harness: complete boot passes and stops QEMU early" 0 run_harness pass --timeout 30
expect_grep "harness: pass is announced" 'PASS in' "$WORK/out.txt"
expect_rc "harness: kernel panic detected" 11 run_harness panic --timeout 30
expect_grep "harness: panic output is quoted" 'KERNEL PANIC' "$WORK/out.txt"
expect_rc "harness: timeout reports stage missing" 10 run_harness hang --timeout 8
expect_grep "harness: timeout names the last stage" 'last stage reached: (firmware|kernel)' "$WORK/out.txt"
expect_rc "harness: early QEMU exit detected" 13 run_harness exit --timeout 30
expect_rc "harness: silent console declared hung" 14 run_harness silent --timeout 40 --stall 5
expect_rc "harness: runaway serial log is capped" 15 run_harness overflow --timeout 30 --max-serial-mb 1
expect_grep "harness: overflow is reported" 'serial log exceeded 1MB' "$WORK/out.txt"
expect_grep "harness: result.json written" '"status":"pass"' "$WORK/out-pass/result.json"
expect_rc "harness: refuses to run without an image" 12 env QEMU_BIN="$FAKEBIN/fake-qemu" OVMF_DIRS="$WORK/ovmf" "$BOOT" --name x --iso "$WORK/none.img"

echo "== package cache stamping and validation"
PKG="$SCRIPTS/ci-pkg-cache.sh"
REPO="$WORK/repo"; mkdir -p "$REPO"
mk_recipe() { # name source_ident
  local d="$REPO/build/recipes/cat/$1/target/x86_64-unknown-redox"
  mkdir -p "$d/stage" "$(dirname "$d")/.."
  echo "[source]" >"$REPO/build/recipes/cat/$1/recipe.toml"
  printf 'source_identifier = "%s"\npatch_identifier = "p"\n' "$2" >"$d/source_info.toml"
  echo pkgar >"$d/stage.pkgar"; echo meta >"$d/stage.toml"; echo files >"$d/stage.files"; echo deps >"$d/auto_deps.toml"
}
mkdir -p "$REPO/build/build"; echo key >"$REPO/build/build/id_ed25519.pub.toml"; echo sec >"$REPO/build/build/id_ed25519.toml"
mk_recipe alpha aaa111; mk_recipe beta bbb222
export GITHUB_WORKSPACE="$REPO" TOOLCHAIN_FP=tc1 TOOLS_FP=tl1 CI_LOG_DIR="$WORK/logs"
expect_rc "stamp completed packages" 0 "$PKG" stamp
expect_grep "stamp counts both packages" 'stamped 2' "$WORK/out.txt"
old=$(( $(date +%s) - 86400 )); touch -d "@$old" "$REPO"/build/recipes/cat/*/target/*/stage.pkgar
expect_rc "validate keeps unchanged packages" 0 "$PKG" validate
expect_grep "validate reports 2 reusable" '2 reusable, 0 changed' "$WORK/out.txt"
newer=$(find "$REPO/build/recipes/cat/alpha/target" -name stage.pkgar -newermt "@$((old + 3600))" | wc -l)
[[ "$newer" == 1 ]] && ok "reusable package is marked current" || bad "reusable package was not touched"
# source of beta changes -> must be rebuilt, alpha stays
printf 'source_identifier = "bbb999"\npatch_identifier = "p"\n' >"$REPO/build/recipes/cat/beta/target/x86_64-unknown-redox/source_info.toml"
expect_rc "validate drops a package whose source changed" 0 "$PKG" validate
expect_grep "validate reports the changed package" '1 reusable, 1 changed' "$WORK/out.txt"
[[ ! -e "$REPO/build/recipes/cat/beta/target/x86_64-unknown-redox/stage.pkgar" ]] && ok "stale outputs removed" || bad "stale outputs remain"
[[ -e "$REPO/build/recipes/cat/alpha/target/x86_64-unknown-redox/stage.pkgar" ]] && ok "unchanged package kept" || bad "unchanged package removed"
# recipe.toml change
echo "# edited" >>"$REPO/build/recipes/cat/alpha/recipe.toml"
expect_rc "validate drops a package whose recipe changed" 0 "$PKG" validate
[[ ! -e "$REPO/build/recipes/cat/alpha/target/x86_64-unknown-redox/stage.pkgar" ]] && ok "recipe change forces rebuild" || bad "recipe change ignored"
# signing key / toolchain change invalidates everything
mk_recipe gamma ggg; "$PKG" stamp >/dev/null 2>&1
TOOLCHAIN_FP=tc2 "$PKG" validate >"$WORK/out.txt" 2>&1
expect_grep "toolchain change invalidates packages" '0 reusable, 1 changed' "$WORK/out.txt"
mk_recipe delta ddd; "$PKG" stamp >/dev/null 2>&1; echo newkey >"$REPO/build/build/id_ed25519.pub.toml"
"$PKG" validate >"$WORK/out.txt" 2>&1
expect_grep "signing key change invalidates packages" '0 reusable, 1 changed' "$WORK/out.txt"
# recipes built from the repo's own src/ tree: cook records a constant "local_source" identity
mkdir -p "$REPO/src/base"; echo v1 >"$REPO/src/base/lib.rs"
mk_recipe localpkg local_source; printf '[source]\npath = "src/base"\n' >"$REPO/build/recipes/cat/localpkg/recipe.toml"
"$PKG" stamp >/dev/null 2>&1
"$PKG" validate >"$WORK/out.txt" 2>&1
expect_grep "src-based package reusable while src is unchanged" '1 reusable' "$WORK/out.txt"
[[ -e "$REPO/build/recipes/cat/localpkg/target/x86_64-unknown-redox/stage.pkgar" ]] && ok "unchanged src keeps package" || bad "src-based package wrongly dropped"
echo v2 >"$REPO/src/base/lib.rs"
"$PKG" validate >"$WORK/out.txt" 2>&1
expect_grep "edit under src/ invalidates src-based package" '0 reusable, 1 changed' "$WORK/out.txt"
# unstamped (e.g. restored from an older cache layout) is rebuilt, never trusted
mk_recipe eps eee
"$PKG" validate >"$WORK/out.txt" 2>&1
expect_grep "unstamped package is not trusted" '1 unstamped' "$WORK/out.txt"
# not yet fetched in this run -> left alone
rm -f "$REPO/build/recipes/cat/eps/target/x86_64-unknown-redox/source_info.toml"
mk_recipe zeta zzz; "$PKG" stamp >/dev/null 2>&1; rm "$REPO/build/recipes/cat/zeta/target/x86_64-unknown-redox/source_info.toml"
"$PKG" validate >"$WORK/out.txt" 2>&1
expect_grep "recipes not fetched yet are deferred, not deleted" '1 not fetched yet' "$WORK/out.txt"
[[ -e "$REPO/build/recipes/cat/zeta/target/x86_64-unknown-redox/stage.pkgar" ]] && ok "deferred package kept" || bad "deferred package deleted"

echo "== archive verification"
mkdir -p "$WORK/arch/build/repo"; echo x >"$WORK/arch/build/repo/a.pkgar"
if command -v zstd >/dev/null; then
  (cd "$WORK/arch" && tar -cf - build | zstd -q -o "$WORK/good.tar.zst")
  expect_rc "valid archive accepted" 0 "$PKG" verify-archive "$WORK/good.tar.zst"
  head -c 100 "$WORK/good.tar.zst" >"$WORK/trunc.tar.zst"
  expect_rc "truncated archive rejected" 1 "$PKG" verify-archive "$WORK/trunc.tar.zst"
  (cd "$WORK/arch" && tar -cf - --transform='s|^build|../escape|' build 2>/dev/null | zstd -q -o "$WORK/evil.tar.zst")
  expect_rc "archive with parent-relative paths rejected" 1 "$PKG" verify-archive "$WORK/evil.tar.zst"
else
  echo "  skip zstd not installed"
fi
expect_rc "missing archive rejected" 1 "$PKG" verify-archive "$WORK/none.tar.zst"

echo "== compiled-state manifests and isolated restore"
RESTORE_SOURCE="$WORK/restore-source"
RESTORE_DEST="$WORK/restore-dest"
mkdir -p "$RESTORE_SOURCE/build/repo" \
  "$RESTORE_SOURCE/build/build/x86_64/desktop" \
  "$RESTORE_SOURCE/build/build/x86_64/installer" \
  "$RESTORE_SOURCE/build/recipes/cat/pkg/target/x86_64-unknown-redox" \
  "$RESTORE_DEST/build/repo" \
  "$RESTORE_DEST/build/build" \
  "$RESTORE_DEST/build/recipes/cat/pkg/target/x86_64-unknown-redox"
printf 'archive-package' >"$RESTORE_SOURCE/build/repo/pkg.pkgar"
printf 'public-key' >"$RESTORE_SOURCE/build/build/id_ed25519.pub.toml"
# The downloadable package artifact intentionally excludes the private signing key.
printf 'stale-private-key' >"$RESTORE_DEST/build/build/id_ed25519.toml"
touch "$RESTORE_SOURCE/build/build/x86_64/desktop/repo.tag"
touch "$RESTORE_SOURCE/build/build/x86_64/installer/repo.tag"
printf 'stage' >"$RESTORE_SOURCE/build/recipes/cat/pkg/target/x86_64-unknown-redox/stage.pkgar"
printf 'meta' >"$RESTORE_SOURCE/build/recipes/cat/pkg/target/x86_64-unknown-redox/stage.toml"
printf 'stamp' >"$RESTORE_SOURCE/build/recipes/cat/pkg/target/x86_64-unknown-redox/ci-inputs.sha256"
{
  echo 'state=complete'
  echo 'commit=test-commit'
  echo 'toolchain_fp=tc1'
  echo 'tools_fp=tl1'
  echo 'recipes_fp=rf1'
  echo "signing_key_sha256=$(sha256sum "$RESTORE_SOURCE/build/build/id_ed25519.pub.toml" | cut -d' ' -f1)"
  echo 'packages=1'
} >"$RESTORE_SOURCE/build/ci-state.txt"
(cd "$RESTORE_SOURCE" && tar -cf - build | zstd -q -o "$WORK/compiled.tar.zst")
printf 'stale' >"$RESTORE_DEST/build/repo/stale.pkgar"
printf 'stale-stage' >"$RESTORE_DEST/build/recipes/cat/pkg/target/x86_64-unknown-redox/stale.pkgar"
GITHUB_WORKSPACE="$RESTORE_DEST" TOOLCHAIN_FP=tc1 TOOLS_FP=tl1 \
  "$PKG" restore-packages "$WORK/compiled.tar.zst" >"$WORK/restore.txt" 2>&1
restore_rc=$?
if ((restore_rc == 0)); then
  ok "restore command returns success"
  ok "package archive restores independently of a separate toolchain-prefix archive"
else
  bad "restore command failed (exit $restore_rc)"
  sed 's/^/       | /' "$WORK/restore.txt" | tail -n 60
fi
[[ ! -e "$RESTORE_DEST/build/repo/stale.pkgar" ]] && ok "restore removes packages from the old cache generation" || bad "stale package remained"
[[ -f "$RESTORE_DEST/build/repo/pkg.pkgar" ]] && ok "restore promotes the staged repository" || bad "staged repository not promoted"
[[ -f "$RESTORE_DEST/build/recipes/cat/pkg/target/x86_64-unknown-redox/stage.pkgar" ]] && ok "restore promotes package outputs" || bad "package outputs not promoted"
[[ -f "$RESTORE_DEST/build/ci-state.txt" ]] && ok "restore carries the verified state manifest" || bad "state manifest not promoted"
[[ ! -e "$RESTORE_DEST/build/build/id_ed25519.toml" ]] && ok "restore never promotes or retains a private signing key from an artifact" || bad "private signing key survived artifact restore"
GITHUB_WORKSPACE="$RESTORE_DEST" TOOLCHAIN_FP=tc1 TOOLS_FP=tl1 \
  "$PKG" check-state >"$WORK/strict-state.txt" 2>&1
strict_state_rc=$?
if ((strict_state_rc == 0)); then ok "strict manifest check accepts public-key-only ISO state"; else
  bad "strict state check rejected a complete public-key-only package set"
  sed 's/^/       | /' "$WORK/strict-state.txt" | tail -n 20
fi
expect_rc "compile-capable state requires the private key in the runner cache" 1 env GITHUB_WORKSPACE="$RESTORE_DEST" TOOLCHAIN_FP=tc1 TOOLS_FP=tl1 REQUIRE_SIGNING_PRIVATE_KEY=1 "$PKG" check-state
expect_grep "private-key requirement is explicit" 'private key is missing' "$WORK/out.txt"
LEGACY_SOURCE="$WORK/legacy-source"
mkdir -p "$LEGACY_SOURCE/build/repo" \
  "$LEGACY_SOURCE/build/build/x86_64/desktop" \
  "$LEGACY_SOURCE/build/build/x86_64/installer" \
  "$LEGACY_SOURCE/build/recipes/cat/pkg/target/x86_64-unknown-redox"
printf 'legacy-package' >"$LEGACY_SOURCE/build/repo/legacy-package.pkgar"
touch "$LEGACY_SOURCE/build/build/x86_64/desktop/repo.tag"
touch "$LEGACY_SOURCE/build/build/x86_64/installer/repo.tag"
printf 'legacy-stage' >"$LEGACY_SOURCE/build/recipes/cat/pkg/target/x86_64-unknown-redox/stage.pkgar"
(cd "$LEGACY_SOURCE" && tar -cf - build | zstd -q -o "$WORK/legacy.tar.zst")
mkdir -p "$RESTORE_DEST/build/build"
printf 'legacy-public-key' >"$RESTORE_DEST/build/build/id_ed25519.pub.toml"
printf 'legacy-private-key' >"$RESTORE_DEST/build/build/id_ed25519.toml"
printf 'stale' >"$RESTORE_DEST/build/repo/legacy-stale.pkgar"
GITHUB_WORKSPACE="$RESTORE_DEST" TOOLCHAIN_FP=tc1 TOOLS_FP=tl1 \
  "$PKG" restore-packages "$WORK/legacy.tar.zst" >"$WORK/legacy.txt" 2>&1
[[ -f "$RESTORE_DEST/build/repo/legacy-package.pkgar" ]] && ok "legacy archive is reused with separately restored signing key" || bad "legacy package archive was not restored"
[[ ! -e "$RESTORE_DEST/build/repo/legacy-stale.pkgar" ]] && ok "legacy restore replaces rather than overlays old packages" || bad "old package survived legacy restore"
[[ ! -e "$RESTORE_DEST/build/ci-state.txt" ]] && ok "legacy restore does not invent provenance metadata" || bad "legacy restore fabricated a state manifest"
[[ -f "$RESTORE_DEST/build/build/id_ed25519.pub.toml" ]] && ok "legacy signing public key survives archive promotion" || bad "legacy signing public key was removed"
[[ ! -e "$RESTORE_DEST/build/build/id_ed25519.toml" ]] && ok "legacy ISO restore discards an unrelated private key" || bad "stale private signing key survived legacy restore"
GITHUB_WORKSPACE="$RESTORE_DEST" ALLOW_STALE_CACHE=1 TOOLCHAIN_FP=tc2 TOOLS_FP=tl1 \
  "$PKG" check-state >"$WORK/legacy-state.txt" 2>&1
expect_grep "legacy package set passes structural state checks" 'frozen cache reuse' "$WORK/legacy-state.txt"
GITHUB_WORKSPACE="$RESTORE_DEST" TOOLCHAIN_FP=tc2 TOOLS_FP=tl1 \
  "$PKG" restore-packages "$WORK/compiled.tar.zst" >"$WORK/mismatch.txt" 2>&1
[[ -f "$RESTORE_DEST/build/repo/pkg.pkgar" ]] && ok "complete archive is reused across toolchain fingerprint changes" || bad "mismatched-fingerprint archive was not restored"
[[ ! -e "$RESTORE_DEST/build/repo/legacy-package.pkgar" ]] && ok "new selected package set replaces legacy packages" || bad "old legacy package survived replacement"

echo "== package seed selection"
SEED="$SCRIPTS/ci-select-seed.sh"
SEEDS="$WORK/seeds"; mkdir -p "$SEEDS/200" "$SEEDS/100" "$SEEDS/300"
cat >"$SEEDS/runs.json" <<'EOF'
{"workflow_runs":[{"id":200},{"id":100},{"id":300}]}
EOF
printf '{"artifacts":[{"name":"lex-compiled-packages","id":11},{"name":"lex-iso-metadata","id":12},{"name":"lex-toolchain-prefix","id":13}]}' >"$SEEDS/200/artifacts.json"
printf '{"artifacts":[{"name":"lex-compiled-packages","id":21},{"name":"lex-iso-metadata","id":22},{"name":"lex-toolchain-prefix","id":23}]}' >"$SEEDS/100/artifacts.json"
# 300 has packages but no metadata artifact: it can never be a seed.
printf '{"artifacts":[{"name":"lex-compiled-packages","id":31}]}' >"$SEEDS/300/artifacts.json"
printf 'Toolchain fingerprint: tcNew\nHost tools fingerprint: tlNew\nRecipes fingerprint: rfNew\n' >"$SEEDS/200/BUILD-INFO.txt"
printf 'Toolchain fingerprint: tcOld\nHost tools fingerprint: tlOld\nRecipes fingerprint: rfOld\n' >"$SEEDS/100/BUILD-INFO.txt"
select_seed() { # select_seed ENV... -- runs the selector with the offline fixtures
  env REPO=triontechno/trion CURRENT_RUN_ID=999 TOOLCHAIN_FP=tcNew TOOLS_FP=tlNew \
    RECIPES_FP=rfNew SEED_RUNS_JSON="$SEEDS/runs.json" SEED_ARTIFACTS_DIR="$SEEDS" GH_BIN=/bin/false \
    GITHUB_OUTPUT="$WORK/seed-out.txt" "$@" "$SEED" >"$WORK/out.txt" 2>&1
}
: >"$WORK/seed-out.txt"
expect_rc "seed: newest compatible run is selected automatically" 0 select_seed
expect_grep "seed: matching recipes reuse the frozen package set" '^mode=iso$' "$WORK/seed-out.txt"
expect_grep "seed: the selected run id is reported" '^run_id=200$' "$WORK/seed-out.txt"

# A package archive from an ISO-only run may be complete while that run has no
# toolchain-prefix artifact. It must not be selected as an artifact seed on a cache miss.
PREFIX="$WORK/prefix"; mkdir -p "$PREFIX/900" "$PREFIX/800"
printf '{"workflow_runs":[{"id":900,"conclusion":"success"},{"id":800,"conclusion":"success"}]}' >"$PREFIX/runs.json"
printf '{"artifacts":[{"name":"lex-compiled-packages","id":91},{"name":"lex-iso-metadata","id":92}]}' >"$PREFIX/900/artifacts.json"
printf '{"artifacts":[{"name":"lex-compiled-packages","id":81},{"name":"lex-iso-metadata","id":82},{"name":"lex-toolchain-prefix","id":83}]}' >"$PREFIX/800/artifacts.json"
for id in 900 800; do
  printf 'Toolchain fingerprint: tcNew\nHost tools fingerprint: tlNew\nRecipes fingerprint: rfNew\n' >"$PREFIX/$id/BUILD-INFO.txt"
done
select_prefix() {
  env REPO=triontechno/trion CURRENT_RUN_ID=999 TOOLCHAIN_FP=tcNew TOOLS_FP=tlNew \
    RECIPES_FP=rfNew SEED_RUNS_JSON="$PREFIX/runs.json" SEED_ARTIFACTS_DIR="$PREFIX" GH_BIN=/bin/false \
    GITHUB_OUTPUT="$WORK/seed-out.txt" "$@" "$SEED" >"$WORK/out.txt" 2>&1
}
: >"$WORK/seed-out.txt"
expect_rc "seed: missing toolchain artifact falls back instead of failing restore" 0 select_prefix
expect_grep "seed: incomplete newest seed is skipped" '^run_id=800$' "$WORK/seed-out.txt"
expect_grep "seed: missing prefix reason is explicit" 'no toolchain-prefix artifact' "$WORK/out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: changed recipe set downgrades to incremental compile" 0 select_seed RECIPES_FP=rfChanged
expect_grep "seed: changed recipes compile only stale packages" '^mode=both$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: host-tools mismatch still reuses packages" 0 select_seed TOOLS_FP=tlChanged
expect_grep "seed: host-tools mismatch downgrades to incremental compile" '^mode=both$' "$WORK/seed-out.txt"
expect_grep "seed: host-tools mismatch still selects the run" '^run_id=200$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: explicit host-tools mismatch is accepted" 0 select_seed INPUT_RUN_ID=200 TOOLS_FP=tlChanged
expect_grep "seed: explicit host-tools mismatch uses the run" '^run_id=200$' "$WORK/seed-out.txt"
expect_grep "seed: explicit host-tools mismatch rebuilds incrementally" '^mode=both$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: a foreign toolchain is never accepted" 0 select_seed TOOLCHAIN_FP=tcOther TOOLS_FP=tlOther
expect_grep "seed: no compatible run means a full compile" '^mode=both$' "$WORK/seed-out.txt"
expect_grep "seed: no compatible run reports no seed" '^run_id=$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: explicit run id is honoured" 0 select_seed INPUT_RUN_ID=200
expect_grep "seed: explicit run id is used" '^run_id=200$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: incompatible explicit run id fails loudly" 1 select_seed INPUT_RUN_ID=100
expect_grep "seed: incompatible explicit run id names the reason" 'fingerprint mismatch' "$WORK/out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: compile-only mode needs no seed" 0 select_seed INPUT_MODE=compile
expect_grep "seed: compile-only mode is reported" '^mode=compile$' "$WORK/seed-out.txt"

# Default seed prefers a fully green run over a newer compatible run that failed.
GREEN="$WORK/green"; mkdir -p "$GREEN/400" "$GREEN/350"
printf '{"workflow_runs":[{"id":400,"conclusion":"failure"},{"id":350,"conclusion":"success"}]}' >"$GREEN/runs.json"
for id in 400 350; do
  printf '{"artifacts":[{"name":"lex-compiled-packages","id":1},{"name":"lex-iso-metadata","id":2},{"name":"lex-toolchain-prefix","id":3}]}' >"$GREEN/$id/artifacts.json"
  printf 'Toolchain fingerprint: tcNew\nHost tools fingerprint: tlNew\nRecipes fingerprint: rfNew\n' >"$GREEN/$id/BUILD-INFO.txt"
done
select_green() {
  env REPO=triontechno/trion CURRENT_RUN_ID=999 TOOLCHAIN_FP=tcNew TOOLS_FP=tlNew \
    RECIPES_FP=rfNew SEED_RUNS_JSON="$GREEN/runs.json" SEED_ARTIFACTS_DIR="$GREEN" GH_BIN=/bin/false \
    GITHUB_OUTPUT="$WORK/seed-out.txt" "$@" "$SEED" >"$WORK/out.txt" 2>&1
}
: >"$WORK/seed-out.txt"
expect_rc "seed: a fully green run is preferred" 0 select_green
expect_grep "seed: the older green run beats the newer failed run" '^run_id=350$' "$WORK/seed-out.txt"
expect_grep "seed: the green run is reported as such" 'latest fully green run' "$WORK/seed-out.txt"
printf '{"workflow_runs":[{"id":400,"conclusion":"failure"},{"id":350,"conclusion":"cancelled"}]}' >"$GREEN/runs.json"
: >"$WORK/seed-out.txt"
expect_rc "seed: with no green run the newest compatible run is used" 0 select_green
expect_grep "seed: fallback picks the newest compatible run" '^run_id=400$' "$WORK/seed-out.txt"
expect_grep "seed: fallback to a non-green run is announced" 'no fully green run' "$WORK/out.txt"

echo "== package release cache"
REL="$WORK/release"; mkdir -p "$REL/assets" "$WORK/relbin"
cat >"$WORK/relbin/gh" <<'STUB'
#!/usr/bin/env bash
# Minimal offline stand-in for `gh release ...`, backed by a directory ($STUB_RELEASE).
sub="$1 $2"; shift 2
tag="$1"; shift || true
case "$sub" in
  "release view")
    [[ -f "$STUB_RELEASE/exists" ]] || exit 1
    if [[ "$*" == *"--json assets"* ]]; then ls "$STUB_RELEASE/assets"; fi ;;
  "release create") touch "$STUB_RELEASE/exists" ;;
  "release upload")
    file="$1"; [[ -f "$STUB_RELEASE/exists" ]] || exit 1
    cp -f "$file" "$STUB_RELEASE/assets/$(basename "$file")" ;;
  "release download")
    pattern="" dir=""
    while (($#)); do case "$1" in --pattern) pattern="$2"; shift ;; --dir) dir="$2"; shift ;; esac; shift; done
    [[ -f "$STUB_RELEASE/assets/$pattern" ]] || exit 1
    cp -f "$STUB_RELEASE/assets/$pattern" "$dir/$pattern" ;;
  "release delete-asset") rm -f "$STUB_RELEASE/assets/$1" ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$WORK/relbin/gh"
rel() { env REPO=triontechno/trion GH_BIN="$WORK/relbin/gh" STUB_RELEASE="$REL" GH_TOKEN=x \
  TOOLCHAIN_FP=tcNew TOOLS_FP=tlNew RECIPES_FP=rfNew GITHUB_SHA=aaaa GITHUB_RUN_ID=7 "$@"; }
RELC="$SCRIPTS/ci-release-cache.sh"
printf 'packages-one' >"$WORK/pk1.tar.zst"
printf 'prefix-one' >"$WORK/tc1.tar.zst"
printf 'packages-two' >"$WORK/pk2.tar.zst"
expect_rc "release: no release means no manifest" 1 rel "$RELC" manifest
expect_rc "release: first publish creates the release" 0 rel "$RELC" publish "$WORK/pk1.tar.zst" "$WORK/tc1.tar.zst"
expect_rc "release: manifest is readable after publish" 0 rel "$RELC" manifest
rel "$RELC" manifest >"$WORK/manifest.json" 2>/dev/null
[[ "$(jq -r .toolchain_fp "$WORK/manifest.json")" == tcNew && "$(jq -r .toolchain.fingerprint "$WORK/manifest.json")" == tcNew ]] && ok "release: manifest records the fingerprints" || bad "release: manifest fingerprints wrong"
expect_rc "release: fetch downloads a verified package archive" 0 rel "$RELC" fetch packages "$WORK/dl"
[[ "$(cat "$WORK/dl/lex-compiled-packages.tar.zst")" == packages-one ]] && ok "release: fetched archive is the published one" || bad "release: fetched archive differs"
expect_rc "release: fetch downloads the toolchain asset" 0 rel "$RELC" fetch toolchain "$WORK/dl"
# Second publish without a toolchain keeps the compatible one and drops the superseded archive.
expect_rc "release: publish without a toolchain succeeds" 0 rel "$RELC" publish "$WORK/pk2.tar.zst"
[[ "$(rel "$RELC" manifest 2>/dev/null | jq -r '.toolchain.name')" == "$(jq -r .toolchain.name "$WORK/manifest.json")" ]] && ok "release: a compatible toolchain asset is kept" || bad "release: toolchain asset was lost"
[[ "$(ls "$REL/assets" | grep -c '^lex-compiled-packages-')" == 1 ]] && ok "release: the superseded package archive is deleted" || bad "release: stale package archive survived"
rel "$RELC" fetch packages "$WORK/dl2" >/dev/null 2>&1
[[ "$(cat "$WORK/dl2/lex-compiled-packages.tar.zst")" == packages-two ]] && ok "release: fetch returns the newest package set" || bad "release: fetch returned an old package set"
# A corrupted asset must never be restored.
asset="$(rel "$RELC" manifest 2>/dev/null | jq -r .packages.name)"
printf 'tampered' >"$REL/assets/$asset"
expect_rc "release: a tampered asset is rejected" 1 rel "$RELC" fetch packages "$WORK/dl3"
expect_grep "release: tampering names the sha256 check" 'sha256' "$WORK/out.txt"
expect_rc "release: usage error on unknown command" 2 rel "$RELC" frobnicate

# Seed selection prefers the release, but never across toolchains.
rel "$RELC" publish "$WORK/pk2.tar.zst" >/dev/null 2>&1
select_release() {
  env REPO=triontechno/trion CURRENT_RUN_ID=999 TOOLCHAIN_FP=tcNew TOOLS_FP=tlNew RECIPES_FP=rfNew \
    SEED_RUNS_JSON="$SEEDS/runs.json" SEED_ARTIFACTS_DIR="$SEEDS" GH_BIN="$WORK/relbin/gh" \
    STUB_RELEASE="$REL" GITHUB_OUTPUT="$WORK/seed-out.txt" GH_TOKEN=x "$@" "$SEED" >"$WORK/out.txt" 2>&1
}
: >"$WORK/seed-out.txt"
expect_rc "seed: the package release is used when it matches" 0 select_release
expect_grep "seed: a matching release is frozen" '^mode=iso$' "$WORK/seed-out.txt"
expect_grep "seed: the release seed is flagged" '^release=true$' "$WORK/seed-out.txt"
expect_grep "seed: the release beats run artifacts" '^source=package release$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: changed recipes rebuild incrementally from the release" 0 select_release RECIPES_FP=rfChanged
expect_grep "seed: changed recipes use mode=both on the release" '^mode=both$' "$WORK/seed-out.txt"
expect_grep "seed: changed recipes still seed from the release" '^release=true$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: a release from another toolchain is ignored" 0 select_release TOOLCHAIN_FP=tcOther TOOLS_FP=tlOther
expect_grep "seed: a foreign release is not used" '^release=false$' "$WORK/seed-out.txt"
: >"$WORK/seed-out.txt"
expect_rc "seed: an explicit run id still wins over the release" 0 select_release INPUT_RUN_ID=200
expect_grep "seed: the explicit run is used" '^run_id=200$' "$WORK/seed-out.txt"
expect_grep "seed: an explicit run is not flagged as the release" '^release=false$' "$WORK/seed-out.txt"

# The workflow must only let main publish, and only through the isolated job.
publish_wiring_check() {
  python3 - "$SCRIPTS/../workflows/lex-iso-builder.yml" <<'PY'
import re, sys

workflow = open(sys.argv[1]).read()
problems = []
head = workflow.split("\njobs:\n", 1)[0]
if not re.search(r"^permissions:\n  contents: read", head, re.MULTILINE):
    problems.append("workflow-level permissions are not read-only")
jobs = re.split(r"^  (?=[a-z][a-z-]*:\n)", workflow.split("\njobs:\n", 1)[1], flags=re.MULTILINE)
writers = [j.split(":", 1)[0] for j in jobs if "contents: write" in j]
if writers != ["publish-package-cache"]:
    problems.append(f"contents: write must belong to publish-package-cache only, found {writers}")
publish = next((j for j in jobs if j.startswith("publish-package-cache:")), "")
for needle in ("needs.validate.result == 'success'", "outputs.publish == 'true'"):
    if needle not in publish:
        problems.append(f"publish job is not gated on {needle}")
decision = workflow.split("- name: Decide whether to publish the package cache", 1)[1].split("- name: ", 1)[0]
if "refs/heads/main" not in decision:
    problems.append("publication is not restricted to main")
if "pull_request" in decision.replace("Pull requests never", ""):
    problems.append("publication decision mentions pull_request events")
if "secrets.LEX_PKG_SIGNING_KEY" not in workflow:
    problems.append("the signing key is not read from the LEX_PKG_SIGNING_KEY secret")
if "Compile all recipes" in workflow:
    problems.append("the old full-compile step is still present")
if problems:
    print("; ".join(problems))
    sys.exit(1)
PY
}
expect_rc "only the main-gated publish job can write the release" 0 publish_wiring_check

echo "== package cache path lists"
# actions/cache derives its version hash from the path list, so a path present in only one
# of the restore/save steps silently makes every saved cache unreachable.
cache_paths_check() {
  python3 - "$SCRIPTS/../workflows/lex-iso-builder.yml" <<'PY'
import re, sys

text = open(sys.argv[1]).read()
blocks = []
pattern = re.compile(r"^(?P<indent> *)path: \|\n(?P<body>(?:(?P=indent) +[^\n]*\n)*)", re.MULTILINE)
for match in pattern.finditer(text):
    lines = [line.strip() for line in match.group("body").splitlines() if line.strip()]
    if "build/repo" in lines:
        blocks.append(lines)
if len(blocks) != 2:
    print(f"expected 2 package cache path lists, found {len(blocks)}")
    sys.exit(1)
if blocks[0] != blocks[1]:
    print("restore and save path lists differ:")
    print("  restore:", blocks[0])
    print("  save:   ", blocks[1])
    sys.exit(1)
print(f"restore and save lists match ({len(blocks[0])} paths)")
PY
}
expect_rc "package cache restore and save path lists are identical" 0 cache_paths_check

# Compiled-package reuse is the default: the newest compatible run seeds every build, and
# a run that only assembles images republishes the set it reused, so the chain never falls
# back to an older compile and no run id is needed for ordinary pull requests.
seed_publish_check() {
  python3 - "$SCRIPTS/../workflows/lex-iso-builder.yml" <<'PY'
import sys

workflow = open(sys.argv[1]).read()
problems = []

def step(name):
    try:
        return workflow.split(f"- name: {name}", 1)[1].split("- name: ", 1)[0]
    except IndexError:
        problems.append(f"workflow has no step named {name!r}")
        return ""

pack = step("Package compiled packages and toolchain")
if "steps.reuse.outputs.mode == 'iso'" not in pack:
    problems.append("an assembled (mode=iso) run does not republish its package set")
if "check-state" not in pack:
    problems.append("the package set is published without verifying its state manifest")

preserve = step("Preserve compiled packages")
if "package-compiled.outcome == 'success'" not in preserve:
    problems.append("compiled packages are not preserved from the packaging step")

select = step("Select earlier run to reuse")
if "ci-select-seed.sh" not in select:
    problems.append("the run does not select a seed automatically")

if problems:
    print("; ".join(problems))
    sys.exit(1)
PY
}
expect_rc "assembled runs republish the package set they reused" 0 seed_publish_check

# mode=both must restore the seed package archive before validating and rebuilding stale
# packages; image creation must be blocked unless both integrity gates pass.
seed_restore_and_image_gate_check() {
  python3 - "$SCRIPTS/../workflows/lex-iso-builder.yml" <<'PY'
import sys
workflow = open(sys.argv[1]).read()
problems = []
def step(name):
    try:
        return workflow.split(f"- name: {name}", 1)[1].split("- name: ", 1)[0]
    except IndexError:
        problems.append(f"missing workflow step: {name}")
        return ""
for name in ("Restore compiled packages from an earlier run", "Restore existing compiled packages"):
    block = step(name)
    if "steps.reuse.outputs.mode != 'compile'" not in block:
        problems.append(f"{name} must restore package artifacts for both iso and incremental modes")
for name in ("Build Lex Live ISO", "Build Lex Installer ISO", "Build installed-system disk image"):
    block = step(name)
    for gate in ("steps.verify-state.outcome == 'success'", "steps.verify-signatures.outcome == 'success'"):
        if gate not in block:
            problems.append(f"{name} is not gated on {gate}")
for name, expected_id in (("Verify compiled state", "id: verify-state"), ("Verify all compiled package signatures", "id: verify-signatures")):
    if expected_id not in step(name):
        problems.append(f"{name} has no stable step id for downstream gating")
if problems:
    print("; ".join(problems))
    sys.exit(1)
PY
}
expect_rc "incremental restore is enabled and invalid package sets cannot produce ISOs" 0 seed_restore_and_image_gate_check

echo "== kernel/userspace ABI"
ROOT="$(cd "$SCRIPTS/../.." && pwd)"
RT_SRC="$ROOT/src/relibc/redox-rt/src"
KERNEL_RECIPE="$ROOT/build/recipes/core/kernel/recipe.toml"

# An unpinned upstream kernel is how the ISO came to boot a kernel that had dropped
# SYS_DUP2: bootstrap died with ENOSYS and no userspace ever started.
expect_grep "ISO kernel is pinned to a commit" '^rev = "[0-9a-f]{40}"$' "$KERNEL_RECIPE"
expect_no_grep "ISO kernel is not built from the unbuildable vendored tree" '^path = "src/kernel"' "$KERNEL_RECIPE"

# bootstrap links the vendored runtime, so every syscall it issues must exist in the
# kernel the ISO ships.
if [[ ! -d "$RT_SRC" ]]; then
  bad "vendored redox-rt source not found at $RT_SRC"
else
  dropped="$(grep -rhoE 'SYS_(DUP2|FSTAT|FLINK|FRENAME|UNLINKAT)' "$RT_SRC" | sort -u | tr '\n' ' ')"
  if [[ -z "${dropped// /}" ]]; then
    ok "vendored redox-rt issues no syscalls the ISO kernel dropped"
  else
    bad "vendored redox-rt still issues dropped syscalls: $dropped"
  fi

  # The kernel implements F_GETFL/F_SETFL/F_GET_SCHEMEID and answers every other fcntl
  # command with EINVAL; F_DUPFD must go through SYS_DUP_INTO and FD_CLOEXEC is tracked
  # in the userspace descriptor table. Sending either one to the kernel killed bootstrap
  # before userspace started ("failed to open proc scheme socket").
  fcntl_abi_check() {
    python3 - "$RT_SRC/sys.rs" <<'PY'
import re, sys

source = open(sys.argv[1]).read()
body = source.split("pub fn fcntl(", 1)[1].split("\n}\n", 1)[0]
start = body.index("if cmd == syscall::F_DUPFD")
dupfd = body[start:body.index("if cmd == syscall::F_GETFD")]
problems = []
if "SYS_DUP_INTO" not in dupfd:
    problems.append("F_DUPFD does not duplicate through SYS_DUP_INTO")
if "syscall3(syscall::SYS_FCNTL" in dupfd:
    problems.append("F_DUPFD is still sent to the kernel as SYS_FCNTL")
if "add_posix_at_least" not in dupfd:
    problems.append("F_DUPFD ignores its minimum descriptor argument")
setfd = body[body.index("if cmd == syscall::F_SETFD"):]
setfd = setfd.split("return Ok(0);", 1)[0]
if "syscall3(syscall::SYS_FCNTL" in setfd:
    problems.append("F_SETFD is still sent to the kernel as SYS_FCNTL")
if not re.search(r"syscall::syscall3\(syscall::SYS_FCNTL, fd, cmd, arg\)", body):
    problems.append("the pass-through fcntl command is missing")
if problems:
    print("; ".join(problems))
    sys.exit(1)
PY
  }
  expect_rc "fcntl only sends the kernel commands it implements" 0 fcntl_abi_check
fi

echo "== smart logging"
# shellcheck source=../ci-lib.sh
(
  export CI_LOG_DIR="$WORK/lg"; source "$SCRIPTS/ci-lib.sh"
  noisy_ok() { for i in $(seq 1 500); do echo "   Compiling crate$i v1.0.$i"; echo "INFO downloading $i"; done; echo "warning: unused import foo"; }
  noisy_fail() { for i in $(seq 1 500); do echo "   Compiling crate$i v1.0.$i"; done; echo "error[E0432]: unresolved import bar"; echo "ld: undefined reference to baz"; return 2; }
  ci_run "quiet-ok" noisy_ok >"$WORK/ok.txt" 2>&1
  ci_run "loud-fail" noisy_fail >"$WORK/fail.txt" 2>&1
  CI_RETRIES=3 CI_RETRY_DELAY=0 ci_run "flaky" bash -c 'f='"$WORK"'/flaky.n; n=$(cat $f 2>/dev/null || echo 0); echo $((n+1)) >$f; [ $n -ge 2 ]' >"$WORK/retry.txt" 2>&1
)
expect_no_grep "success output has no Compiling lines" 'Compiling' "$WORK/ok.txt"
expect_no_grep "success output has no INFO lines" '^INFO' "$WORK/ok.txt"
expect_grep "success keeps the warning" 'unused import foo' "$WORK/ok.txt"
[[ "$(wc -l <"$WORK/ok.txt")" -le 4 ]] && ok "success output is under 4 lines" || bad "success output too long: $(wc -l <"$WORK/ok.txt")"
expect_grep "failure shows the real error" 'unresolved import bar' "$WORK/fail.txt"
expect_grep "failure shows the linker error" 'undefined reference to baz' "$WORK/fail.txt"
expect_no_grep "failure excerpt omits Compiling noise" 'Compiling' "$WORK/fail.txt"
[[ "$(wc -l <"$WORK/fail.txt")" -le 60 ]] && ok "failure excerpt is bounded (<=60 lines)" || bad "failure excerpt too long: $(wc -l <"$WORK/fail.txt")"
expect_grep "retries are announced and eventually succeed" 'ok \(' "$WORK/retry.txt"
[[ -s "$WORK/lg/loud-fail.log" ]] && grep -q 'Compiling crate500' "$WORK/lg/loud-fail.log" && ok "full output is still captured to the log file" || bad "full log not captured"
(
  export CI_LOG_DIR="$WORK/progress-lg" CI_HEARTBEAT_SECONDS=1
  source "$SCRIPTS/ci-lib.sh"
  slow_recipes() {
    echo 'cook alpha - successful'
    sleep 2.5
    echo 'cook beta - successful'
    sleep 2.5
  }
  CI_PROGRESS_TOTAL=2 ci_run "progress-test" slow_recipes >"$WORK/progress.txt" 2>&1
)
expect_grep "heartbeat reports completed recipe count" 'recipes 1/2 complete' "$WORK/progress.txt"
expect_grep "heartbeat advances when another recipe completes" 'recipes 2/2 complete' "$WORK/progress.txt"
expect_grep "heartbeat names the last completed recipe" 'last completed: alpha' "$WORK/progress.txt"

echo
echo "== TRION capability schema agreement (capd publisher vs cap-check validator)"
# trion-cap-check panics (invalid opcode) at boot when a report header differs from what
# trion-capd publishes, which the UEFI gate then reports as a failed service. Keep them in step.
for header in TRION-CAPABILITIES TRION-ADAPTIVE-POLICY TRION-HARDWARE-EVIDENCE; do
  published=""
  for src in "$SCRIPTS/../../src/base/trion-capd/src/main.rs" "$SCRIPTS/../../ternary/platform/src/lib.rs"; do
    v="$(grep -oE "\"$header [0-9]+" "$src" | head -n 1 | grep -oE '[0-9]+$' || true)"
    [[ -n "$v" ]] && published="$v"
  done
  checked="$(grep -oE "starts_with\(\"$header [0-9]+" "$SCRIPTS/../../src/base/trion-cap-check/src/main.rs" | grep -oE '[0-9]+$' || true)"
  if [[ -n "$published" && "$published" == "$checked" ]]; then ok "$header schema version $published agrees"; else bad "$header schema mismatch (published=${published:-none} checked=${checked:-none})"; fi
done

echo
echo "passed: $PASS  failed: $FAIL"
((FAIL == 0))

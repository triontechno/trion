#!/usr/bin/env bash
# UEFI boot validation for Lex images under QEMU.
#
# A QEMU process that merely starts proves nothing. This harness boots the image
# headless under OVMF (UEFI), follows the serial console, and only reports success
# when every boot stage has been observed in order:
#
#   firmware     UEFI firmware (OVMF) found and started the image's bootloader
#   kernel       the Redox kernel is running      ("Redox OS starting...")
#   userspace    init has mounted the initfs/root namespace (legacy bootstrap marker or
#                current "init: switchroot" marker)
#   operational  init reached its console target; a login prompt appears on the
#                serial console served by getty
#
# It fails fast and distinctly on kernel panics, firmware boot failures, a QEMU
# that exits early (reboot/triple fault), a console that stops producing output,
# and an overall timeout.
#
# Usage:
#   qemu-boot-test.sh --name NAME (--iso FILE | --disk FILE) [options]
#   qemu-boot-test.sh --analyze SERIAL_LOG          (no QEMU; analyse a captured log)
#
# Options:
#   --attach nvme|cdrom   how an --iso is attached (default nvme, the upstream
#                         `make qemu live=yes` convention for Redox live images)
#   --extra-disk FILE     attach an additional blank target disk (installer tests)
#   --timeout SEC         overall limit            (default 900)
#   --stall SEC           max seconds without new serial output before the boot is
#                         declared hung            (default 600)
#   --memory MB           guest memory             (default 4096)
#   --max-serial-mb MB    stop the boot when the serial log exceeds MB (default 64);
#                         a boot stuck in an exception loop otherwise fills the disk
#   --outdir DIR          where logs and result.json are written (default ./qemu-out)
#
# Exit codes: 0 pass | 10 stage missing at timeout | 11 fatal boot failure detected
#             12 setup error | 13 QEMU exited before the boot completed | 14 console hung
#             15 serial log exceeded --max-serial-mb

set -uo pipefail

# ---- boot-stage definitions: the only place that knows what the console looks like ----
# OVMF logs "BdsDxe: starting BootNNNN ..." for the entry it launches. The built-in EFI
# shell is what OVMF falls back to when nothing bootable was found, so it is excluded.
RE_FIRMWARE='BdsDxe: starting Boot[0-9A-Fa-f]{4}|(Redox|Lex)( OS)? [Bb]oot ?loader'
RE_FIRMWARE_EXCLUDE='EFI Internal Shell'
RE_KERNEL='(Redox|Lex) OS starting\.\.\.'
RE_USERSPACE='bootstrap: (starting initfs scheme|namespace scheme start)|init: switchroot to /scheme/initfs|init: switchroot to /usr /etc'
RE_OPERATIONAL='(^|[^[:alnum:]_])login:'
# Any of these, at any time, means the boot has failed.
# "BdsDxe: failed to load" alone is not fatal: firmware tries the next boot entry. Landing
# in the EFI shell means every entry failed.
# An unhandled exception in PID 0 (bootstrap/initfs) means userspace died before init ran;
# the kernel reports that as a register dump, not as a "KERNEL PANIC" line. A Rust panic in
# that process aborts with `ud2`, so the dump follows an invalid-opcode exception. A daemon
# that crashes the same way is not fatal, which is why the dying process name is matched.
# FIX B: Removed "init: .*exhausted its startup attempts" as it is a survivable weak dependency failure.
RE_FATAL='KERNEL PANIC|Double fault|panicked at src/(exec|initfs)\.rs|EXCEPTION RAISED.*NAME \[?(initfs|bootstrap)\]?|failed to populate fds|No bootable (device|option)|BdsDxe: starting Boot[0-9A-Fa-f]{4} "EFI Internal Shell"|UEFI Interactive Shell|Failed to (load|start) image|getty: failed to execute login|bootstrap: .*(panicked|failed)|UNHANDLED EXCEPTION.*NAME \[bootstrap\]'
# Reported as warnings (bounded), never fatal on their own.
RE_WARN='panicked at|[^[:alnum:]_](error|failed|failure)[^[:alnum:]_]'

# FIX C: Increased STALL from 300 to 600 seconds to accommodate slow TCG serial console output
NAME="" ISO="" DISK="" EXTRA_DISK="" ATTACH="nvme" TIMEOUT=900 STALL=600 MEMORY=4096
OUTDIR="./qemu-out" ANALYZE="" QEMU_BIN="${QEMU_BIN:-qemu-system-x86_64}" MAX_SERIAL_MB=64

die() { echo "::error::qemu-boot-test: $*" >&2; exit 12; }

while (($#)); do
  case "$1" in
    --name) NAME="$2"; shift 2 ;;
    --iso) ISO="$2"; shift 2 ;;
    --disk) DISK="$2"; shift 2 ;;
    --attach) ATTACH="$2"; shift 2 ;;
    --extra-disk) EXTRA_DISK="$2"; shift 2 ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    --stall) STALL="$2"; shift 2 ;;
    --memory) MEMORY="$2"; shift 2 ;;
    --max-serial-mb) MAX_SERIAL_MB="$2"; shift 2 ;;
    --outdir) OUTDIR="$2"; shift 2 ;;
    --analyze) ANALYZE="$2"; shift 2 ;;
    *) die "unknown argument: $1" ;;
  esac
done

# ---- analysis (pure function of a serial log) -----------------------------------------
first_line() { grep -aEn -m1 -- "$2" "$1" 2>/dev/null | cut -d: -f1; }

# first_firmware_line FILE -> line number of the first firmware marker for a real boot entry
first_firmware_line() {
  grep -aEn -- "$RE_FIRMWARE" "$1" 2>/dev/null | grep -av -- "$RE_FIRMWARE_EXCLUDE" | head -n1 | cut -d: -f1
}

# printable_line: strip terminal escapes and control characters from one line of console output
printable_line() { sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' | tr -cd '\11\40-\176' | sed -E 's/^[[:space:]]+//' | cut -c1-200; }

# Sets: STAGE_FIRMWARE/KERNEL/USERSPACE/OPERATIONAL (direct|inferred|missing), FATAL_LINE,
#       REACHED (space separated), LAST_STAGE, ALL_OK (0/1)
analyze_log() {
  local log="$1" k u o f
  [[ -f "$log" ]] || : >"$log"
  k="$(first_line "$log" "$RE_KERNEL")"
  u="$(first_line "$log" "$RE_USERSPACE")"
  o="$(first_line "$log" "$RE_OPERATIONAL")"
  f="$(first_firmware_line "$log")"
  FATAL_LINE="$(grep -aEn -m1 -- "$RE_FATAL" "$log" 2>/dev/null | cut -d: -f2- | printable_line)"

  STAGE_KERNEL=missing STAGE_USERSPACE=missing STAGE_OPERATIONAL=missing STAGE_FIRMWARE=missing
  [[ -n "$k" ]] && STAGE_KERNEL=direct
  # Ordering matters: a userspace marker or prompt that appears before the kernel
  # banner would be firmware or boot-loader output, not the booted system. The current
  # init implementation reports namespace transitions as "init: switchroot ..."; keep
  # the older bootstrap markers accepted for images built from older userspace.
  [[ -n "$u" && -n "$k" && "$u" -gt "$k" ]] && STAGE_USERSPACE=direct
  [[ -n "$o" && "$STAGE_USERSPACE" == direct && "$o" -gt "$u" ]] && STAGE_OPERATIONAL=direct
  if [[ -n "$f" ]]; then
    STAGE_FIRMWARE=direct
  elif [[ "$STAGE_KERNEL" == direct ]]; then
    # The kernel cannot run unless firmware loaded and started the boot loader.
    STAGE_FIRMWARE=inferred
  fi

  REACHED="" LAST_STAGE="none" ALL_OK=0
  local s
  for s in FIRMWARE KERNEL USERSPACE OPERATIONAL; do
    local v="STAGE_$s"
    if [[ "${!v}" != missing ]]; then REACHED+="${s,,} "; LAST_STAGE="${s,,}"; fi
  done
  if [[ "$STAGE_OPERATIONAL" == direct && -z "$FATAL_LINE" ]]; then ALL_OK=1; fi
}

clean_tail() {
  # Printable, ANSI-free, width-capped tail of the serial console.
  tail -c 20000 "$1" 2>/dev/null | tr -d '\000\r' | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' |
    tr -cd '\11\12\40-\176' | cut -c1-200 | tail -n "${2:-30}"
}

print_stage_table() {
  printf '  firmware=%s kernel=%s userspace=%s operational=%s\n' \
    "$STAGE_FIRMWARE" "$STAGE_KERNEL" "$STAGE_USERSPACE" "$STAGE_OPERATIONAL"
}

if [[ -n "$ANALYZE" ]]; then
  analyze_log "$ANALYZE"
  print_stage_table
  if [[ -n "$FATAL_LINE" ]]; then echo "fatal: $FATAL_LINE"; exit 11; fi
  ((ALL_OK)) && exit 0
  exit 10
fi

# ---- setup ----------------------------------------------------------------------------
[[ -n "$NAME" ]] || die "--name is required"
if [[ -n "$ISO" && -n "$DISK" ]] || [[ -z "$ISO" && -z "$DISK" ]]; then die "pass exactly one of --iso or --disk"; fi
IMAGE="${ISO:-$DISK}"
[[ -s "$IMAGE" ]] || die "image missing or empty: $IMAGE"
command -v "$QEMU_BIN" >/dev/null || die "$QEMU_BIN not found"
mkdir -p "$OUTDIR"
SERIAL="$OUTDIR/serial.log" DEBUGCON="$OUTDIR/debugcon.log" QEMU_LOG="$OUTDIR/qemu-stderr.log"
MONITOR="$OUTDIR/qemu-monitor.sock"
rm -f "$MONITOR"
: >"$SERIAL"; : >"$DEBUGCON"

# shellcheck disable=SC2086 # OVMF_DIRS is a space-separated list of directories
find_fw() { find ${OVMF_DIRS:-/usr/share/OVMF /usr/share/ovmf /usr/share/qemu} -type f -name "$1" -print -quit 2>/dev/null || true; }
FW=()
CODE="$(find_fw OVMF_CODE_4M.fd)"; VARS="$(find_fw OVMF_VARS_4M.fd)"
if [[ -n "$CODE" && -n "$VARS" ]]; then
  cp "$VARS" "$OUTDIR/OVMF_VARS.fd"
  FW=(-drive "if=pflash,format=raw,unit=0,readonly=on,file=$CODE" -drive "if=pflash,format=raw,unit=1,file=$OUTDIR/OVMF_VARS.fd")
  FW_DESC="pflash $(basename "$CODE")"
else
  CODE="$(find_fw OVMF_CODE.fd)"; VARS="$(find_fw OVMF_VARS.fd)"
  if [[ -n "$CODE" && -n "$VARS" ]]; then
    cp "$VARS" "$OUTDIR/OVMF_VARS.fd"
    FW=(-drive "if=pflash,format=raw,unit=0,readonly=on,file=$CODE" -drive "if=pflash,format=raw,unit=1,file=$OUTDIR/OVMF_VARS.fd")
    FW_DESC="pflash $(basename "$CODE")"
  else
    CODE="$(find_fw OVMF.fd)"
    [[ -n "$CODE" ]] || die "no OVMF UEFI firmware found (is the ovmf package installed?)"
    FW=(-bios "$CODE")
    FW_DESC="bios $(basename "$CODE")"
  fi
fi

# Default to TCG: the Redox kernel has hung under KVM on the GitHub runner.
# Set QEMU_ACCEL=kvm to opt in when the kernel is known to boot there.
ACCEL="${QEMU_ACCEL:-tcg}" CPU="core2duo"
if [[ "$ACCEL" == "kvm" ]]; then
  if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    CPU="host"
  else
    ACCEL="tcg"
  fi
fi

DRIVES=()
if [[ -n "$ISO" && "$ATTACH" == cdrom ]]; then
  DRIVES+=(-cdrom "$ISO" -boot order=d)
else
  DRIVES+=(-drive "file=$IMAGE,format=raw,if=none,id=boot0" -device "nvme,drive=boot0,serial=LEXBOOT,bootindex=0")
fi
if [[ -n "$EXTRA_DISK" ]]; then
  [[ -f "$EXTRA_DISK" ]] || die "extra disk missing: $EXTRA_DISK"
  DRIVES+=(-drive "file=$EXTRA_DISK,format=raw,if=none,id=target0" -device "nvme,drive=target0,serial=LEXTARGET")
fi

# Pin the NIC to the e1000 model Redox's e1000d matches (8086:100e). q35's default NIC is
# an 82574L (8086:10d3), which no Redox driver claims, so netstack found no adapter and
# aborted at boot.
NET=(-netdev user,id=net0 -device e1000,netdev=net0)

# No artificial audio hardware added to avoid TCG hangs.
# The script now tolerates the survivable audiod weak-dependency failure.
CMD=("$QEMU_BIN" -machine q35 -accel "$ACCEL" -cpu "$CPU" -smp 2 -m "$MEMORY"
  "${FW[@]}" "${DRIVES[@]}" "${NET[@]}"
  -display none -monitor "unix:$MONITOR,server=on,wait=off" -no-reboot
  -serial "file:$SERIAL" -debugcon "file:$DEBUGCON" -global isa-debugcon.iobase=0x402)

# observe: analyse the serial console, then fold in OVMF's debug console. QEMU's file
# chardevs do not append, so both logs are only ever read here, never truncated.
observe() {
  analyze_log "$SERIAL"
  if [[ "$STAGE_FIRMWARE" == missing && -n "$(first_firmware_line "$DEBUGCON")" ]]; then
    STAGE_FIRMWARE=direct
  fi
  if [[ -z "$FATAL_LINE" ]]; then
    FATAL_LINE="$(grep -aEn -m1 -- "$RE_FATAL" "$DEBUGCON" 2>/dev/null | cut -d: -f2- | printable_line)"
  fi
}

# Deliver Enter through the QEMU monitor (HMP). Non-zero means the monitor was unreachable
# or rejected the command, so a silently ignored key press is never mistaken for success.
send_enter() {
  python3 - "$MONITOR" <<'PYEOF'
import socket, sys, time

try:
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(3)
    sock.connect(sys.argv[1])
    greeting = b""
    try:
        while b"(qemu)" not in greeting:
            chunk = sock.recv(4096)
            if not chunk:
                break
            greeting += chunk
    except socket.timeout:
        pass
    sock.sendall(b"sendkey ret\n")
    time.sleep(0.3)
    reply = b""
    try:
        while True:
            chunk = sock.recv(4096)
            if not chunk:
                break
            reply += chunk
            if reply.rstrip().endswith(b"(qemu)"):
                break
    except socket.timeout:
        pass
    sock.close()
    lowered = reply.lower()
    if b"unknown command" in lowered or b"invalid" in lowered or b"error" in lowered:
        sys.stderr.write(reply.decode("utf-8", "replace"))
        sys.exit(1)
    sys.exit(0)
except OSError as exc:
    sys.stderr.write(str(exc) + "\n")
    sys.exit(1)
PYEOF
}

# ---- run and observe ------------------------------------------------------------------
echo "::notice::$NAME: booting ($ACCEL, ${MEMORY}MB, $FW_DESC, timeout ${TIMEOUT}s)"
"${CMD[@]}" >"$QEMU_LOG" 2>&1 &
QPID=$!
cleanup() { kill "$QPID" 2>/dev/null; sleep 1; kill -9 "$QPID" 2>/dev/null; wait "$QPID" 2>/dev/null; }
trap cleanup EXIT

START=$SECONDS LAST_SIZE=-1 LAST_GROWTH=$SECONDS STATUS="timeout" RC=10 REASON="" BOOT_KEY_SENT=0
KEY_ATTEMPTS=0 LAST_KEY_AT=$((SECONDS - 5))
while ((SECONDS - START < TIMEOUT)); do
  sleep 3
  # The Redox bootloader presents an interactive mode selector and waits for keyboard
  # input. Headless QEMU has no human keyboard, so select its default entry with Enter
  # through the QEMU monitor. A single key press can be lost if it arrives before the
  # bootloader's input loop is ready, so repeat it (bounded) until the kernel starts.
  if ((BOOT_KEY_SENT == 0)) && grep -aq "Arrow keys and enter select mode" "$SERIAL" &&
    [[ -S "$MONITOR" ]] && ((SECONDS - LAST_KEY_AT >= 5)) && ((KEY_ATTEMPTS < 6)); then
    KEY_ATTEMPTS=$((KEY_ATTEMPTS + 1)) LAST_KEY_AT=$SECONDS
    if send_enter; then
      echo "::notice::$NAME: sent Enter to the bootloader menu (attempt $KEY_ATTEMPTS)"
    else
      echo "::warning::$NAME: QEMU monitor rejected the key command (attempt $KEY_ATTEMPTS)"
    fi
  fi
  observe
  # Once the kernel runs the bootloader is no longer waiting, so stop pressing keys.
  [[ "$STAGE_KERNEL" != missing ]] && BOOT_KEY_SENT=1
  if [[ -n "$FATAL_LINE" ]]; then STATUS="fatal"; RC=11; REASON="$FATAL_LINE"; break; fi
  if ((ALL_OK)); then STATUS="pass"; RC=0; break; fi
  if ! kill -0 "$QPID" 2>/dev/null; then
    wait "$QPID"; QEXIT=$?
    observe
    if ((ALL_OK)); then STATUS="pass"; RC=0; else STATUS="qemu-exited"; RC=13; REASON="QEMU exited with status $QEXIT before reaching the operational stage"; fi
    break
  fi
  SIZE="$(stat -c %s "$SERIAL" 2>/dev/null || echo 0)"
  if ((SIZE != LAST_SIZE)); then LAST_SIZE="$SIZE"; LAST_GROWTH=$SECONDS; fi
  if ((SIZE > MAX_SERIAL_MB * 1024 * 1024)); then
    STATUS="serial-overflow"; RC=15
    REASON="serial log exceeded ${MAX_SERIAL_MB}MB after stage '$LAST_STAGE'"
    break
  fi
  if ((SECONDS - LAST_GROWTH > STALL)); then STATUS="hung"; RC=14; REASON="no serial output for ${STALL}s after stage '$LAST_STAGE'"; break; fi
done
ELAPSED=$((SECONDS - START))
observe
[[ "$STATUS" == timeout ]] && REASON="timed out after ${TIMEOUT}s; last stage reached: $LAST_STAGE"

# ---- report ---------------------------------------------------------------------------
cat >"$OUTDIR/result.json" <<EOF
{"name":"$NAME","status":"$STATUS","exit":$RC,"elapsed_s":$ELAPSED,"accel":"$ACCEL","firmware":"$STAGE_FIRMWARE","kernel":"$STAGE_KERNEL","userspace":"$STAGE_USERSPACE","operational":"$STAGE_OPERATIONAL"}
EOF
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  [[ -s "$GITHUB_STEP_SUMMARY" ]] || printf '| Boot test | Result | Firmware | Kernel | Userspace | Operational | Time |\n|---|---|---|---|---|---|---|\n' >>"$GITHUB_STEP_SUMMARY"
  printf '| %s | %s | %s | %s | %s | %s | %ss |\n' "$NAME" "$STATUS" "$STAGE_FIRMWARE" "$STAGE_KERNEL" "$STAGE_USERSPACE" "$STAGE_OPERATIONAL" "$ELAPSED" >>"$GITHUB_STEP_SUMMARY"
fi

# Bounded list of warnings seen during a boot that otherwise worked.
warn_count="$(tr -d '\000' <"$SERIAL" | grep -aEic -- "$RE_WARN" || true)"
if ((RC == 0)); then
  echo "::notice::$NAME: PASS in ${ELAPSED}s (firmware=$STAGE_FIRMWARE kernel=$STAGE_KERNEL userspace=$STAGE_USERSPACE operational=$STAGE_OPERATIONAL)"
  if ((warn_count > 0)); then
    echo "::warning::$NAME: $warn_count console line(s) mention errors or failures; first 6:"
    tr -d '\000\r' <"$SERIAL" | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g' | grep -aEi -- "$RE_WARN" | awk '!s[$0]++' | cut -c1-200 | head -n 6
  fi
  exit 0
fi

echo "::error::$NAME: FAIL ($STATUS) after ${ELAPSED}s: $REASON"
echo "::group::$NAME stages and last console output (bounded)"
print_stage_table
echo "--- last 30 console lines ---"
clean_tail "$SERIAL" 30
if [[ -s "$QEMU_LOG" ]]; then echo "--- qemu stderr ---"; tail -n 10 "$QEMU_LOG"; fi
echo "::endgroup::"
exit "$RC"

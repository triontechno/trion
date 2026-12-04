#!/usr/bin/env bash
# Shared helpers for the Lex ISO workflows. Source this file; do not execute it.
#
# Logging policy: commands run through ci_run have ALL output captured to a log
# file under $CI_LOG_DIR. The job log only receives
#   - one status line per command (success or failure, with duration),
#   - warnings found in the captured output (deduplicated and capped),
#   - on failure, a bounded diagnostic excerpt.
# The full captured logs are uploaded as an artifact by the workflow.

CI_LOG_DIR="${CI_LOG_DIR:-${RUNNER_TEMP:-/tmp}/ci-logs}"
mkdir -p "$CI_LOG_DIR"

# Maximum number of lines ever echoed to the job log for one command.
CI_MAX_WARN_LINES="${CI_MAX_WARN_LINES:-8}"
CI_MAX_DIAG_LINES="${CI_MAX_DIAG_LINES:-60}"
CI_MAX_TAIL_LINES="${CI_MAX_TAIL_LINES:-25}"
CI_MAX_LINE_WIDTH="${CI_MAX_LINE_WIDTH:-240}"

# Progress chatter that never carries diagnostic value.
_ci_noise_re='^[[:space:]]*(Compiling|Compiled|Downloading|Downloaded|Fresh|Installing|Installed|Updating|Locking|Adding|Checking|Running|Finished|Documenting|Unpacking|Selecting|Preparing to|Setting up|Get:|Hit:|Ign:|Fetched|Reading |Building dependency|Resolving|Receiving|Cloning|remote:|Sent [0-9]+ of|- /|[0-9]+%|INFO|\[INFO|DEBUG|\[DEBUG|TRACE)'

# Lines that indicate a problem.
_ci_problem_re='(^|[^[:alnum:]_])(error|fatal|panic(ked)?|failed|failure|cannot|could not|undefined reference|no such file|killed|out of memory|oom|segmentation fault|permission denied|timed out|checksum|mismatch|corrupt|truncated)([^[:alnum:]_]|$)|^(E|W):|^warning:'

_ci_clean() {
  # Strip ANSI colour codes and carriage returns, cap the line width.
  sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\r//g' | cut -c1-"$CI_MAX_LINE_WIDTH"
}

# ci_problem_lines LOG -> problem lines, noise removed, deduplicated, in order.
ci_problem_lines() {
  _ci_clean <"$1" | grep -aEi "$_ci_problem_re" | grep -avE "$_ci_noise_re" | awk '!seen[$0]++' || true
}

# Emit a bounded heartbeat while a command is active. Recipe builds expose one
# completion line per package; use those for real progress rather than guessed percentages.
_ci_recipe_progress() {
  _ci_clean <"$1" | awk '
    $1 == "cook" && $(NF - 1) == "-" &&
      ($NF == "successful" || $NF == "cached" || $NF == "failed") {
      name = $2
      if (!seen[name]++) count++
      last = name
    }
    END { print count "|" last }
  '
}

_ci_run_with_heartbeat() {
  local label="$1" log="$2"; shift 2
  local interval="${CI_HEARTBEAT_SECONDS:-60}" pid start=$SECONDS last=$SECONDS
  local now elapsed bytes modified age progress_count last_recipe detail total rc
  [[ "$interval" =~ ^[1-9][0-9]*$ ]] || interval=60

  "$@" >>"$log" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    sleep 0.25
    kill -0 "$pid" 2>/dev/null || break
    now=$SECONDS
    if ((now - last >= interval)); then
      elapsed=$((now - start))
      bytes="$(wc -c <"$log" | tr -d ' ')"
      modified="$(stat -c %Y "$log" 2>/dev/null || date +%s)"
      age=$(( $(date +%s) - modified ))
      detail="captured output: ${bytes} bytes; last output: ${age}s ago"
      if [[ "${CI_PROGRESS_TOTAL:-}" =~ ^[0-9]+$ ]]; then
        IFS='|' read -r progress_count last_recipe < <(_ci_recipe_progress "$log")
        total="$CI_PROGRESS_TOTAL"
        if ((total > 0)); then
          detail="recipes ${progress_count}/${total} complete; ${detail}"
        else
          detail="recipes completed: ${progress_count}; ${detail}"
        fi
        [[ -z "$last_recipe" ]] || detail+="; last completed: ${last_recipe}"
      fi
      echo "::notice::${label}: running (${elapsed}s); ${detail}"
      last=$now
    fi
  done
  if wait "$pid"; then return 0; else rc=$?; return "$rc"; fi
}

# ci_run LABEL CMD... — run CMD quietly with periodic heartbeats. Honours
# CI_RETRIES (default 1), CI_RETRY_DELAY (doubled after failure), and
# CI_HEARTBEAT_SECONDS (default 60). Set CI_PROGRESS_TOTAL for recipe-count reporting.
ci_run() {
  local label="$1"; shift
  local safe="${label//[^A-Za-z0-9._-]/_}"
  local log="$CI_LOG_DIR/$safe.log"
  local attempts="${CI_RETRIES:-1}" delay="${CI_RETRY_DELAY:-15}"
  local attempt rc=0 start=$SECONDS
  : >"$log"
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    if _ci_run_with_heartbeat "$label" "$log" "$@"; then rc=0; break; else rc=$?; fi
    if ((attempt < attempts)); then
      echo "::warning::${label}: attempt ${attempt}/${attempts} failed (exit ${rc}); retrying in ${delay}s"
      printf '\n--- retry %d after exit %d ---\n' "$attempt" "$rc" >>"$log"
      sleep "$delay"
      delay=$((delay * 2))
    fi
  done
  local dur=$((SECONDS - start))
  if ((rc == 0)); then
    local warn_total
    warn_total="$(ci_problem_lines "$log" | wc -l | tr -d ' ')"
    if ((warn_total > 0)); then
      echo "::warning::${label}: ok in ${dur}s with ${warn_total} warning line(s); first $CI_MAX_WARN_LINES:"
      ci_problem_lines "$log" | head -n "$CI_MAX_WARN_LINES"
    else
      echo "::notice::${label}: ok (${dur}s)"
    fi
    return 0
  fi
  echo "::error::${label} failed (exit ${rc}, ${dur}s, ${attempts} attempt(s) max)"
  echo "::group::Diagnostics for ${label} (bounded; full log in the ci-logs artifact)"
  echo "--- problem lines (last $CI_MAX_DIAG_LINES) ---"
  ci_problem_lines "$log" | tail -n "$CI_MAX_DIAG_LINES"
  echo "--- last $CI_MAX_TAIL_LINES non-progress lines ---"
  _ci_clean <"$log" | grep -avE "$_ci_noise_re" | tail -n "$CI_MAX_TAIL_LINES"
  echo "::endgroup::"
  return "$rc"
}

# ci_note MESSAGE — single concise status line.
ci_note() { echo "::notice::$*"; }
ci_warn() { echo "::warning::$*"; }
ci_fail() { echo "::error::$*"; }

# ci_summary_row — append a markdown line to the job summary when available.
ci_summary() {
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s\n' "$*" >>"$GITHUB_STEP_SUMMARY"; fi
}

# ci_output KEY VALUE — set a step output.
ci_output() {
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"; fi
}
\\t' read -r progress_count last_recipe < <(_ci_recipe_progress "$log")
        total="$CI_PROGRESS_TOTAL"
        if ((total > 0)); then
          detail="recipes ${progress_count}/${total} complete; ${detail}"
        else
          detail="recipes completed: ${progress_count}; ${detail}"
        fi
        [[ -z "$last_recipe" ]] || detail+="; last completed: ${last_recipe}"
      fi
      echo "::notice::${label}: running (${elapsed}s); ${detail}"
      last=$now
    fi
  done
  if wait "$pid"; then return 0; else local rc=$?; return "$rc"; fi
}

# ci_run LABEL CMD... — run CMD quietly with periodic heartbeats. Honours
# CI_RETRIES (default 1), CI_RETRY_DELAY (doubled after failure), and
# CI_HEARTBEAT_SECONDS (default 60). Set CI_PROGRESS_TOTAL for recipe-count reporting.
ci_run() {
  local label="$1"; shift
  local safe="${label//[^A-Za-z0-9._-]/_}"
  local log="$CI_LOG_DIR/$safe.log"
  local attempts="${CI_RETRIES:-1}" delay="${CI_RETRY_DELAY:-15}"
  local attempt rc=0 start=$SECONDS
  : >"$log"
  for ((attempt = 1; attempt <= attempts; attempt++)); do
    if _ci_run_with_heartbeat "$label" "$log" "$@"; then rc=0; break; else rc=$?; fi
    if ((attempt < attempts)); then
      echo "::warning::$label: attempt $attempt/$attempts failed (exit $rc); retrying in ${delay}s"
      printf '\n--- retry %d after exit %d ---\n' "$attempt" "$rc" >>"$log"
      sleep "$delay"
      delay=$((delay * 2))
    fi
  done
  local dur=$((SECONDS - start))
  if ((rc == 0)); then
    local warn_total
    warn_total="$(ci_problem_lines "$log" | wc -l | tr -d ' ')"
    if ((warn_total > 0)); then
      echo "::warning::$label: ok in ${dur}s with $warn_total warning line(s); first $CI_MAX_WARN_LINES:"
      ci_problem_lines "$log" | head -n "$CI_MAX_WARN_LINES"
    else
      echo "::notice::$label: ok (${dur}s)"
    fi
    return 0
  fi
  echo "::error::$label failed (exit $rc, ${dur}s, $attempts attempt(s) max)"
  echo "::group::Diagnostics for $label (bounded; full log in the ci-logs artifact)"
  echo "--- problem lines (last $CI_MAX_DIAG_LINES) ---"
  ci_problem_lines "$log" | tail -n "$CI_MAX_DIAG_LINES"
  echo "--- last $CI_MAX_TAIL_LINES non-progress lines ---"
  _ci_clean <"$log" | grep -avE "$_ci_noise_re" | tail -n "$CI_MAX_TAIL_LINES"
  echo "::endgroup::"
  return "$rc"
}

# ci_note MESSAGE — single concise status line.
ci_note() { echo "::notice::$*"; }
ci_warn() { echo "::warning::$*"; }
ci_fail() { echo "::error::$*"; }

# ci_summary_row — append a markdown line to the job summary when available.
ci_summary() {
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s\n' "$*" >>"$GITHUB_STEP_SUMMARY"; fi
}

# ci_output KEY VALUE — set a step output.
ci_output() {
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"; fi
}

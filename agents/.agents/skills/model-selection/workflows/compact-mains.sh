#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: compact-mains.sh [--dry-run] [--min-tokens 200000] [--idle-minutes 30] [--exclude-project <id>]... [--thread <id>]...

Compacts idle visible main sessions whose context usage is at least --min-tokens.
Environment, for script automations that cannot pass flags: DRY_RUN=1, MIN_TOKENS, IDLE_MINUTES,
EXCLUDE_PROJECTS (space-separated, replaces default excluded projects), THREADS (space-separated).
Flags win over the environment; --exclude-project adds to the active exclusion list.
EOF
}

die() {
  printf 'compact-mains: %s\n' "$*" >&2
  exit 1
}

is_nonneg_int() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

is_nonneg_num() {
  [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]]
}

dry_run=0
if [[ "${DRY_RUN:-}" == "1" ]]; then
  dry_run=1
fi
min_tokens="${MIN_TOKENS:-200000}"
idle_minutes="${IDLE_MINUTES:-30}"

# Littlebird projects are excluded by default until their main session agrees.
declare -a exclude_projects=(proj_4ur7creh26 proj_rzjyhjx285 proj_qymxv5hi7x)
if [[ -n "${EXCLUDE_PROJECTS:-}" ]]; then
  read -r -a exclude_projects <<<"${EXCLUDE_PROJECTS}"
fi

declare -a env_threads=()
if [[ -n "${THREADS:-}" ]]; then
  read -r -a env_threads <<<"${THREADS}"
fi
declare -a cli_threads=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      dry_run=1
      shift
      ;;
    --min-tokens)
      [[ $# -ge 2 ]] || die "missing value for --min-tokens"
      min_tokens="$2"
      shift 2
      ;;
    --min-tokens=*)
      min_tokens="${1#*=}"
      shift
      ;;
    --idle-minutes)
      [[ $# -ge 2 ]] || die "missing value for --idle-minutes"
      idle_minutes="$2"
      shift 2
      ;;
    --idle-minutes=*)
      idle_minutes="${1#*=}"
      shift
      ;;
    --exclude-project)
      [[ $# -ge 2 ]] || die "missing value for --exclude-project"
      exclude_projects+=("$2")
      shift 2
      ;;
    --exclude-project=*)
      exclude_projects+=("${1#*=}")
      shift
      ;;
    --thread)
      [[ $# -ge 2 ]] || die "missing value for --thread"
      cli_threads+=("$2")
      shift 2
      ;;
    --thread=*)
      cli_threads+=("${1#*=}")
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      die "unknown option: $1"
      ;;
    *)
      die "unexpected argument: $1"
      ;;
  esac
done

is_nonneg_int "$min_tokens" || die "invalid --min-tokens: $min_tokens"
is_nonneg_num "$idle_minutes" || die "invalid --idle-minutes: $idle_minutes"

declare -A excluded_project_map=()
for pid in "${exclude_projects[@]}"; do
  [[ -n "$pid" ]] || continue
  excluded_project_map["$pid"]=1
done

declare -a target_threads=()
if [[ ${#cli_threads[@]} -gt 0 ]]; then
  target_threads=("${cli_threads[@]}")
elif [[ ${#env_threads[@]} -gt 0 ]]; then
  target_threads=("${env_threads[@]}")
fi

declare -a unique_target_threads=()
declare -A seen_targets=()
for tid in "${target_threads[@]}"; do
  [[ -n "$tid" ]] || continue
  if [[ -z "${seen_targets[$tid]:-}" ]]; then
    seen_targets["$tid"]=1
    unique_target_threads+=("$tid")
  fi
done

BB_BIN="${BB_CLI:-bb}"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
err_file="$tmp_dir/bb.err"

run_bb() {
  local out rc
  if out=$("$BB_BIN" "$@" 2>"$err_file" </dev/null); then
    printf '%s' "$out"
    return 0
  else
    rc=$?
    if [[ -s "$err_file" ]]; then
      cat "$err_file" >&2
    fi
    return "$rc"
  fi
}

# Exponential probe + binary search because `bb thread log` pages forward from --after-seq.
# Using last event time instead of .thread.updatedAt because reading a thread (lastReadAt) bumps updatedAt.
last_event_ts() {
  local tid="$1"
  local res parsed ev_seq ev_ts lo hi n next mid best_ts=""

  res=$(run_bb thread log "$tid" --json --after-seq 0 --limit 1) || return $?
  parsed=$(printf '%s' "$res" | jq -r 'if length == 0 then "" else "\(.[0].seq) \(.[0].createdAt // "")" end')
  IFS=' ' read -r lo best_ts <<<"$parsed" || true
  if [[ -z "$lo" ]]; then
    return 0
  fi
  n="$lo"

  while :; do
    res=$(run_bb thread log "$tid" --json --after-seq "$n" --limit 1) || return $?
    parsed=$(printf '%s' "$res" | jq -r 'if length == 0 then "" else "\(.[0].seq) \(.[0].createdAt // "")" end')
    IFS=' ' read -r ev_seq ev_ts <<<"$parsed" || true
    if [[ -z "$ev_seq" ]]; then
      hi="$n"
      break
    fi
    lo="$ev_seq"
    [[ -n "$ev_ts" ]] && best_ts="$ev_ts"
    next=$(( n > 0 ? n * 2 : 1 ))
    if [[ "$next" -lt "$lo" ]]; then
      n="$lo"
    else
      n="$next"
    fi
  done

  while [[ "$lo" -lt "$hi" ]]; do
    mid=$(( (lo + hi) / 2 ))
    res=$(run_bb thread log "$tid" --json --after-seq "$mid" --limit 1) || return $?
    parsed=$(printf '%s' "$res" | jq -r 'if length == 0 then "" else "\(.[0].seq) \(.[0].createdAt // "")" end')
    IFS=' ' read -r ev_seq ev_ts <<<"$parsed" || true
    if [[ -z "$ev_seq" ]]; then
      hi="$mid"
    else
      lo="$ev_seq"
      [[ -n "$ev_ts" ]] && best_ts="$ev_ts"
    fi
  done

  printf '%s' "$best_ts"
}

run_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
mode_label="live"
if [[ "$dry_run" -eq 1 ]]; then
  mode_label="dry-run"
fi

printf 'compact-mains %s mode=%s min=%s idle=%sm\n' "$run_ts" "$mode_label" "$min_tokens" "$idle_minutes"

list_json=$(run_bb thread list --json --limit 5000) || die "failed to list threads"
printf '%s' "$list_json" | jq -e 'type == "array"' >/dev/null 2>&1 || die "unexpected response from bb thread list"

target_ids_json='[]'
if [[ ${#unique_target_threads[@]} -gt 0 ]]; then
  target_ids_json=$(printf '%s\n' "${unique_target_threads[@]}" | jq -R . | jq -s .)
fi

mains_json=$(printf '%s' "$list_json" | jq -c --argjson targets "$target_ids_json" '
  [ .[]
    | select(
        .archivedAt == null
        and .deletedAt == null
        and .parentThreadId == null
        and .visibility != "hidden"
        and (($targets | length) == 0 or (.id as $id | $targets | index($id) != null))
      )
  ]
')

min_k=$(( min_tokens / 1000 ))
idle_ms=$(jq -n --argjson m "$idle_minutes" '($m * 60000) | floor')

checked_count=0
compacted_count=0
would_count=0
skipped_count=0
failed_count=0

print_row() {
  local tid="$1" provider="$2" tokens_col="$3" outcome="$4" reason="$5" title="$6"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$tid" "$provider" "$tokens_col" "$outcome" "$reason" "$title"
}

while IFS= read -r entry_b64; do
  [[ -n "$entry_b64" ]] || continue
  entry_json=$(printf '%s' "$entry_b64" | base64 -d)

  mapfile -t entry_fields < <(printf '%s' "$entry_json" | jq -r '
    def clean: tostring | gsub("[\\r\\n\\t]+"; " ");
    def trunc($n):
      clean
      | gsub("^\\s+|\\s+$"; "")
      | if length > $n then .[0:($n - 3)] + "..." else . end;
    (
      (.id | clean),
      ((.projectId // "") | clean),
      ((.providerId // "-") | clean),
      (if .hasPendingInteraction == true then "1" else "0" end),
      (if ((.activity.activeBackgroundCommandCount // 0) + (.activity.activeWorkflowCount // 0)) > 0 then "1" else "0" end),
      ((if (.title // "") != "" then .title elif (.titleFallback // "") != "" then .titleFallback else "(untitled)" end) | trunc(50))
    )
  ')
  tid="${entry_fields[0]}"
  project_id="${entry_fields[1]}"
  provider="${entry_fields[2]}"
  list_pending="${entry_fields[3]}"
  list_bg_extra="${entry_fields[4]}"
  list_title="${entry_fields[5]}"

  checked_count=$(( checked_count + 1 ))

  # 1. Excluded project
  if [[ -n "$project_id" && -n "${excluded_project_map[$project_id]:-}" ]]; then
    print_row "$tid" "$provider" "-" "skipped" "excluded project $project_id" "$list_title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # Fetch fresh thread details for checks 2..4 (and latest title/provider).
  if ! show_json=$(run_bb thread show "$tid" --json); then
    print_row "$tid" "$provider" "-" "skipped" "failed to inspect thread" "$list_title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  mapfile -t show_fields < <(printf '%s' "$show_json" | jq -r '
    def clean: tostring | gsub("[\\r\\n\\t]+"; " ");
    def trunc($n):
      clean
      | gsub("^\\s+|\\s+$"; "")
      | if length > $n then .[0:($n - 3)] + "..." else . end;
    .thread as $t
    | ($t.status // "unknown") as $st
    | ($t.runtime.displayStatus // $st) as $disp
    | (if $st != "idle" then $st
       elif $disp != "idle" then $disp
       elif ($t.failedTurn != null or $t.runtime.failure != null) then "error"
       else "" end) as $bad_status
    | (if ($t.archivedAt == null and $t.deletedAt == null and $t.parentThreadId == null and $t.visibility != "hidden") then "1" else "0" end) as $main
    | (
        (($t.providerId // "-") | clean),
        ((if ($t.title // "") != "" then $t.title elif ($t.titleFallback // "") != "" then $t.titleFallback else "(untitled)" end) | trunc(50)),
        $main,
        ($bad_status | clean),
        (($t.queuedMessageCount // 0) | tostring),
        (($t.activeBackgroundAgentCount // 0) | tostring),
        (($t.createdAt // 0) | tostring)
      )
  ')
  if [[ ${#show_fields[@]} -lt 7 ]]; then
    print_row "$tid" "$provider" "-" "skipped" "unreadable thread details" "$list_title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi
  show_provider="${show_fields[0]}"
  show_title="${show_fields[1]}"
  is_main="${show_fields[2]}"
  non_idle_status="${show_fields[3]}"
  queued_count="${show_fields[4]}"
  bg_agents="${show_fields[5]}"
  created_at="${show_fields[6]}"

  provider="$show_provider"
  title="$show_title"

  if [[ "$is_main" != "1" ]]; then
    print_row "$tid" "$provider" "-" "skipped" "not a visible main session" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 2. Status or runtime.displayStatus not idle (including errored threads)
  if [[ -n "$non_idle_status" ]]; then
    print_row "$tid" "$provider" "-" "skipped" "status $non_idle_status" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 3. Queued messages
  if [[ "$queued_count" -gt 0 ]]; then
    print_row "$tid" "$provider" "-" "skipped" "queued messages" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 4. Active background work
  if [[ "$bg_agents" -gt 0 || "$list_bg_extra" == "1" ]]; then
    print_row "$tid" "$provider" "-" "skipped" "background work" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 5. Pending interaction (open question or approval)
  has_pending="$list_pending"
  if [[ "$has_pending" != "1" ]]; then
    if interactions_json=$(run_bb thread interactions list "$tid" --json); then
      if [[ $(printf '%s' "$interactions_json" | jq -r 'if any(.[]; .status == "pending") then "1" else "0" end') == "1" ]]; then
        has_pending="1"
      fi
    else
      # Fail closed if interactions cannot be checked so we never compact over an open prompt.
      has_pending="1"
    fi
  fi
  if [[ "$has_pending" == "1" ]]; then
    print_row "$tid" "$provider" "-" "skipped" "waiting on interaction" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 6. Context measurement, before the slower activity search
  used_tokens="null"
  if ctx_json=$(run_bb thread context "$tid" --json); then
    used_tokens=$(printf '%s' "$ctx_json" | jq -r '.usage.usedTokens // "null"')
  fi

  if [[ "$used_tokens" == "null" || ! "$used_tokens" =~ ^[0-9]+$ ]]; then
    print_row "$tid" "$provider" "-" "skipped" "no context measurement" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  used_k=$(( used_tokens / 1000 ))
  if [[ "$used_tokens" -lt "$min_tokens" ]]; then
    print_row "$tid" "$provider" "$used_tokens" "skipped" "context ${used_k}k < ${min_k}k" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 7. Last activity within IDLE_MINUTES
  now_ms=$(date +%s%3N)
  if last_ts=$(last_event_ts "$tid"); then
    if [[ -z "$last_ts" || ! "$last_ts" =~ ^[0-9]+$ ]]; then
      last_ts="$created_at"
    fi
  else
    # Fail closed on log read failure so an active thread is never treated as idle.
    last_ts="$now_ms"
  fi

  elapsed_ms=0
  if [[ "$now_ms" -gt "$last_ts" ]]; then
    elapsed_ms=$(( now_ms - last_ts ))
  fi
  if [[ "$elapsed_ms" -lt "$idle_ms" ]]; then
    active_min=$(( elapsed_ms / 60000 ))
    print_row "$tid" "$provider" "-" "skipped" "active ${active_min} min ago" "$title"
    skipped_count=$(( skipped_count + 1 ))
    continue
  fi

  # 8. Compact (or dry-run)
  if [[ "$dry_run" -eq 1 ]]; then
    print_row "$tid" "$provider" "$used_tokens" "would compact" "would compact ${used_k}k" "$title"
    would_count=$(( would_count + 1 ))
    continue
  fi

  compact_rc=0
  compact_out=""
  if compact_out=$("$BB_BIN" thread compact "$tid" --json 2>"$err_file" </dev/null); then
    :
  else
    compact_rc=$?
  fi

  compact_ok=$(printf '%s' "$compact_out" | jq -r 'if type == "object" and .ok == true then "1" else "0" end' 2>/dev/null || printf '0')
  if [[ "$compact_rc" -eq 0 && "$compact_ok" == "1" ]]; then
    print_row "$tid" "$provider" "$used_tokens" "compacted" "compacted ${used_k}k" "$title"
    compacted_count=$(( compacted_count + 1 ))
  else
    err_msg=$(printf '%s' "$compact_out" | jq -r '
      (.error.message // .error // "")
      | tostring
      | gsub("[\\r\\n\\t]+"; " ")
      | gsub("^\\s+|\\s+$"; "")
      | if length > 200 then .[0:197] + "..." else . end
    ' 2>/dev/null || true)
    if [[ -z "$err_msg" && -s "$err_file" ]]; then
      err_msg=$(tr '\r\n\t' '   ' <"$err_file" | sed -E 's/^ +| +$//g' | cut -c1-200)
    fi
    if [[ -z "$err_msg" ]]; then
      err_msg="exit code $compact_rc"
    fi
    print_row "$tid" "$provider" "$used_tokens" "failed" "compact failed: $err_msg" "$title"
    failed_count=$(( failed_count + 1 ))
  fi
done < <(printf '%s' "$mains_json" | jq -r '.[] | @base64')

if [[ "$dry_run" -eq 1 ]]; then
  printf 'checked %s, would compact %s, skipped %s, failed %s\n' \
    "$checked_count" "$would_count" "$skipped_count" "$failed_count"
else
  printf 'checked %s, compacted %s, skipped %s, failed %s\n' \
    "$checked_count" "$compacted_count" "$skipped_count" "$failed_count"
fi

if [[ "$failed_count" -gt 0 ]]; then
  exit 1
fi

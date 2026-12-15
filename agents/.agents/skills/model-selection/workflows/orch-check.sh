#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: orch-check.sh [--dry-run] [--thread <id>]... [--idle-hours 2] [--stuck-minutes 30] [--empty-hours 24] [--state-dir <dir>] <orchestrator-thread-id>

Checks the orchestrator's unarchived descendants (children, their children, up to 3 levels) and the extra threads.
Environment, for script automations that cannot pass flags: ORCH_THREAD_ID, EXTRA_THREADS (space-separated),
IDLE_HOURS, STUCK_MINUTES, EMPTY_HOURS, STATE_DIR. Flags win over the environment.
Each active thread costs about 30 log reads, so give the automation a 10 minute timeout.
EOF
}

die() {
  printf 'orch-check: %s\n' "$*" >&2
  exit 1
}

is_nonneg_num() {
  [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]]
}

dry_run=0
idle_hours="${IDLE_HOURS:-2}"
stuck_minutes="${STUCK_MINUTES:-30}"
empty_hours="${EMPTY_HOURS:-24}"
state_dir="${STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/orch-check}"
orch_id="${ORCH_THREAD_ID:-}"
pos_orch=""
declare -a extra_threads=()

if [[ -n "${EXTRA_THREADS:-}" ]]; then
  read -r -a extra_threads <<<"${EXTRA_THREADS}"
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      dry_run=1
      shift
      ;;
    --thread)
      [[ $# -ge 2 ]] || die "missing value for --thread"
      extra_threads+=("$2")
      shift 2
      ;;
    --thread=*)
      extra_threads+=("${1#*=}")
      shift
      ;;
    --idle-hours)
      [[ $# -ge 2 ]] || die "missing value for --idle-hours"
      idle_hours="$2"
      shift 2
      ;;
    --idle-hours=*)
      idle_hours="${1#*=}"
      shift
      ;;
    --stuck-minutes)
      [[ $# -ge 2 ]] || die "missing value for --stuck-minutes"
      stuck_minutes="$2"
      shift 2
      ;;
    --stuck-minutes=*)
      stuck_minutes="${1#*=}"
      shift
      ;;
    --empty-hours)
      [[ $# -ge 2 ]] || die "missing value for --empty-hours"
      empty_hours="$2"
      shift 2
      ;;
    --empty-hours=*)
      empty_hours="${1#*=}"
      shift
      ;;
    --state-dir)
      [[ $# -ge 2 ]] || die "missing value for --state-dir"
      state_dir="$2"
      shift 2
      ;;
    --state-dir=*)
      state_dir="${1#*=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      while [[ $# -gt 0 ]]; do
        if [[ -z "$pos_orch" ]]; then
          pos_orch="$1"
        else
          die "unexpected argument: $1"
        fi
        shift
      done
      ;;
    -*)
      die "unknown option: $1"
      ;;
    *)
      if [[ -z "$pos_orch" ]]; then
        pos_orch="$1"
      else
        die "unexpected argument: $1"
      fi
      shift
      ;;
  esac
done

if [[ -n "$pos_orch" ]]; then
  orch_id="$pos_orch"
fi

[[ -n "$orch_id" ]] || die "orchestrator thread id is required (positional arg or ORCH_THREAD_ID)"
is_nonneg_num "$idle_hours" || die "invalid --idle-hours: $idle_hours"
is_nonneg_num "$stuck_minutes" || die "invalid --stuck-minutes: $stuck_minutes"
is_nonneg_num "$empty_hours" || die "invalid --empty-hours: $empty_hours"

# Deduplicate extra threads while preserving order.
declare -a unique_extra_threads=()
declare -A seen_extra=()
for tid in "${extra_threads[@]}"; do
  [[ -n "$tid" ]] || continue
  if [[ -z "${seen_extra[$tid]:-}" ]]; then
    seen_extra["$tid"]=1
    unique_extra_threads+=("$tid")
  fi
done
has_extra_threads=0
if [[ ${#unique_extra_threads[@]} -gt 0 ]]; then
  has_extra_threads=1
fi

BB_BIN="${BB_CLI:-bb}"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
err_file="$tmp_dir/bb.err"

run_bb() {
  local out rc
  if out=$("$BB_BIN" "$@" 2>"$err_file"); then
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

# Keyed by automation too, so a re-created check never inherits an old check's empty timer.
state_file="${state_dir}/${BB_AUTOMATION_ID:+${BB_AUTOMATION_ID}-}${orch_id//\//_}.json"

read_state() {
  if [[ -f "$state_file" ]]; then
    jq -c 'if type == "object" then . else {} end' "$state_file" 2>/dev/null || printf '{}'
  else
    printf '{}'
  fi
}

write_state() {
  local json="$1"
  mkdir -p "$state_dir"
  local tmp_state
  tmp_state=$(mktemp "${state_dir}/.${orch_id//\//_}.tmp.XXXXXX")
  printf '%s\n' "$json" >"$tmp_state"
  mv -f "$tmp_state" "$state_file"
}

send_tell() {
  local msg="$1"
  printf '%s\n' "$msg" | run_bb thread tell "$orch_id" --message-file - >/dev/null
}

# Exponential probe + binary search because `bb thread log` pages forward from --after-seq.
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

now_ms=$(date +%s%3N)

orch_json=$(run_bb thread list --thread "$orch_id" --include-hidden --json)
orch_gone=$(printf '%s' "$orch_json" | jq -r 'if length == 0 then 1 elif (.[0].archivedAt != null or .[0].deletedAt != null) then 1 else 0 end')

if [[ "$orch_gone" -eq 1 ]]; then
  if [[ -n "${BB_AUTOMATION_ID:-}" && -n "${BB_PROJECT_ID:-}" ]]; then
    if [[ "$dry_run" -eq 1 ]]; then
      printf 'Orchestrator: %s (archived or deleted)\n' "$orch_id"
      printf 'Message: quiet\n'
      printf 'Self-delete: would delete automation %s (orchestrator archived or deleted)\n' "$BB_AUTOMATION_ID"
    else
      run_bb automation delete "$BB_AUTOMATION_ID" --project "$BB_PROJECT_ID" --yes >/dev/null || die "could not delete automation $BB_AUTOMATION_ID"
      rm -f "$state_file"
      printf '[orch-check] deleted automation %s (orchestrator %s archived or deleted)\n' "$BB_AUTOMATION_ID" "$orch_id"
    fi
  elif [[ "$dry_run" -eq 1 ]]; then
    printf 'Orchestrator: %s (archived or deleted)\n' "$orch_id"
    printf 'Message: quiet\n'
    printf 'Self-delete: none (no BB_AUTOMATION_ID/BB_PROJECT_ID set)\n'
  fi
  exit 0
fi

# Builders spawned by the orchestrator's builders count too, so walk descendants up to 3 levels.
unarchived_children_json='[]'
level_parents=("$orch_id")
for _depth in 1 2 3; do
  declare -a next_parents=()
  for parent in "${level_parents[@]}"; do
    level_json=$(run_bb thread list --parent-thread "$parent" --include-hidden --json --limit 500)
    level_json=$(printf '%s' "$level_json" | jq -c --arg via "$parent" --arg orch "$orch_id" \
      '[.[] | select(.archivedAt == null and .deletedAt == null) | . + {via: (if $via == $orch then null else $via end)}]')
    unarchived_children_json=$(jq -c -s '.[0] + .[1]' <(printf '%s' "$unarchived_children_json") <(printf '%s' "$level_json"))
    while IFS= read -r cid; do
      [[ -n "$cid" ]] && next_parents+=("$cid")
    done < <(printf '%s' "$level_json" | jq -r '.[].id')
  done
  [[ ${#next_parents[@]} -gt 0 ]] || break
  level_parents=("${next_parents[@]}")
done

all_threads_json="$unarchived_children_json"
if [[ "$has_extra_threads" -eq 1 ]]; then
  extra_batches="$tmp_dir/extra_batches.json"
  printf '[]' >"$extra_batches"
  idx=0
  total_extra=${#unique_extra_threads[@]}
  while [[ $idx -lt $total_extra ]]; do
    declare -a cmd_args=(thread list --include-hidden --json --limit 500)
    end=$(( idx + 200 ))
    if [[ $end -gt $total_extra ]]; then
      end=$total_extra
    fi
    while [[ $idx -lt $end ]]; do
      cmd_args+=(--thread "${unique_extra_threads[$idx]}")
      idx=$(( idx + 1 ))
    done
    batch_json=$(run_bb "${cmd_args[@]}")
    jq -c -s '.[0] + (.[1] | map(select(.archivedAt == null and .deletedAt == null)))' \
      "$extra_batches" <(printf '%s' "$batch_json") >"$tmp_dir/extra_merged.json"
    mv -f "$tmp_dir/extra_merged.json" "$extra_batches"
  done
  all_threads_json=$(jq -c -s '
    (.[0] + .[1])
    | reduce .[] as $t ({seen: {}, items: []};
        if .seen[$t.id] then .
        else .seen[$t.id] = true | .items += [$t]
        end)
    | .items
  ' <(printf '%s' "$unarchived_children_json") "$extra_batches")
fi

total_checked=$(printf '%s' "$all_threads_json" | jq 'length')

if [[ "$total_checked" -eq 0 ]]; then
  active_wf=$(printf '%s' "$orch_json" | jq -r '.[0].activity.activeWorkflowCount // 0')
  if [[ "$active_wf" -gt 0 ]]; then
    if [[ "$dry_run" -eq 1 ]]; then
      printf 'Orchestrator: %s (0 unarchived children)\n' "$orch_id"
      printf 'Message: quiet\n'
      printf 'Self-delete: none (orchestrator has %s active workflow(s))\n' "$active_wf"
    elif [[ -f "$state_file" ]]; then
      write_state "$(read_state | jq -c 'del(.["__empty_since__"], .["__empty_notified__"])')"
    fi
    exit 0
  fi

  # Count from the first run that saw no threads: archive times miss deleted threads and old ones would delete at once.
  prev_state=$(read_state)
  empty_since=$(printf '%s' "$prev_state" | jq -r '.["__empty_since__"] // empty')
  if [[ -z "$empty_since" ]]; then
    empty_since="$now_ms"
    if [[ "$dry_run" -eq 0 ]]; then
      write_state "$(printf '%s' "$prev_state" | jq -c --argjson now "$now_ms" '. + {"__empty_since__": $now}')"
      prev_state=$(read_state)
    fi
  fi

  empty_elapsed_ms=$(( now_ms - empty_since ))
  empty_due=$(jq -n --argjson elapsed "$empty_elapsed_ms" --argjson hrs "$empty_hours" 'if $elapsed >= ($hrs * 3600000) then 1 else 0 end')
  empty_elapsed_h=$(( empty_elapsed_ms / 3600000 ))

  if [[ "$empty_due" -eq 0 ]]; then
    if [[ "$dry_run" -eq 1 ]]; then
      printf 'Orchestrator: %s (0 unarchived children)\n' "$orch_id"
      printf 'Message: quiet\n'
      printf 'Self-delete: none (empty for %sh < %sh)\n' "$empty_elapsed_h" "$empty_hours"
    fi
    exit 0
  fi

  already_empty_notified=$(printf '%s' "$prev_state" | jq -r 'if .["__empty_notified__"] != null then 1 else 0 end')
  auto_label="${BB_AUTOMATION_ID:-manual}"
  empty_msg="[orch-check] no unarchived children for ${empty_hours}h; delete this check (automation ${auto_label})."

  if [[ -n "${BB_AUTOMATION_ID:-}" && -n "${BB_PROJECT_ID:-}" ]]; then
    if [[ "$dry_run" -eq 1 ]]; then
      printf 'Orchestrator: %s (0 unarchived children)\n' "$orch_id"
      printf 'Message: quiet\n'
      printf 'Self-delete: would delete automation %s (empty for %sh >= %sh)\n' "$BB_AUTOMATION_ID" "$empty_elapsed_h" "$empty_hours"
      exit 0
    fi
    if run_bb automation delete "$BB_AUTOMATION_ID" --project "$BB_PROJECT_ID" --yes >/dev/null; then
      rm -f "$state_file"
      printf '[orch-check] deleted automation %s (no unarchived children for %sh)\n' "$BB_AUTOMATION_ID" "$empty_elapsed_h"
      exit 0
    fi
    printf '[orch-check] could not delete automation %s; telling the orchestrator once\n' "$BB_AUTOMATION_ID"
  fi

  if [[ "$dry_run" -eq 1 ]]; then
    printf 'Orchestrator: %s (0 unarchived children)\n' "$orch_id"
    if [[ "$already_empty_notified" -eq 1 ]]; then
      printf 'Message: quiet\n'
      printf 'Self-delete: would skip tell (empty for %sh >= %sh, already notified once)\n' "$empty_elapsed_h" "$empty_hours"
    else
      printf 'Message:\n%s\n' "$empty_msg"
      printf 'Self-delete: would tell orchestrator once (no automation id or delete unavailable)\n'
    fi
    exit 0
  fi

  if [[ "$already_empty_notified" -eq 0 ]]; then
    send_tell "$empty_msg"
    printf '[orch-check] told %s it has had no unarchived children for %sh\n' "$orch_id" "$empty_elapsed_h"
    next_state=$(printf '%s' "$prev_state" | jq -c --argjson now "$now_ms" '. + {"__empty_notified__": $now}')
    write_state "$next_state"
  fi
  exit 0
fi

# Fetch last event timestamp only for active threads not already matched as failed or blocked.
active_ids=$(printf '%s' "$all_threads_json" | jq -r '
  .[]
  | select(
      .status == "active"
      and ((.status == "error" or .runtime.failure != null) | not)
      and (.hasPendingInteraction == true | not)
    )
  | .id
')

last_events_file="$tmp_dir/last_events.json"
printf '{}' >"$last_events_file"
while IFS= read -r tid; do
  [[ -n "$tid" ]] || continue
  # A failed read counts as recent activity so one bad read never reports a healthy thread as stuck.
  ts=$(last_event_ts "$tid") || ts="$now_ms"
  if [[ -n "$ts" ]]; then
    jq -c --arg id "$tid" --argjson ts "$ts" '. + {($id): $ts}' "$last_events_file" >"$tmp_dir/le_next.json"
    mv -f "$tmp_dir/le_next.json" "$last_events_file"
  fi
done <<<"$active_ids"

prev_state=$(read_state)
auto_id="${BB_AUTOMATION_ID:-}"

eval_json=$(jq -n -c \
  --slurpfile threads <(printf '%s' "$all_threads_json") \
  --slurpfile last_events "$last_events_file" \
  --slurpfile prev_state <(printf '%s' "$prev_state") \
  --argjson now_ms "$now_ms" \
  --argjson idle_hours "$idle_hours" \
  --argjson stuck_minutes "$stuck_minutes" \
  --arg auto_id "$auto_id" '
  def trunc($n):
    gsub("[\\r\\n\\t]+"; " ")
    | if length > $n then .[0:($n - 3)] + "..." else . end;

  def failure_msg:
    .runtime.failure
    | if . == null then ""
      elif type == "string" then .
      elif type == "object" then (.message // .error // (tojson))
      else tostring
      end
    | gsub("[\\r\\n\\t]+"; " ")
    | gsub("^\\s+|\\s+$"; "")
    | if length > 200 then .[0:197] + "..." else . end;

  def classify($le; $now; $idle_ms; $stuck_ms):
    . as $t
    | ($t.statusChangedAt // $t.updatedAt // $t.createdAt // 0) as $status_ts
    | ($le[$t.id] // $status_ts) as $event_ts
    | (if $now > $event_ts then (($now - $event_ts) / 60000 | floor) else 0 end) as $stuck_min
    | (if $now > $status_ts then (($now - $status_ts) / 3600000 | floor) else 0 end) as $idle_hr
    | ($t | failure_msg) as $fmsg
    | ([
        { class: "failed",
          match: ($t.status == "error" or $t.runtime.failure != null),
          reported: true,
          reason: (if $fmsg != "" then "failed: \($fmsg)" else "failed" end) },
        { class: "blocked",
          match: ($t.hasPendingInteraction == true),
          reported: true,
          reason: "blocked on an approval or question" },
        { class: "stuck",
          match: ($t.status == "active" and (($now - $event_ts) > $stuck_ms)),
          reported: true,
          reason: "active with no new events for \($stuck_min) min (check before interrupting)" },
        { class: "quota",
          match: ($t.status == "idle" and $t.queuedWork == "waiting"),
          reported: false,
          reason: "idle with work queued, likely waiting for quota" },
        { class: "busy",
          match: ($t.status == "idle" and ((($t.activity.activeWorkflowCount // 0) + ($t.activity.activeBackgroundAgentCount // 0) + ($t.activity.activeBackgroundCommandCount // 0)) > 0)),
          reported: false,
          reason: "idle but running a workflow or background task" },
        { class: "idle",
          match: ($t.status == "idle" and (($now - $status_ts) >= $idle_ms)),
          reported: true,
          reason: "idle \($idle_hr)h, not archived" },
        { class: "ok",
          match: true,
          reported: false,
          reason: "" }
      ] | first(.[] | select(.match))) as $r
    | {
        id: $t.id,
        status: ($t.status // "unknown"),
        title: (($t.title // $t.titleFallback // "(untitled)") | trunc(60)),
        via: ($t.via // null),
        statusChangedAt: $status_ts,
        class: $r.class,
        reported: $r.reported,
        reason: $r.reason,
        key: "\($t.id):\($r.class):\($status_ts)"
      };

  ($threads[0]) as $tlist
  | ($last_events[0]) as $le
  | ($prev_state[0]) as $old_state
  | ($idle_hours * 3600000) as $idle_ms
  | ($stuck_minutes * 60000) as $stuck_ms
  | 86400000 as $repeat_ms
  | (reduce $tlist[] as $t ({}; . + {($t.id): true})) as $present_ids
  | ($old_state | with_entries(select(($present_ids[.key | split(":")[0]] // false)))) as $pruned_state
  | [ $tlist[]
      | classify($le; $now_ms; $idle_ms; $stuck_ms)
      | ($pruned_state[.key] // null) as $last_rep
      | (.reported and ($last_rep == null or ($now_ms - $last_rep) >= $repeat_ms)) as $notify
      | (.reported and ($notify | not)) as $suppressed
      | . + { notify: $notify, suppressed: $suppressed }
    ] as $items
  | ($items | map(select(.notify))) as $to_notify
  | (reduce $to_notify[0:30][] as $it ($pruned_state; . + {($it.key): $now_ms})) as $next_state
  | (if ($to_notify | length) > 0 then
       (
         [ "[orch-check] \($to_notify | length) of the \($items | length) threads you lead need you:" ]
         + ($to_notify[0:30] | map("- \(.id) \"\(.title)\"\(if .via then " (under \(.via))" else "" end): \(.reason)"))
         + (if ($to_notify | length) > 30 then ["and \(($to_notify | length) - 30) more"] else [] end)
         + [ "Archive finished ones, unstick stuck ones, leave those waiting for quota. This check (\(if $auto_id != "" then "automation \($auto_id)" else "manual" end)) sends nothing when all is well." ]
       ) | join("\n")
     else
       ""
     end) as $message
  | {
      items: $items,
      notifyCount: ($to_notify | length),
      totalCount: ($items | length),
      message: $message,
      prunedState: $pruned_state,
      nextState: $next_state,
      stateChanged: ($pruned_state != $old_state)
    }
')

if [[ "$dry_run" -eq 1 ]]; then
  printf 'Orchestrator: %s (%s unarchived child thread(s))\n' \
    "$orch_id" "$(printf '%s' "$eval_json" | jq -r '.totalCount')"
  printf '%s' "$eval_json" | jq -r '
    .items[]
    | (if .notify then "report" elif .suppressed then "suppressed" else "quiet" end) as $action
    | (if .reason != "" then " (\(.reason))" else "" end) as $why
    | "\(.id) [\(.status)] class=\(.class)\($why) [\($action)] \"\(.title)\"\(if .via then " under \(.via)" else "" end)"
  '
  notify_count=$(printf '%s' "$eval_json" | jq -r '.notifyCount')
  if [[ "$notify_count" -gt 0 ]]; then
    printf 'Message:\n%s\n' "$(printf '%s' "$eval_json" | jq -r '.message')"
  else
    printf 'Message: quiet\n'
  fi
  printf 'Self-delete: none (%s unarchived thread(s) present)\n' \
    "$(printf '%s' "$eval_json" | jq -r '.totalCount')"
  exit 0
fi

notify_count=$(printf '%s' "$eval_json" | jq -r '.notifyCount')
if [[ "$notify_count" -gt 0 ]]; then
  msg=$(printf '%s' "$eval_json" | jq -r '.message')
  send_tell "$msg"
  printf '[orch-check] told %s about %s thread(s)\n' "$orch_id" "$notify_count"
  next_state=$(printf '%s' "$eval_json" | jq -c '.nextState')
  write_state "$next_state"
else
  state_changed=$(printf '%s' "$eval_json" | jq -r '.stateChanged')
  if [[ "$state_changed" == "true" && -f "$state_file" ]]; then
    pruned_state=$(printf '%s' "$eval_json" | jq -c '.prunedState')
    write_state "$pruned_state"
  fi
fi


# shellcheck shell=bash
#
# Shared helpers for the synobck scripts. This file is sourced, not executed.
#

SYNOBCK_HOME="${SYNOBCK_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SYNOBCK_CONFIG_DIR="${SYNOBCK_CONFIG_DIR:-$SYNOBCK_HOME/config}"
PROG="${0##*/}"

die() {
  echo "$PROG: $*" >&2
  exit 1
}

require_root() {
  [ "$EUID" -eq 0 ] || die "must be run as root"
}

# Load config/synobck.env. Every variable set there is exported, so plain
# RCLONE_* assignments are picked up by rclone as if they were flags.
load_config() {
  local env="$SYNOBCK_CONFIG_DIR/synobck.env"
  [ -r "$env" ] || die "config not found: $env (start from config/synobck.env.example)"

  set -a
  # shellcheck source=config/synobck.env.example
  . "$env"
  set +a

  : "${BACKUP_SRC:?must be set in $env}"
  : "${BACKUP_REMOTE:?must be set in $env}"
  BACKUP_DST="${BACKUP_DST:-$BACKUP_REMOTE:${BACKUP_SRC#/}}"
  LOGDIR="${LOGDIR:-$SYNOBCK_HOME/log}"
  LOG_KEEP_DAYS="${LOG_KEEP_DAYS:-0}"
  HOST_TAG="${HOST_TAG:-${HOSTNAME%%.*}}"

  export RCLONE_CONFIG="${RCLONE_CONFIG:-$SYNOBCK_CONFIG_DIR/rclone.conf}"
  export RCLONE_FILTER_FROM="${RCLONE_FILTER_FROM:-$SYNOBCK_CONFIG_DIR/filter}"
}

require_rclone() {
  [ -n "${RCLONE_BIN_DIR:-}" ] && PATH="$RCLONE_BIN_DIR:$PATH"
  command -v rclone >/dev/null || die "rclone not found in PATH (set RCLONE_BIN_DIR)"
  [ -r "$RCLONE_CONFIG" ] || die "rclone config not found: $RCLONE_CONFIG"
  [ -r "$RCLONE_FILTER_FROM" ] || die "filter file not found: $RCLONE_FILTER_FROM"
}

# start_log JOB HEADER
# Point rclone at a fresh per-run log file and prune old ones.
start_log() {
  mkdir -p "$LOGDIR" || die "cannot create log dir: $LOGDIR"
  RCLONE_LOG_FILE="$LOGDIR/$1-$(date +'%Y%m%d-%H%M%S').log"
  export RCLONE_LOG_FILE
  echo "[$2]" >"$RCLONE_LOG_FILE"
  chmod 664 "$RCLONE_LOG_FILE"

  if [ "$LOG_KEEP_DAYS" -gt 0 ]; then
    find "$LOGDIR" -maxdepth 1 -type f -name '*.log' -mtime +"$LOG_KEEP_DAYS" -delete
  fi
}

# notify ok|fail TITLE [MESSAGE]
# Send an ntfy notification. Does nothing unless NTFY_URL_INFO is set.
notify() {
  local status=$1 title=$2 msg=${3:-} url prio tag
  local -a auth=()

  echo "$title${msg:+: $msg}"
  [ -n "${NTFY_URL_INFO:-}" ] || return 0

  if [ "$status" = ok ]; then
    url=$NTFY_URL_INFO prio=low tag=white_check_mark
  else
    url=${NTFY_URL_ALERTS:-$NTFY_URL_INFO} prio=high tag=warning
  fi
  [ -n "${NTFY_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $NTFY_TOKEN")

  curl -fsS --max-time 30 -o /dev/null "${auth[@]}" \
    -H "Priority: $prio" \
    -H "Tags: $tag,synobck,$HOST_TAG" \
    -H "Title: $title" \
    -d "${msg:-$PROG}" \
    "$url" || echo "$PROG: warning: ntfy notification failed" >&2
}

# push_metrics JOB EXIT_CODE START_EPOCH
# Push run metrics to a Prometheus Pushgateway. Does nothing unless
# PUSHGW_URL is set.
push_metrics() {
  local job=$1 rc=$2 start=$3 now
  [ -n "${PUSHGW_URL:-}" ] || return 0
  now=$(date +%s)

  cat <<METRICS | curl -fsS --max-time 30 --data-binary @- \
    "${PUSHGW_URL%/}/metrics/job/synobck/instance/$HOST_TAG/task/$job" \
    || echo "$PROG: warning: pushing metrics failed" >&2
# TYPE synobck_exit_code gauge
synobck_exit_code $rc
# TYPE synobck_last_run_timestamp_seconds gauge
synobck_last_run_timestamp_seconds $now
# TYPE synobck_duration_seconds gauge
synobck_duration_seconds $((now - start))
METRICS
}

# report JOB EXIT_CODE START_EPOCH DESCRIPTION [MESSAGE]
report() {
  local job=$1 rc=$2 start=$3 what=$4 msg=${5:-}
  push_metrics "$job" "$rc" "$start"
  if [ "$rc" -eq 0 ]; then
    notify ok "$what successful on $HOST_TAG" "$msg"
  else
    notify fail "$what failed on $HOST_TAG (exit $rc)" "$msg"
  fi
}

# Last line of the current rclone log, normally the final stats line.
last_log_line() {
  tail -n 1 "$RCLONE_LOG_FILE" 2>/dev/null
}

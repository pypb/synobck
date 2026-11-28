#!/bin/bash
#
# Verify the encrypted remote against BACKUP_SRC with rclone cryptcheck.
# Extra arguments are passed on to rclone, e.g. --one-way.
#
set -uo pipefail
# shellcheck source=lib/common.sh
. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

require_root
load_config
require_rclone
start_log check "rclone cryptcheck $BACKUP_SRC $BACKUP_DST"

start=$(date +%s)
rclone cryptcheck "$BACKUP_SRC" "$BACKUP_DST" "$@"
rc=$?

report check "$rc" "$start" "rclone cryptcheck" "$(last_log_line)"
exit "$rc"

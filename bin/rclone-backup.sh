#!/bin/bash
#
# Sync BACKUP_SRC to the encrypted rclone remote.
# Extra arguments are passed on to rclone, e.g. --dry-run.
#
set -uo pipefail
# shellcheck source=lib/common.sh
. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

require_root
load_config
require_rclone
start_log backup "rclone sync $BACKUP_SRC $BACKUP_DST"

start=$(date +%s)
rclone sync "$BACKUP_SRC" "$BACKUP_DST" "$@"
rc=$?

report backup "$rc" "$start" "rclone backup" "$(last_log_line)"
exit "$rc"

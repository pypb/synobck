#!/bin/bash
#
# Export the DSM system configuration (.dss) and a tarball of
# DSM_BACKUP_TAR_PATHS into DSM_BACKUP_DIR. Put DSM_BACKUP_DIR inside
# BACKUP_SRC (and the filter) so the next rclone run ships it off-site.
#
set -uo pipefail
# shellcheck source=lib/common.sh
. "$(dirname "$(readlink -f "$0")")/../lib/common.sh"

SYNOCONFBKP=/usr/syno/bin/synoconfbkp

require_root
load_config

: "${DSM_BACKUP_DIR:?must be set in config}"
DSM_BACKUP_TAR_PATHS="${DSM_BACKUP_TAR_PATHS:-}"
DSM_BACKUP_KEEP_DAYS="${DSM_BACKUP_KEEP_DAYS:-0}"

[ -x "$SYNOCONFBKP" ] || die "$SYNOCONFBKP not found, is this a Synology DSM box?"
mkdir -p "$DSM_BACKUP_DIR" || die "cannot create $DSM_BACKUP_DIR"

start=$(date +%s)
base="$DSM_BACKUP_DIR/${HOSTNAME%%.*}_$(date +'%Y%m%d')"
rc=0
failed=()

if [ -n "$DSM_BACKUP_TAR_PATHS" ]; then
  # shellcheck disable=SC2086  # word splitting of the path list is intended
  if ! tar czf "$base.tar.gz" $DSM_BACKUP_TAR_PATHS; then
    rc=1 failed+=(tar)
  fi
fi

if ! "$SYNOCONFBKP" export --filepath="$base.dss"; then
  rc=1 failed+=(synoconfbkp)
fi

if [ "$rc" -eq 0 ] && [ "$DSM_BACKUP_KEEP_DAYS" -gt 0 ]; then
  find "$DSM_BACKUP_DIR" -maxdepth 1 -type f \
    \( -name '*.dss' -o -name '*.tar.gz' \) \
    -mtime +"$DSM_BACKUP_KEEP_DAYS" -delete
fi

report dsm "$rc" "$start" "DSM config backup" "${failed[*]:+failed: ${failed[*]}}"
exit "$rc"

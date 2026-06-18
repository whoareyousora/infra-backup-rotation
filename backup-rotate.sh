#!/usr/bin/env bash
# infra-backup-rotation — back up a directory or a PostgreSQL database, upload to
# S3-compatible storage, prune old backups by retention, and notify on failure.
#
# Designed to run from cron. Safe defaults; everything configurable via env.
#
#   PG_DSN=postgresql://postgres@localhost/bank \
#   S3_BUCKET=s3://bank-backups/pg \
#   RETENTION_DAYS=7 \
#   ./backup-rotate.sh pg
#
#   SRC_DIR=/etc S3_BUCKET=s3://host-backups/etc ./backup-rotate.sh dir
#
# Requires: aws CLI (works with any S3-compatible endpoint via AWS_ENDPOINT_URL),
#           pg_dump (for the `pg` mode), gzip.
set -euo pipefail

MODE="${1:-pg}"                                   # pg | dir
WORKDIR="${WORKDIR:-/tmp/backups}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"
S3_BUCKET="${S3_BUCKET:?set S3_BUCKET, e.g. s3://bucket/prefix}"
SLACK_WEBHOOK="${SLACK_WEBHOOK:-}"                 # optional
TELEGRAM_TOKEN="${TELEGRAM_TOKEN:-}"              # optional
TELEGRAM_CHAT="${TELEGRAM_CHAT:-}"               # optional

ts="$(date -u +%Y%m%dT%H%M%SZ)"
host="$(hostname -s)"
log() { printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*"; }

notify() {
  local msg="$1"
  [[ -n "$SLACK_WEBHOOK" ]] && curl -fsS -X POST -H 'Content-type: application/json' \
    --data "{\"text\":\"[backup:$host] $msg\"}" "$SLACK_WEBHOOK" >/dev/null 2>&1 || true
  if [[ -n "$TELEGRAM_TOKEN" && -n "$TELEGRAM_CHAT" ]]; then
    curl -fsS "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" \
      --data-urlencode "chat_id=${TELEGRAM_CHAT}" \
      --data-urlencode "text=[backup:$host] $msg" >/dev/null 2>&1 || true
  fi
}

# Report failures wherever the script dies.
trap 'notify "FAILED at line $LINENO"; log "FAILED"; exit 1' ERR

mkdir -p "$WORKDIR"

case "$MODE" in
  pg)
    : "${PG_DSN:?set PG_DSN}"
    archive="$WORKDIR/pgdump-${ts}.sql.gz"
    log "Dumping database to $archive"
    pg_dump --no-owner --no-privileges "$PG_DSN" | gzip -9 > "$archive"
    ;;
  dir)
    : "${SRC_DIR:?set SRC_DIR}"
    archive="$WORKDIR/dir-$(basename "$SRC_DIR")-${ts}.tar.gz"
    log "Archiving $SRC_DIR to $archive"
    tar -czf "$archive" -C "$(dirname "$SRC_DIR")" "$(basename "$SRC_DIR")"
    ;;
  *)
    echo "Unknown mode: $MODE (use pg|dir)" >&2; exit 2 ;;
esac

size="$(du -h "$archive" | cut -f1)"
log "Created ${archive} (${size})"

# Upload (AWS_ENDPOINT_URL lets this target Yandex Object Storage, MinIO, etc.)
log "Uploading to ${S3_BUCKET}/"
aws s3 cp "$archive" "${S3_BUCKET}/$(basename "$archive")"

# Local prune.
log "Pruning local backups older than ${RETENTION_DAYS} days"
find "$WORKDIR" -type f -name '*.gz' -mtime "+${RETENTION_DAYS}" -print -delete || true

# Remote prune: delete objects older than retention from the bucket prefix.
log "Pruning remote backups older than ${RETENTION_DAYS} days"
cutoff="$(date -u -d "${RETENTION_DAYS} days ago" +%Y-%m-%d 2>/dev/null \
          || date -u -v-"${RETENTION_DAYS}"d +%Y-%m-%d)"   # GNU or BSD date
aws s3 ls "${S3_BUCKET}/" | while read -r d _ _ key; do
  [[ -z "$key" ]] && continue
  if [[ "$d" < "$cutoff" ]]; then
    log "  deleting old remote: $key"
    aws s3 rm "${S3_BUCKET}/${key}" || true
  fi
done

log "OK (${archive} -> ${S3_BUCKET})"
notify "OK ${MODE} backup ${size}"

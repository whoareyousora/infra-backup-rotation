# infra-backup-rotation

A cron-friendly **backup → upload → rotate → notify** script for files or a
PostgreSQL database. Targets any **S3-compatible** storage (AWS S3, Yandex
Object Storage, MinIO) via the `aws` CLI.

## Features

- Two modes: `pg` (`pg_dump` of a database) and `dir` (tar of a directory)
- gzip compression, timestamped artifacts
- Upload to S3-compatible storage (set `AWS_ENDPOINT_URL` for non-AWS)
- **Retention** pruning, both local and remote
- Failure notifications to **Slack** and/or **Telegram**
- `set -euo pipefail` + `trap ... ERR` so failures are loud, not silent

## Usage

```bash
# PostgreSQL backup to Yandex Object Storage
export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=...
export AWS_ENDPOINT_URL=https://storage.yandexcloud.net
PG_DSN=postgresql://postgres@localhost/bank \
  S3_BUCKET=s3://bank-backups/pg \
  RETENTION_DAYS=7 \
  SLACK_WEBHOOK=https://hooks.slack.com/... \
  ./backup-rotate.sh pg

# Directory backup
SRC_DIR=/etc S3_BUCKET=s3://host-backups/etc ./backup-rotate.sh dir
```

### Cron

```cron
# nightly at 02:30, log to syslog
30 2 * * * PG_DSN=... S3_BUCKET=... /opt/infra-backup-rotation/backup-rotate.sh pg 2>&1 | logger -t backup
```

## Requirements

`aws` CLI, `pg_dump` (for `pg` mode), `gzip`, `tar`, `curl`. Works with GNU or
BSD `date`.

> A backup you have never restored is a hope, not a control. Pair this with a
> scheduled restore-test (see the `pg-backup-dr` project).

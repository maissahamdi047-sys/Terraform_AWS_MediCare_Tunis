#!/usr/bin/env bash
# backup_s3.sh - sauvegarde gratuite du bucket de donnees vers le bucket de backup (versionne + chiffre KMS).
# Alternative a AWS Backup. Usage : ./backup_s3.sh <bucket_data> <bucket_backup> <kms_key_arn> [region]
# A planifier avec cron : 0 2 * * * /chemin/backup_s3.sh ...
set -euo pipefail
SRC="${1:?bucket_data}"; DST="${2:?bucket_backup}"; KMS="${3:?kms_key_arn}"; REGION="${4:-us-east-1}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"

aws s3 sync "s3://${SRC}/" "s3://${DST}/backups/${STAMP}/" \
  --sse aws:kms --sse-kms-key-id "$KMS" --region "$REGION" --only-show-errors
echo "Sauvegarde terminee : s3://${DST}/backups/${STAMP}/"
aws s3 ls "s3://${DST}/backups/${STAMP}/" --recursive --summarize --region "$REGION" | tail -2

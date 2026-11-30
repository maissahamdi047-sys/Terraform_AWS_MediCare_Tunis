#!/usr/bin/env bash
# restore_backup.sh - restaure une sauvegarde (ou liste les sauvegardes disponibles).
# Lister   : ./restore_backup.sh <bucket_backup> list
# Restaurer: ./restore_backup.sh <bucket_backup> <horodatage> <bucket_data> <kms_key_arn> [region]
set -euo pipefail
DST="${1:?bucket_backup}"; ACTION="${2:?list|horodatage}"
if [[ "$ACTION" == "list" ]]; then
  aws s3 ls "s3://${DST}/backups/"
  exit 0
fi
TARGET="${3:?bucket_data}"; KMS="${4:?kms_key_arn}"; REGION="${5:-us-east-1}"
aws s3 sync "s3://${DST}/backups/${ACTION}/" "s3://${TARGET}/" \
  --sse aws:kms --sse-kms-key-id "$KMS" --region "$REGION" --only-show-errors
echo "Restauration terminee depuis ${ACTION} vers s3://${TARGET}/"

#!/usr/bin/env bash
# incident_response.sh - premieres actions de reponse a incident sur une instance EC2.
#   2) CONTENIR   : isole l'instance dans un Security Group de quarantaine (aucun trafic)
#   3) ERADIQUER  : (option) desactive les cles d'acces d'un utilisateur IAM compromis
#   4) PRESERVER  : snapshot des volumes + rapport d'evidence envoye dans le bucket de logs
# Usage : ./incident_response.sh -i i-0123456789abcdef0 [-u utilisateur_iam] [-b bucket_logs] [-r us-east-1]
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
INSTANCE=""; IAM_USER=""; LOG_BUCKET=""

usage() { echo "Usage: $0 -i <instance-id> [-u <iam-user>] [-b <logs-bucket>] [-r <region>]"; exit 1; }
while getopts "i:u:b:r:" opt; do
  case $opt in
    i) INSTANCE="$OPTARG" ;; u) IAM_USER="$OPTARG" ;; b) LOG_BUCKET="$OPTARG" ;; r) REGION="$OPTARG" ;; *) usage ;;
  esac
done
[[ -z "$INSTANCE" ]] && usage

TS="$(date -u +%Y%m%dT%H%M%SZ)"
REPORT="/tmp/incident-${INSTANCE}-${TS}.txt"
log() { echo "[$(date -u +%FT%TZ)] $*" | tee -a "$REPORT"; }

VPC_ID=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE" \
  --query 'Reservations[0].Instances[0].VpcId' --output text)
log "Incident sur $INSTANCE (VPC $VPC_ID)"

# --- 2) CONTENIR : Security Group de quarantaine sans aucune regle ---
QSG=$(aws ec2 describe-security-groups --region "$REGION" \
  --filters "Name=group-name,Values=quarantine-sg" "Name=vpc-id,Values=$VPC_ID" \
  --query 'SecurityGroups[0].GroupId' --output text)
if [[ "$QSG" == "None" ]]; then
  QSG=$(aws ec2 create-security-group --region "$REGION" --vpc-id "$VPC_ID" \
    --group-name quarantine-sg --description "Quarantaine - aucun trafic" --query GroupId --output text)
  # Retirer la regle de sortie par defaut (tout autorise)
  aws ec2 revoke-security-group-egress --region "$REGION" --group-id "$QSG" \
    --ip-permissions '[{"IpProtocol":"-1","IpRanges":[{"CidrIp":"0.0.0.0/0"}]}]' >/dev/null
fi
OLD_SGS=$(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE" \
  --query 'Reservations[0].Instances[0].SecurityGroups[].GroupId' --output text)
log "SG d'origine : $OLD_SGS"
aws ec2 modify-instance-attribute --region "$REGION" --instance-id "$INSTANCE" --groups "$QSG"
aws ec2 create-tags --region "$REGION" --resources "$INSTANCE" \
  --tags Key=IncidentStatus,Value=quarantined Key=IncidentTime,Value="$TS" Key=OriginalSGs,Value="${OLD_SGS// /,}"
log "Instance isolee dans $QSG"

# --- 3) ERADIQUER : cles d'acces de l'utilisateur compromis (si fourni) ---
if [[ -n "$IAM_USER" ]]; then
  for key in $(aws iam list-access-keys --user-name "$IAM_USER" --query 'AccessKeyMetadata[].AccessKeyId' --output text); do
    aws iam update-access-key --user-name "$IAM_USER" --access-key-id "$key" --status Inactive
    log "Cle $key de $IAM_USER desactivee"
  done
fi

# --- 4) PRESERVER : snapshots des volumes ---
for vol in $(aws ec2 describe-instances --region "$REGION" --instance-ids "$INSTANCE" \
  --query 'Reservations[0].Instances[0].BlockDeviceMappings[].Ebs.VolumeId' --output text); do
  SNAP=$(aws ec2 create-snapshot --region "$REGION" --volume-id "$vol" \
    --description "Evidence incident $INSTANCE $TS" \
    --tag-specifications "ResourceType=snapshot,Tags=[{Key=Incident,Value=$INSTANCE}]" \
    --query SnapshotId --output text)
  log "Snapshot $SNAP cree pour $vol"
done

if [[ -n "$LOG_BUCKET" ]]; then
  aws s3 cp "$REPORT" "s3://${LOG_BUCKET}/incidents/$(basename "$REPORT")" --region "$REGION"
  log "Rapport envoye vers s3://${LOG_BUCKET}/incidents/"
fi
log "Termine. Pour restaurer : remettre les SG d'origine ($OLD_SGS) apres analyse."

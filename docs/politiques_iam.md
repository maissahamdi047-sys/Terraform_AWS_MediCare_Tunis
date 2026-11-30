# Politiques IAM (forme lisible) — Phase 4

## Matrice d'autorisation

| Acteur | Rôle | Peut | Ne peut pas |
|---|---|---|---|
| Administrateur cloud | `cloud-admin` (MFA < 1 h) | PowerUser : déployer, modifier l'infra | Gérer IAM ; arrêter CloudTrail/GuardDuty/Config, supprimer logs, vault, clés |
| Auditeur SOC | `soc-auditor` | Lecture seule sécurité + CloudWatch | Toute modification |
| Responsable incident | `incident-responder` | Isoler une EC2, snapshot, écrire les preuves, désactiver une clé | Terminer une instance, supprimer snapshots/objets/logs |
| Opérateur de données | `data-operator` | Lire/écrire le bucket de données (clé KMS du projet) | Supprimer une version, changer la politique ou le blocage public |
| EC2 #1 | `ec2-web-role` | Écrire ses logs Nginx, lire `tls/app.crt` | Tout le reste |
| EC2 #2 | `ec2-app-role` | Écrire `heartbeat/*` et `tls/*` chiffrés | Lire, lister, supprimer |
| Lambda | `alert-handler-role` | Publier sur SNS, isoler les EC2 *taguées Project* | Isoler une autre instance |

## Exemple : politique contextuelle (MFA + durée) — approbation de rôle humain

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {"AWS": "arn:aws:iam::<COMPTE>:root"},
    "Action": "sts:AssumeRole",
    "Condition": {
      "Bool": {"aws:MultiFactorAuthPresent": "true"},
      "NumericLessThan": {"aws:MultiFactorAuthAge": "3600"}
    }
  }]
}
```

## Exemple : opérateur de données (moindre privilège)

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": ["s3:GetObject", "s3:PutObject", "s3:ListBucket"],
     "Resource": ["arn:aws:s3:::medicare-tunis-data-<suffixe>", "arn:aws:s3:::medicare-tunis-data-<suffixe>/*"]},
    {"Effect": "Allow", "Action": ["kms:Decrypt", "kms:GenerateDataKey"], "Resource": "<ARN clé KMS données>"},
    {"Effect": "Deny", "Action": ["s3:DeleteObjectVersion", "s3:PutBucketPolicy", "s3:PutBucketPublicAccessBlock", "s3:DeleteBucket*"], "Resource": "*"}
  ]
}
```

Source Terraform : `iam.tf` (data `aws_iam_policy_document`).

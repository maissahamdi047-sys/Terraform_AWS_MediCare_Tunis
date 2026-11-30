# Conformité au cahier des charges (Projet Sécurité dans les Clouds 2026)

## Services AWS (§5)

| Service attendu | Déployé | Fichier | Attente pédagogique |
|---|---|---|---|
| EC2 | Oui (2) | `compute.tf` | Durcissement : IMDSv2, disques chiffrés, SG minimaux, SSH fermé, journaux Nginx |
| S3 | Oui (3 buckets) | `storage.tf` | Accès public bloqué, versioning, chiffrement KMS, TLS obligatoire |
| CloudFront | Oui (`enable_cloudfront`) | `edge.tf` | HTTPS, origine non exposée directement |
| WAF | Oui (`enable_alb_waf`) | `edge.tf` | 3 groupes gérés + limitation de débit, journaux, alarme requêtes bloquées |
| CloudWatch | Oui | `monitoring.tf` | Logs, métriques, dashboard, alarmes |
| CloudTrail | Oui | `monitoring.tf` | Gestion + data events S3, validation d'intégrité |
| KMS | Oui (2 clés) | `storage.tf` | Rotation, clé dédiée données / SNS |
| SNS | Oui, chiffré KMS | `monitoring.tf` | Alerte CloudWatch → e-mail |
| AWS Backup / Config | Oui (+ bonus) | `backup.tf`, `detection.tf` | Plan quotidien ; 11 règles Config |

## Phases (§4)

| Phase | Couverture dans le dépôt |
|---|---|
| 3 – Architecture | Tout le schéma ; composants indisponibles marqués « cible » (ci-dessous) |
| 4 – IAM / Zero Trust | `iam.tf` : rôles par charge de travail, 4 rôles humains avec MFA, garde-fous anti-effacement ; `docs/politiques_iam.md` (politique lisible) |
| 5 – Données | Chiffrement repos (KMS/EBS) et transit (TLS partout), versioning, rétention 35 j, sauvegarde + restauration |
| 6 – Détection | Dashboard, 4 alarmes CloudTrail, alarme WAF, GuardDuty, Config, Security Hub, Inspector |
| 7 – Incident | `incident_response.sh` (manuel) + auto-confinement Lambda (bonus « automatisation ») |
| Bonus | Terraform, Config, GuardDuty, Inspector, Security Hub, Backup, automatisation de réponse |

## Composants non disponibles dans le Learner Lab (à présenter comme architecture cible)

| Composant | État | Raison / justification |
|---|---|---|
| IAM Identity Center + MFA | Code prêt (`identity_center.tf`), `enable_identity_center=false` | Nécessite AWS Organizations |
| Rôles IAM personnalisés, séparation des tâches | Code prêt (`iam.tf`), `enable_custom_iam=false` | `iam:CreateRole` refusé ; le Lab impose `LabRole` |
| Certificat ACM + domaine, origine CloudFront en HTTPS | Non déployé | Pas de nom de domaine |
| Multi-AZ, NAT Gateway | Non déployé | Coût / périmètre PoC (documenté dans le rapport, section risques résiduels) |
| Amazon Inspector | Code prêt, `enable_inspector=false` | `inspector2:Enable` refusé par le Lab (constaté) |
| Security Hub, GuardDuty, Backup | Déployés, à désactiver si le Lab refuse | Essais gratuits / permissions variables |

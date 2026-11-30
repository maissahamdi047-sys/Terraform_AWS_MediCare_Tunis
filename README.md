# Infrastructure AWS sécurisée pour une PME — Terraform (AWS Learner Lab)

PoC « MediCare Tunis » (données fictives) — projet *Sécurité dans les Clouds*, ING5-SSIR, Tek-Up.
Ce dépôt déploie **l'architecture complète du schéma** ; seuls les composants impossibles dans le Learner Lab
(Identity Center, rôles IAM personnalisés) sont écrits mais désactivés par défaut (voir `docs/CONFORMITE_CAHIER_DES_CHARGES.md`).

## Scénario : MediCare Tunis

Cabinet médical tunisien (PME) qui migre vers AWS : portail web et API accessibles aux patients et au personnel (EC2 #1), application interne manipulant des dossiers patients (EC2 #2), stockage S3 des données de santé.
Les données sont **fictives**. Actifs critiques : dossiers patients (confidentialité, RGPD / loi tunisienne 2004-63 sur la protection des données personnelles), disponibilité du portail, intégrité et traçabilité des accès.

## Flux déployé

```
Internet → CloudFront (HTTPS) → ALB + WAF → EC2 #1 Nginx HTTPS (sous-réseau public)
                                              └─ TLS vérifié → EC2 #2 app interne (sous-réseau privé, sans IP publique)
                                                                  └─ S3 via endpoint Gateway (chiffré KMS)
Détection : CloudTrail · CloudWatch · GuardDuty · Config · Security Hub · Inspector → EventBridge → Lambda → SNS (chiffré KMS) → e-mail
```

## Fichiers

| Fichier | Rôle |
|---|---|
| `versions.tf`, `variables.tf`, `data.tf` | Providers, variables et interrupteurs, rôles du Lab |
| `network.tf` | VPC, sous-réseaux, IGW, endpoint S3, Security Groups, SG de quarantaine, VPC Flow Logs |
| `edge.tf` | **CloudFront, ALB, WAF** (règles gérées, limitation de débit, journaux, alarme) |
| `compute.tf` + `templates/` | EC2 #1 (Nginx) et EC2 #2 (app interne) |
| `storage.tf` | KMS (données + SNS), 3 buckets S3 durcis |
| `monitoring.tf` | CloudTrail, CloudWatch Logs/Metrics/Alarms/Dashboard, SNS chiffré |
| `detection.tf` + `lambda/` | GuardDuty, Config, **Security Hub, Inspector**, EventBridge, Lambda (alertes + **auto-confinement**) |
| `backup.tf` | AWS Backup |
| `iam.tf`, `identity_center.tf` | **Identité Zero Trust** : rôles dédiés, rôles humains avec MFA, Identity Center (désactivés dans le Lab) |
| `scripts/` | `security_audit.py`, `incident_response.sh`, `backup_s3.sh`, `restore_backup.sh` |
| `docs/` | Matrice de conformité au cahier des charges, politiques IAM lisibles |

## Déploiement

1. Démarrer le Learner Lab → **AWS Details → AWS CLI → Show** et copier les identifiants (avec `aws_session_token`) dans `~/.aws/credentials`.
2. Terraform ≥ 1.5 :

```bash
cp terraform.tfvars.example terraform.tfvars   # modifier alert_email
terraform init
terraform plan
terraform apply          # CloudFront met 5 à 15 min à se déployer
```

3. Confirmer l'abonnement SNS (e-mail reçu), sinon aucune alerte n'arrive.
4. `terraform output web_url` : adresse CloudFront en HTTPS.

**Si le Lab refuse un service**, relancer avec l'interrupteur à `false` (voir `terraform.tfvars.example`) :
`enable_security_hub`, `enable_inspector`, `enable_guardduty`, `enable_config`, `enable_backup`, `enable_cloudfront`, `enable_alb_waf`, `enable_cloudtrail_to_cloudwatch`.
Tout service refusé est alors à présenter comme « architecture cible » dans le rapport.
`enable_custom_iam` et `enable_identity_center` restent à `false` dans le Lab.

> ⚠️ Le code n'a pas pu être exécuté par `terraform validate/plan` au moment de sa rédaction (pas d'accès au registre).
> Lancer `terraform validate` puis `plan` avant `apply` et corriger les éventuelles erreurs de version de fournisseur.

## Tests et preuves (captures pour le rapport)

| Objectif | Commande / action |
|---|---|
| HTTPS / CloudFront | `curl -I $(terraform output -raw web_url)` (redirection HTTP→HTTPS : `curl -I http://<domaine>`) |
| Exposition directe réduite | `curl -k -m 5 https://$(terraform output -raw web_public_ip)/` → échec (SG : ALB uniquement) |
| ALB inaccessible hors CloudFront | `curl -I http://$(terraform output -raw alb_dns_name)/` → 403 (ou timeout) |
| **WAF bloque une injection SQL** | `curl -i "$(terraform output -raw web_url)?id=1'%20OR%20'1'='1"` → 403 ; voir `terraform output waf_log_group` dans CloudWatch Logs Insights |
| Alarme WAF → e-mail | répéter l'injection ≥ 5 fois |
| SSH fermé | `nc -zv -w 3 $(terraform output -raw web_public_ip) 22` → échec |
| TLS interne vérifié | ouvrir `<url>/api/` (réponse JSON de l'EC2 #2) |
| Données chiffrées via endpoint | `aws s3 ls s3://$(terraform output -raw bucket_data)/heartbeat/` |
| Alarme « appels refusés » | `aws iam create-user --user-name test` (AccessDenied) |
| Alarme « Security Group modifié » | ajouter puis retirer une règle sur `*-web-sg` |
| GuardDuty → EventBridge → Lambda → e-mail | `aws guardduty create-sample-findings --detector-id <id> --finding-types Recon:EC2/PortProbeUnprotectedPort` |
| **Auto-confinement** | constat GuardDuty de sévérité ≥ 7 sur une EC2 du projet → SG de quarantaine (`IncidentStatus=quarantined-auto`) ; restauration : réaffecter les SG listés dans le tag `OriginalSGs` |
| Audit | `python3 scripts/security_audit.py --project medicare-tunis` |
| Sauvegarde / restauration | `scripts/backup_s3.sh` puis `scripts/restore_backup.sh` |
| Réponse à incident manuelle | `scripts/incident_response.sh -i <instance-id> -b <bucket_logs>` |
| Conformité | Security Hub (standard FSBP), règles AWS Config, tableau de bord : `terraform output dashboard_url` |

## Compromis et limites assumés

- **ALB et deux AZ** : l'ALB impose deux sous-réseaux dans deux zones. Un 2e sous-réseau public (vide) est créé pour lui ; les deux EC2 restent dans **une seule AZ** (pas de multi-AZ des charges).
- **Pas de domaine** : pas de certificat ACM valide. CloudFront → ALB circule en HTTP:80, restreint à la *prefix list* CloudFront et à un en-tête secret ; ALB → EC2 et EC2 → EC2 restent en TLS. Production : domaine + ACM + origine HTTPS.
- **Certificats Nginx/app auto-signés** ; le certificat de l'EC2 #2 est publié (partie publique seulement) dans S3 et **vérifié** par l'EC2 #1.
- **EC2 #2 sans Internet** (pas de NAT payant) : pas de logs vers CloudWatch ; preuve d'activité par le heartbeat S3.
- **Buckets créés par CloudFormation** : le Lab refuse `s3:GetBucketObjectLockConfiguration` (SCP), que le fournisseur Terraform appelle à chaque lecture de `aws_s3_bucket`. La configuration (versioning, KMS, accès public, politiques) reste dans Terraform. `terraform destroy` **conserve** les 3 buckets (`DeletionPolicy: Retain`) : à vider puis supprimer depuis la console S3.
- **Bucket de logs en SSE-S3** (compatibilité CloudTrail/Config/ALB/Flow Logs).
- **Inspector** : `inspector2:Enable` est refusé par le Learner Lab → désactivé par défaut (architecture cible). Security Hub : essai gratuit de 30 jours.
- **AWS Config** : le Lab a déjà un enregistreur (limite : 1) ; le code le réutilise et ne crée que les 11 règles (`create_config_recorder = false`).
- **Identité** : `LabRole` est réutilisé partout dans le Lab (non conforme au moindre privilège) ; la version conforme est prête dans `iam.tf` pour un compte standard.

## Coûts et nettoyage

2 × `t3.micro`, 1 ALB et 1 WAF (quelques dollars par jour d'utilisation), CloudFront gratuit à ce volume, dans le crédit de 50 $ du Lab. **Détruire après la démo** :

```bash
terraform destroy
```
puis vider et supprimer les 3 buckets `medicare-tunis-*` dans la console S3.

**Toujours travailler dans le même dossier** : l'état Terraform (`terraform.tfstate`) y est stocké. Si vous dézippez une nouvelle version ailleurs, vous perdez l'état et `apply` échoue avec des erreurs « already exists » : détruire d'abord depuis l'ancien dossier (`terraform destroy -refresh=false`) ou copier l'ancien `terraform.tfstate`.

Si le Lab a été réinitialisé, supprimer `terraform.tfstate*` avant de relancer `terraform apply`.

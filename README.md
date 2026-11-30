# Infrastructure AWS sécurisée pour une PME — Terraform (AWS Learner Lab)

PoC « MediCare Tunis » (données fictives) — projet *Sécurité dans les Clouds*, ING5-SSIR, Tek-Up.
Ce dépôt déploie **l'architecture complète du schéma** ; seuls les composants impossibles dans le Learner Lab
(Identity Center, rôles IAM personnalisés) sont écrits mais désactivés par défaut (voir `docs/CONFORMITE_CAHIER_DES_CHARGES.md`).

## Scénario : MediCare Tunis

Cabinet médical tunisien (PME) qui migre vers AWS : portail web et API accessibles aux patients et au personnel (EC2 #1), application interne manipulant des dossiers patients (EC2 #2), stockage S3 des données de santé.
Les données sont **fictives**. Actifs critiques : dossiers patients (confidentialité, RGPD / loi tunisienne 2004-63 sur la protection des données personnelles), disponibilité du portail, intégrité et traçabilité des accès.

## Architecture AWS — vue d'ensemble

![Architecture AWS sécurisée MediCare Tunis](docs/architecture-medicare-aws.png)

*Architecture illustrative des composants et flux du projet. Les services désactivés dans la configuration Learner Lab sont à considérer comme des composants de l'architecture cible, et non comme des services nécessairement déployés.*

### Flux réseau configuré

```
Internet → AWS WAF → Application Load Balancer (HTTPS :443)
        → EC2 #1 Nginx (sous-réseau public)
        → TLS vérifié → EC2 #2 application interne (sous-réseau privé, sans IP publique)
        → S3 Gateway Endpoint → Amazon S3 (chiffrement KMS)
```

CloudFront est désactivé (`enable_cloudfront = false`). L'ALB/WAF constitue le point d'entrée de l'architecture lorsque `enable_alb_waf` est activé.

### Répartition réseau

L'ALB utilise deux sous-réseaux publics dans deux Availability Zones. Le deuxième sous-réseau public est réservé à l'ALB ; les deux instances EC2 restent dans une seule AZ. L'application n'est donc pas entièrement redondée en multi-AZ.

## Fichiers

| Fichier | Rôle |
|---|---|
| `versions.tf`, `variables.tf`, `data.tf` | Providers, variables et interrupteurs, rôles du Lab |
| `network.tf` | VPC, sous-réseaux, IGW, endpoint S3, Security Groups, SG de quarantaine, VPC Flow Logs |
| `edge.tf` | **ALB et AWS WAF** (règles de protection, limitation de débit, journaux et alarme) ; CloudFront désactivé |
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
terraform apply          # déploiement des ressources autorisées par le Learner Lab
```

3. Confirmer l'abonnement SNS (e-mail reçu), sinon aucune alerte n'arrive.
4. `terraform output web_url` : URL d'accès à l'application selon la configuration ALB/WAF.

**Si le Lab refuse un service**, relancer avec l'interrupteur à `false` (voir `terraform.tfvars.example`) :
`enable_security_hub`, `enable_inspector`, `enable_guardduty`, `enable_config`, `enable_backup`, `enable_cloudfront`, `enable_alb_waf`, `enable_cloudtrail_to_cloudwatch`.
Tout service refusé est alors à présenter comme « architecture cible » dans le rapport.
`enable_custom_iam` et `enable_identity_center` restent à `false` dans le Lab.

> ⚠️ Le code n'a pas pu être exécuté par `terraform validate/plan` au moment de sa rédaction (pas d'accès au registre).
> Lancer `terraform validate` puis `plan` avant `apply` et corriger les éventuelles erreurs de version de fournisseur.

## Tests et preuves (captures pour le rapport)

| Objectif | Commande / action |
|---|---|
| HTTPS / ALB | `curl -k -I $(terraform output -raw web_url)` (le certificat auto-signé peut nécessiter `-k`) |
| Exposition directe réduite | `curl -k -m 5 https://$(terraform output -raw web_public_ip)/` → échec (SG : ALB uniquement) |
| Accès ALB | Vérifier l'écoute HTTPS sur le port 443 et l'association du WAF |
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
- **CloudFront désactivé** (`enable_cloudfront = false`) : l'accès passe directement par l'ALB/WAF. En l'absence de domaine et de certificat public de confiance, le certificat auto-signé peut déclencher un avertissement du navigateur. Les communications internes restent en TLS.
- **Certificats Nginx/app auto-signés** ; le certificat de l'EC2 #2 est publié (partie publique seulement) dans S3 et **vérifié** par l'EC2 #1.
- **EC2 #2 sans Internet** (pas de NAT payant) : pas de logs vers CloudWatch ; preuve d'activité par le heartbeat S3.
- **Buckets créés par CloudFormation** : le Lab refuse `s3:GetBucketObjectLockConfiguration` (SCP), que le fournisseur Terraform appelle à chaque lecture de `aws_s3_bucket`. La configuration (versioning, KMS, accès public, politiques) reste dans Terraform. `terraform destroy` **conserve** les 3 buckets (`DeletionPolicy: Retain`) : à vider puis supprimer depuis la console S3.
- **Bucket de logs en SSE-S3** (compatibilité CloudTrail/Config/ALB/Flow Logs).
- **Inspector** : `inspector2:Enable` est refusé par le Learner Lab → désactivé par défaut (architecture cible). Security Hub : essai gratuit de 30 jours.
- **AWS Config** : le Lab a déjà un enregistreur (limite : 1) ; le code le réutilise et ne crée que les 11 règles (`create_config_recorder = false`).
- **Identité** : `LabRole` est réutilisé partout dans le Lab (non conforme au moindre privilège) ; la version conforme est prête dans `iam.tf` pour un compte standard.

## Coûts et nettoyage

2 × `t3.micro`, 1 ALB et 1 WAF peuvent générer des coûts selon la durée d'utilisation et la région. CloudFront est désactivé dans cette configuration. Vérifier les tarifs AWS et le crédit Learner Lab avant le déploiement. **Détruire après la démo** :

```bash
terraform destroy
```
puis vider et supprimer les 3 buckets `medicare-tunis-*` dans la console S3.

**Toujours travailler dans le même dossier** : l'état Terraform (`terraform.tfstate`) y est stocké. Si vous dézippez une nouvelle version ailleurs, vous perdez l'état et `apply` échoue avec des erreurs « already exists » : détruire d'abord depuis l'ancien dossier (`terraform destroy -refresh=false`) ou copier l'ancien `terraform.tfstate`.

Si le Lab a été réinitialisé, supprimer `terraform.tfstate*` avant de relancer `terraform apply`.


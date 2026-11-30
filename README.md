# 🏥 MediCare Tunis — Infrastructure AWS sécurisée avec Terraform

![AWS](https://img.shields.io/badge/Cloud-AWS-orange?logo=amazonaws)
![Terraform](https://img.shields.io/badge/IaC-Terraform-7B42BC?logo=terraform)
![Security](https://img.shields.io/badge/Focus-Cloud%20Security-red)
![Project](https://img.shields.io/badge/Project-Academic-blue)

**Conception et déploiement d'une infrastructure Cloud AWS sécurisée pour une PME médicale**, à l'aide de Terraform et des services natifs AWS.

> Projet académique réalisé dans le cadre du module **Sécurité dans les Clouds — ING5-SSIR, Tek-Up**.  
> Le scénario MediCare Tunis utilise exclusivement des données fictives et constitue une preuve de concept (PoC).

---

## 📌 Présentation du projet

MediCare Tunis est un scénario de cabinet médical tunisien souhaitant migrer son système d'information vers AWS tout en renforçant la sécurité de ses applications et de ses données.

L'objectif est de concevoir une infrastructure Cloud qui assure :

- La protection des applications web et internes.
- La segmentation du réseau entre les composants publics et privés.
- Le chiffrement des données au repos et en transit.
- La journalisation et la surveillance des événements.
- La détection des activités suspectes.
- La notification des incidents de sécurité.
- L'automatisation de certaines actions de réponse aux incidents.
- La sauvegarde et la protection des données.

L'infrastructure est déployée à l'aide de **Terraform (Infrastructure as Code)** afin de rendre sa configuration reproductible et maintenable.

## 🏗️ Architecture de l'infrastructure

L'architecture repose sur un réseau AWS isolé dans un VPC, avec une séparation entre les ressources exposées à Internet et les ressources internes.

### Vue globale

```mermaid
flowchart TB
    Internet(("Internet"))
    WAF["AWS WAF"]
    ALB["Application Load Balancer<br/>HTTPS : 443"]

    subgraph AWS["AWS Cloud — MediCare Tunis"]
        subgraph VPC["VPC — 10.0.0.0/16"]
            subgraph Public["Sous-réseaux publics"]
                WEB["EC2 #1 — Web Server<br/>Nginx / HTTPS"]
                ALB
            end

            subgraph Private["Sous-réseau privé"]
                APP["EC2 #2 — Application interne"]
            end

            ENDPOINT["S3 Gateway Endpoint"]
        end

        S3[("Amazon S3<br/>Stockage sécurisé")]
        KMS["AWS KMS"]
    end

    Internet --> WAF
    WAF --> ALB
    ALB --> WEB
    WEB -->|"Communication TLS"| APP
    APP --> ENDPOINT
    ENDPOINT --> S3
    S3 -.->|"Chiffrement"| KMS
```

### Composants principaux

| Composant | Rôle |
|---|---|
| Amazon VPC | Isolation du réseau AWS |
| Public Subnets | Hébergement de l'ALB et du serveur Web |
| Private Subnet | Hébergement de l'application interne |
| Internet Gateway | Connectivité Internet du réseau public |
| Application Load Balancer | Point d'entrée HTTPS et distribution du trafic |
| AWS WAF | Protection contre les requêtes web malveillantes |
| Amazon EC2 | Hébergement des serveurs Web et applicatif |
| Amazon S3 | Stockage des données, sauvegardes et journaux |
| S3 Gateway Endpoint | Accès privé à S3 depuis le VPC |
| AWS KMS | Gestion des clés de chiffrement |

### Segmentation réseau

Le réseau est organisé autour de trois sous-réseaux :

- **Public Subnet A** : héberge le serveur Web EC2 et participe à l'architecture de l'ALB.
- **Public Subnet B** : deuxième sous-réseau public situé dans une autre Availability Zone, utilisé par l'ALB.
- **Private Subnet** : héberge le serveur applicatif interne, sans adresse IP publique.

Les Security Groups limitent les communications entre les différentes couches.

> **Limite de disponibilité :** l'ALB utilise deux sous-réseaux publics situés dans deux Availability Zones, mais les deux instances EC2 restent dans une seule Availability Zone. Le projet ne constitue donc pas une architecture applicative entièrement multi-AZ.

---

## 🔐 Sécurité du Cloud

La sécurité est intégrée à plusieurs niveaux de l'infrastructure.

### 1. Sécurité réseau

- Isolation des ressources dans un VPC dédié.
- Séparation des sous-réseaux publics et privés.
- Security Groups avec règles d'accès limitées.
- Restriction des communications entre les serveurs.
- Fermeture du SSH par défaut.
- Utilisation d'un S3 Gateway Endpoint pour l'accès à S3.

### 2. Protection des applications Web

**AWS WAF** est associé à l'Application Load Balancer afin de filtrer les requêtes HTTP/HTTPS.

Les mécanismes prévus dans la configuration comprennent :

- AWS Managed Rules.
- Protection contre certaines requêtes malveillantes.
- Limitation du nombre de requêtes par adresse IP.
- Journalisation des requêtes bloquées.
- Alarmes CloudWatch associées aux événements WAF.

**Application Load Balancer :**
- Point d'entrée de l'application.
- Écoute HTTPS sur le port 443 dans le mode sans CloudFront.
- Transmission du trafic vers le serveur Web EC2.

### 3. Chiffrement et protection des données

| Mécanisme | Utilisation |
|---|---|
| AWS KMS | Gestion des clés de chiffrement |
| SSE-KMS | Chiffrement des données S3 |
| EBS Encryption | Protection des volumes EC2 |
| TLS | Protection des communications |
| S3 Versioning | Conservation des versions des objets |
| S3 Public Access Block | Blocage de l'accès public |
| Bucket Policies | Contrôle des accès aux buckets |

Trois buckets S3 sont prévus pour séparer les données applicatives, les sauvegardes et les journaux.

### 4. Gestion des identités et des accès

Le projet prépare une approche basée sur le principe du moindre privilège :

- Rôles IAM dédiés aux composants applicatifs.
- Politiques IAM adaptées aux besoins des services.
- Séparation des responsabilités.
- Protection des ressources sensibles.
- Préparation de rôles humains avec MFA.

**Limitation AWS Learner Lab :** les rôles IAM personnalisés et IAM Identity Center sont désactivés par défaut. Le projet réutilise le rôle imposé par l'environnement Learner Lab.

---

## 🛡️ Détection, supervision et réponse aux incidents

Le projet intègre plusieurs mécanismes de surveillance et de détection.

### Architecture de supervision

```mermaid
flowchart TB
    subgraph Sources["Sources de sécurité"]
        CT["AWS CloudTrail"]
        CW["Amazon CloudWatch"]
        GD["Amazon GuardDuty"]
        CFG["AWS Config"]
        SH["AWS Security Hub"]
    end

    EB["Amazon EventBridge"]
    L["AWS Lambda<br/>Alert Handler"]
    SNS["Amazon SNS<br/>Notifications e-mail"]

    CT --> CW
    GD --> EB
    CFG --> EB
    SH --> EB
    EB --> L
    L --> SNS

    L -.-> Q["Security Group<br/>de quarantaine"]
    SNS --> MAIL["Notification"]
```

### Services de surveillance

| Service | Fonction |
|---|---|
| AWS CloudTrail | Traçabilité des événements et des appels API |
| Amazon CloudWatch | Journaux, métriques, alarmes et dashboard |
| Amazon GuardDuty | Détection des menaces et activités suspectes |
| AWS Config | Suivi de la configuration et règles de conformité |
| AWS Security Hub | Centralisation des résultats de sécurité |
| Amazon EventBridge | Déclenchement d'événements |
| AWS Lambda | Traitement automatisé des alertes |
| Amazon SNS | Envoi de notifications par e-mail |

### Automatisation de la réponse aux incidents

Une fonction AWS Lambda est prévue pour traiter les événements de sécurité transmis par EventBridge.

Pour les constats GuardDuty correspondant aux critères configurés, notamment une sévérité supérieure ou égale à 7, le mécanisme peut isoler une instance EC2 du projet en lui associant un Security Group de quarantaine.

Le mécanisme comprend :

1. Réception d'un événement de sécurité.
2. Transmission de l'événement par EventBridge.
3. Analyse et traitement par Lambda.
4. Vérification de l'instance concernée.
5. Application du Security Group de quarantaine si les conditions sont réunies.
6. Envoi d'une notification via SNS.

Le script `scripts/incident_response.sh` fournit également des actions de réponse manuelle aux incidents.

> Amazon Inspector est présent dans le code Terraform, mais désactivé par défaut dans le Learner Lab en raison des restrictions de permissions.

---

## 💾 Sauvegarde et continuité

Le projet prévoit une stratégie de sauvegarde pour améliorer la protection et la récupération des données.

Les mécanismes comprennent :

- AWS Backup Vault.
- Planification des sauvegardes.
- Rétention configurable des points de restauration.
- Stockage séparé des sauvegardes.
- Scripts de sauvegarde et de restauration S3.

La durée de rétention par défaut des points de restauration AWS Backup est de 35 jours.

---

## ⚙️ Infrastructure as Code — Terraform

L'ensemble de l'infrastructure est organisé en fichiers Terraform afin de séparer les responsabilités et faciliter la maintenance.

### Structure du projet

```text
Terraform_AWS_PME_MediCare_Tunis/
│
└── tf/
    │
    ├── versions.tf
    ├── variables.tf
    ├── data.tf
    ├── network.tf
    ├── edge.tf
    ├── compute.tf
    ├── storage.tf
    ├── iam.tf
    ├── identity_center.tf
    ├── monitoring.tf
    ├── detection.tf
    ├── backup.tf
    ├── outputs.tf
    │
    ├── lambda/
    │   └── alert_handler.py
    │
    ├── scripts/
    │   ├── security_audit.py
    │   ├── incident_response.sh
    │   ├── backup_s3.sh
    │   └── restore_backup.sh
    │
    ├── templates/
    │   ├── app_userdata.sh.tftpl
    │   └── web_userdata.sh.tftpl
    │
    └── docs/
        ├── CONFORMITE_CAHIER_DES_CHARGES.md
        └── politiques_iam.md
```

### Description des fichiers

| Fichier | Description |
|---|---|
| `versions.tf` | Configuration Terraform et providers |
| `variables.tf` | Variables et paramètres du projet |
| `data.tf` | Informations et ressources AWS existantes |
| `network.tf` | VPC, subnets, routes, Security Groups et endpoint S3 |
| `edge.tf` | ALB, AWS WAF et configuration TLS |
| `compute.tf` | Instances EC2 et configuration des serveurs |
| `storage.tf` | Buckets S3, KMS et politiques de stockage |
| `iam.tf` | Rôles et politiques IAM |
| `identity_center.tf` | Configuration préparée pour IAM Identity Center |
| `monitoring.tf` | CloudTrail, CloudWatch et SNS |
| `detection.tf` | GuardDuty, Config, Security Hub, EventBridge et Lambda |
| `backup.tf` | Configuration AWS Backup |
| `outputs.tf` | Informations de sortie Terraform |

---

## 🧰 Technologies utilisées

| Catégorie | Technologies |
|---|---|
| Cloud Computing | Amazon Web Services (AWS) |
| Infrastructure as Code | Terraform |
| Réseau | VPC, Subnets, Route Tables, Security Groups |
| Compute | Amazon EC2 |
| Load Balancing | Application Load Balancer |
| Web Security | AWS WAF |
| Stockage | Amazon S3 |
| Chiffrement | AWS KMS, TLS |
| IAM | AWS IAM |
| Monitoring | CloudWatch, CloudTrail |
| Threat Detection | GuardDuty, Security Hub, AWS Config |
| Automation | AWS Lambda, EventBridge |
| Notifications | Amazon SNS |
| Backup | AWS Backup |
| Scripting | Python, Bash |

---

## 🚀 Installation et déploiement

### Prérequis

- Un compte AWS Academy Learner Lab ou un compte AWS disposant des permissions nécessaires.
- Terraform version 1.5 ou supérieure.
- AWS CLI.
- Identifiants temporaires AWS valides.
- Une adresse e-mail pour recevoir les alertes SNS.

### 1. Cloner le dépôt

```bash
git clone https://github.com/maissahamdi047-sys/Terraform_AWS_MediCare_Tunis.git
cd Terraform_AWS_MediCare_Tunis/tf
```

### 2. Configurer les variables

Créer le fichier de configuration à partir du modèle :

```bash
cp terraform.tfvars.example terraform.tfvars
```

Modifier les variables nécessaires, notamment :

```hcl
project_name = "medicare-tunis"
aws_region   = "us-east-1"
alert_email  = "votre.email@exemple.com"

enable_cloudfront = false
```

Ne jamais publier le fichier `terraform.tfvars` contenant les paramètres personnels ou sensibles.

### 3. Configurer les identifiants AWS

Configurer les identifiants temporaires fournis par AWS Learner Lab à l'aide de l'AWS CLI.

Vérifier l'identité AWS :

```bash
aws sts get-caller-identity
```

### 4. Initialiser Terraform

```bash
terraform init
```

### 5. Vérifier la configuration

```bash
terraform fmt -recursive
terraform validate
```

### 6. Prévisualiser le déploiement

```bash
terraform plan
```

### 7. Déployer l'infrastructure

```bash
terraform apply
```

Confirmer l'opération lorsque Terraform le demande.

### 8. Consulter les informations de sortie

```bash
terraform output
```

Pour récupérer l'URL de l'application :

```bash
terraform output -raw web_url
```

Pour consulter l'adresse IP du serveur Web :

```bash
terraform output -raw web_public_ip
```

### 9. Confirmer l'abonnement SNS

Un e-mail de confirmation est envoyé à l'adresse configurée dans `alert_email`. Il faut confirmer cet abonnement pour recevoir les notifications.

---

## 🧪 Tests et vérifications

Les tests suivants permettent de vérifier les principaux mécanismes de sécurité. Ils doivent être réalisés uniquement sur l'environnement AWS du projet.

| Objectif | Vérification |
|---|---|
| Connectivité de l'application | Consulter `terraform output -raw web_url` |
| Protection WAF | Vérifier les journaux WAF dans CloudWatch |
| HTTPS | Vérifier l'accès HTTPS à l'ALB |
| Restriction SSH | Vérifier les règles du Security Group Web |
| Segmentation réseau | Examiner les règles entre Web EC2 et App EC2 |
| Chiffrement S3 | Vérifier la configuration SSE-KMS |
| Accès privé S3 | Vérifier le S3 Gateway Endpoint |
| Journalisation | Consulter les événements CloudTrail |
| Alarmes | Vérifier les alarmes CloudWatch |
| Notifications | Vérifier la réception des e-mails SNS |
| Sauvegarde | Vérifier les points de restauration AWS Backup |
| Audit de sécurité | Exécuter `security_audit.py` |

Exécuter le script d'audit :

```bash
python3 scripts/security_audit.py --project medicare-tunis
```

Les scripts de sauvegarde et de réponse aux incidents sont disponibles dans le dossier `scripts/`.

---

## ⚠️ Limites et choix techniques

Ce projet est une preuve de concept réalisée dans un environnement AWS Learner Lab. Certaines fonctionnalités dépendent des permissions et des services autorisés par cet environnement.

| Élément | État dans la configuration |
|---|---|
| CloudFront | Désactivé (`enable_cloudfront = false`) |
| ALB | Activé par défaut |
| AWS WAF | Activé avec l'ALB |
| Amazon Inspector | Désactivé par défaut |
| IAM Identity Center | Désactivé par défaut |
| Rôles IAM personnalisés | Désactivés par défaut |
| Multi-AZ applicatif | Non implémenté |
| NAT Gateway | Non déployé |

Autres compromis :

- Le certificat utilisé dans le mode ALB sans CloudFront est auto-signé : les navigateurs peuvent afficher un avertissement de confiance.
- Les communications internes utilisent TLS, mais la configuration doit être évaluée avant une utilisation en production.
- L'ALB utilise deux sous-réseaux publics dans deux Availability Zones, mais les instances Web et App ne sont pas réparties sur plusieurs AZ.
- L'instance applicative privée ne dispose pas d'un accès Internet via NAT Gateway.
- Certains services AWS peuvent être refusés par les politiques du Learner Lab.
- La configuration IAM conforme au moindre privilège est préparée dans le code, mais les restrictions du Lab imposent l'utilisation de son rôle existant.

Les composants désactivés ou indisponibles doivent être présentés comme des éléments préparés ou comme des améliorations de l'architecture cible, et non comme des fonctionnalités effectivement déployées.

---

## 🧹 Nettoyage des ressources

Pour supprimer les ressources gérées par Terraform :

```bash
terraform destroy
```

**Attention :** les buckets S3 sont configurés pour être conservés lors de la destruction de l'infrastructure. Il faut vérifier leur contenu et les supprimer manuellement depuis la console AWS si leur suppression est souhaitée.

Les ressources et les données importantes doivent être sauvegardées avant toute opération de nettoyage.

---

## 🔒 Bonnes pratiques Git et sécurité

Avant de publier le projet sur GitHub :

- Ne jamais publier `terraform.tfstate` ou `terraform.tfstate.backup`.
- Ne jamais publier `terraform.tfvars`.
- Ne jamais publier des clés privées ou des identifiants AWS.
- Conserver uniquement `terraform.tfvars.example` avec des valeurs fictives.
- Vérifier les fichiers suivis par Git avant chaque `git push`.

Exemple de `.gitignore` :

```gitignore
.terraform/
*.tfstate
*.tfstate.*
terraform.tfvars
terraform.tfvars.json
*.tfplan
crash.log
crash.*.log
.env
.env.*
*.pem
*.key
*.p12
*.pfx
```

Si un fichier sensible a déjà été publié dans l'historique Git, l'ajout au `.gitignore` ne suffit pas : il faut traiter son retrait de l'historique et renouveler les identifiants exposés.

---

## 🎯 Objectifs pédagogiques

Ce projet permet de mettre en pratique plusieurs compétences :

- Conception d'une architecture Cloud AWS.
- Déploiement automatisé avec Terraform.
- Segmentation et sécurisation d'un réseau VPC.
- Protection d'applications Web avec AWS WAF.
- Gestion des identités et des permissions IAM.
- Chiffrement des données avec AWS KMS.
- Centralisation des journaux et supervision.
- Détection des menaces et gestion des alertes.
- Automatisation de la réponse aux incidents.
- Sauvegarde et continuité des services.

## 👩‍💻 Auteur

**Maissa Hamdi**

Étudiante en ingénierie informatique — spécialité cybersécurité  
Tek-Up — Tunisie

- GitHub : [maissahamdi047-sys](https://github.com/maissahamdi047-sys)
- LinkedIn : [Maissa Hamdi](https://www.linkedin.com/in/maissa-hamdi-04a75a390/)

---

*Projet académique — Sécurité dans les Clouds — MediCare Tunis.*

# Infrastructure AWS sécurisée pour une PME — Terraform

**Projet : MediCare Tunis**  
**Contexte :** Projet académique – Sécurité dans les Clouds  
**Formation :** Cycle ingénieur en cybersécurité – Tek-UP  
**Environnement :** AWS Learner Lab + Terraform

---

## 1. Présentation du projet

Ce projet consiste à concevoir et déployer une infrastructure Cloud AWS sécurisée pour une PME fictive du secteur médical : **MediCare Tunis**.

L'objectif est de mettre en place une architecture permettant d'héberger un portail web et une application interne, tout en intégrant des mécanismes de sécurité, de supervision, de détection des menaces et de sauvegarde.

Les données utilisées dans ce projet sont fictives.

### Objectifs principaux

- Concevoir une infrastructure réseau segmentée avec Amazon VPC.
- Sécuriser les accès web avec AWS WAF et Application Load Balancer.
- Héberger les applications sur des instances Amazon EC2.
- Protéger les données stockées dans Amazon S3 avec AWS KMS.
- Mettre en place la journalisation et la supervision avec CloudTrail et CloudWatch.
- Automatiser certaines actions de réponse aux incidents.
- Configurer des mécanismes de sauvegarde avec AWS Backup.
- Automatiser le déploiement de l'infrastructure avec Terraform.

---

## 2. Architecture AWS

![Architecture AWS sécurisée MediCare Tunis](tf/docs/architecture-medicare-aws.png)

*Vue d'ensemble de l'architecture cible et des principaux flux. Les services optionnels ou désactivés dans AWS Learner Lab ne doivent pas être considérés comme effectivement déployés.*

### 2.1. Composants principaux

| Service AWS | Rôle |
|---|---|
| Amazon VPC | Isolation du réseau Cloud |
| Public Subnets | Hébergement du point d'entrée et du serveur Web |
| Private Subnet | Hébergement de l'application interne |
| Internet Gateway | Communication avec Internet |
| Application Load Balancer | Distribution du trafic entrant |
| AWS WAF | Protection contre les attaques Web |
| Amazon EC2 | Hébergement des composants applicatifs |
| Amazon S3 | Stockage des données et des journaux |
| AWS KMS | Gestion des clés de chiffrement |
| S3 Gateway Endpoint | Accès privé à S3 depuis le VPC |
| AWS CloudTrail | Traçabilité des opérations API |
| Amazon CloudWatch | Supervision et alertes |
| Amazon SNS | Notification par e-mail |
| AWS Lambda | Automatisation de certaines réponses |
| Amazon EventBridge | Déclenchement d'événements |
| AWS Backup | Gestion des sauvegardes |

### 2.2. Flux réseau

```text
                         INTERNET
                             |
                             v
                         AWS WAF
                             |
                             v
                  Application Load Balancer
                         HTTPS : 443
                             |
                             v
                   EC2 #1 - Nginx
                    Public Subnet
                             |
                     Communication TLS
                             |
                             v
                  EC2 #2 - Application
                    Private Subnet
                             |
                             v
                    S3 Gateway Endpoint
                             |
                             v
                       Amazon S3
                             |
                             v
                         AWS KMS
```

### 2.3. Répartition réseau

L'infrastructure utilise un VPC avec le bloc CIDR `10.0.0.0/16`.

- Deux sous-réseaux publics répartis sur deux Availability Zones pour l'Application Load Balancer.
- Un sous-réseau privé pour l'application interne.
- Une instance EC2 Web dans le sous-réseau public.
- Une instance EC2 applicative dans le sous-réseau privé.

**Remarque :** L'ALB est réparti sur deux Availability Zones, mais les deux instances EC2 sont situées dans une seule AZ. L'application ne dispose donc pas d'une redondance complète multi-AZ.

---

## 3. Sécurité de l'infrastructure

### 3.1. Sécurité réseau

- Segmentation entre les sous-réseaux publics et privés.
- Utilisation de Security Groups pour contrôler les communications.
- Accès à l'application interne limité aux flux autorisés.
- Communication TLS entre les composants applicatifs.
- Utilisation d'un S3 Gateway Endpoint pour les accès à Amazon S3.

### 3.2. Sécurité Web

AWS WAF est associé à l'Application Load Balancer afin de filtrer le trafic entrant.

Les mécanismes prévus comprennent :

- Protection contre certaines attaques Web.
- Règles de filtrage des requêtes.
- Limitation du débit des requêtes.
- Journalisation des événements WAF.
- Alertes CloudWatch liées aux événements de sécurité.

### 3.3. Protection des données

Les données stockées dans Amazon S3 bénéficient de plusieurs mécanismes :

- Chiffrement côté serveur avec AWS KMS.
- Activation du versioning.
- Blocage des accès publics.
- Contrôle des accès aux buckets.
- Utilisation de politiques de sécurité adaptées.

### 3.4. Gestion des identités et des accès

Le projet prévoit une gestion des permissions basée sur IAM.

Dans l'environnement AWS Learner Lab, le rôle fourni par le laboratoire peut être réutilisé en raison des restrictions de création de rôles personnalisés.

Les rôles IAM personnalisés et AWS IAM Identity Center sont prévus pour une version cible sur un compte AWS standard, mais ne sont pas activés dans la configuration Learner Lab.

---

## 4. Supervision et détection

La supervision repose principalement sur AWS CloudTrail et Amazon CloudWatch.

### AWS CloudTrail
- Traçabilité des opérations effectuées sur les ressources AWS.
- Journalisation des appels API.
- Suivi des événements liés à la sécurité.

### Amazon CloudWatch
- Centralisation des journaux.
- Surveillance des métriques.
- Configuration d'alarmes.
- Tableau de bord de supervision.
- Notifications en cas d'événements particuliers.

### Services complémentaires prévus

Le projet comporte également des composants optionnels de détection et de conformité :

- Amazon GuardDuty.
- AWS Config.
- AWS Security Hub.
- Amazon Inspector.

**Attention :** leur disponibilité dépend des autorisations du Learner Lab et de leur activation dans la configuration Terraform. Ils ne doivent être présentés comme déployés qu'après vérification.

---

## 5. Réponse aux incidents

Le projet prévoit une automatisation de certaines actions de réponse aux incidents.

Le mécanisme repose sur les composants suivants :

```text
Événement de sécurité
        |
        v
   EventBridge
        |
        v
      Lambda
        |
        v
       SNS
        |
        v
Notification par e-mail
```

Une fonctionnalité d'auto-confinement est également prévue pour certains événements de sécurité, selon les conditions configurées dans le projet.

Un script de réponse manuelle aux incidents est disponible dans le dossier `scripts/`.

---

## 6. Sauvegarde et restauration

AWS Backup est utilisé pour organiser les sauvegardes des ressources prises en charge.

Le projet comprend également des scripts permettant de faciliter les opérations de sauvegarde et de restauration des données S3.

Les objectifs sont :

- Préserver la disponibilité des données.
- Réduire les risques de perte de données.
- Faciliter la restauration.
- Améliorer la continuité des services.

La durée de conservation configurée pour le plan de sauvegarde est de 35 jours.

---

## 7. Technologies utilisées

| Catégorie | Technologies |
|---|---|
| Cloud Computing | AWS |
| Infrastructure as Code | Terraform |
| Réseau | Amazon VPC, Subnets, Internet Gateway |
| Sécurité Web | AWS WAF, Application Load Balancer |
| Calcul | Amazon EC2 |
| Stockage | Amazon S3 |
| Chiffrement | AWS KMS |
| Supervision | CloudWatch, CloudTrail |
| Automatisation | AWS Lambda, EventBridge |
| Notifications | Amazon SNS |
| Sauvegarde | AWS Backup |
| Scripts | Python, Bash |

---

## 8. Structure du projet

```text
Terraform_AWS_PME_MediCare_Tunis/
│
├── versions.tf
├── variables.tf
├── data.tf
├── terraform.tfvars.example
│
├── network.tf
├── edge.tf
├── compute.tf
├── storage.tf
├── monitoring.tf
├── detection.tf
├── backup.tf
├── iam.tf
├── identity_center.tf
│
├── templates/
│
├── lambda/
│
├── scripts/
│   ├── security_audit.py
│   ├── incident_response.sh
│   ├── backup_s3.sh
│   └── restore_backup.sh
│
├── docs/
│   ├── architecture-medicare-aws.png
│   └── CONFORMITE_CAHIER_DES_CHARGES.md
│
└── README.md
```

---

## 9. Installation et déploiement

### Prérequis

- Un compte AWS Learner Lab actif.
- Terraform version 1.5 ou supérieure.
- AWS CLI.
- Git.

### Étape 1 : Configuration AWS

Démarrer AWS Learner Lab, puis accéder à :

`AWS Details → AWS CLI → Show`

Récupérer les identifiants temporaires et configurer AWS CLI avec les informations fournies, notamment le `aws_session_token`.

### Étape 2 : Cloner le dépôt

```bash
git clone <URL_DU_DEPOT>
cd Terraform_AWS_PME_MediCare_Tunis
```

### Étape 3 : Configurer Terraform

```bash
cp terraform.tfvars.example terraform.tfvars
```

Modifier les variables nécessaires, notamment l'adresse e-mail destinée aux notifications.

### Étape 4 : Initialiser Terraform

```bash
terraform init
```

### Étape 5 : Vérifier la configuration

```bash
terraform fmt -recursive
terraform validate
terraform plan
```

### Étape 6 : Déployer l'infrastructure

```bash
terraform apply
```

Confirmer l'exécution lorsque Terraform le demande.

### Étape 7 : Vérifier le déploiement

```bash
terraform output
```

Vérifier notamment les informations de connexion à l'application et les ressources créées.

**Important :** AWS Learner Lab impose certaines restrictions sur les services et les permissions. Si un service est refusé, vérifier les variables d'activation dans `terraform.tfvars` et adapter la configuration.

---

## 10. Tests et validation

Les tests suivants permettent de vérifier différents aspects de l'infrastructure.

| Test | Objectif |
|---|---|
| Accès HTTPS à l'ALB | Vérifier l'accessibilité du portail |
| Association WAF | Vérifier la protection du point d'entrée |
| Segmentation réseau | Vérifier les restrictions entre les sous-réseaux |
| SSH | Vérifier que les accès non autorisés sont bloqués |
| Communication TLS interne | Vérifier la communication entre les composants |
| Chiffrement S3 | Vérifier la configuration KMS |
| CloudTrail | Vérifier la journalisation des opérations |
| CloudWatch | Vérifier les métriques et les alarmes |
| SNS | Vérifier la réception des notifications |
| AWS Backup | Vérifier la configuration des sauvegardes |

Exemple de vérification de l'accès Web :

```bash
terraform output web_url
```

Exemple de vérification des ressources :

```bash
terraform state list
```

---

## 11. Limites et compromis techniques

Certaines fonctionnalités sont adaptées aux contraintes de l'environnement AWS Learner Lab.

- **CloudFront :** désactivé dans la configuration actuelle.
- **Multi-AZ :** l'ALB utilise deux AZ, mais les deux instances EC2 restent dans une seule AZ.
- **NAT Gateway :** aucun NAT Gateway n'est déployé dans la configuration analysée.
- **AWS Inspector :** désactivé par défaut en raison des restrictions du laboratoire.
- **IAM Identity Center :** non activé dans la configuration Learner Lab.
- **Rôles IAM personnalisés :** non activés dans cette configuration.
- **Certificats TLS :** certains certificats utilisés dans le laboratoire peuvent être auto-signés et déclencher un avertissement du navigateur.
- **Buckets S3 :** leur suppression peut nécessiter une intervention manuelle selon leur configuration de rétention.

Ces limites doivent être prises en compte lors de la présentation du projet et de l'évaluation de son niveau de déploiement réel.

---

## 12. Coûts et nettoyage

Même dans un environnement de laboratoire, certains services AWS peuvent entraîner des coûts ou consommer des crédits.

Il est recommandé de vérifier les ressources actives et les tarifs AWS avant chaque déploiement.

Pour supprimer les ressources gérées par Terraform :

```bash
terraform destroy
```

Les buckets S3 configurés avec une politique de conservation peuvent nécessiter une suppression manuelle après vidage de leur contenu.

**Attention :** conserver le fichier `terraform.tfstate` dans le même dossier de travail. Il permet à Terraform de suivre les ressources déployées.

Ne jamais publier les fichiers suivants sur GitHub :

- `terraform.tfstate`
- `terraform.tfstate.backup`
- `terraform.tfvars`
- Les identifiants AWS
- Les clés et secrets

---

## 13. Objectifs pédagogiques

Ce projet permet de mettre en pratique plusieurs compétences :

- Conception d'architectures Cloud AWS.
- Infrastructure as Code avec Terraform.
- Segmentation et sécurisation réseau.
- Protection des applications Web.
- Gestion des identités et des permissions.
- Chiffrement et protection des données.
- Supervision et journalisation.
- Détection et réponse aux incidents.
- Automatisation des opérations de sécurité.

---

## 14. Conclusion

Le projet **MediCare Tunis** propose une infrastructure Cloud AWS conçue autour de la sécurité, de la supervision et de la protection des données.

L'utilisation de Terraform permet d'automatiser la création et la gestion des ressources, tandis que les services de sécurité AWS contribuent à renforcer la protection de l'environnement.

Ce projet constitue une mise en pratique des concepts de **Cloud Security, Infrastructure as Code et Security Automation** dans un scénario réaliste de migration vers le Cloud.

---

**Projet académique – Tek-UP**  
*Infrastructure AWS sécurisée pour une PME – MediCare Tunis*

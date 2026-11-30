variable "aws_region" {
  description = "Region AWS (le Learner Lab fonctionne en us-east-1 ou us-west-2)."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Prefixe des ressources (minuscules, chiffres, tirets)."
  type        = string
  default     = "medicare-tunis"
}

variable "alert_email" {
  description = "Adresse e-mail qui recoit les alertes de securite (SNS). Une confirmation est envoyee."
  type        = string
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  type    = string
  default = "10.0.1.0/24"
}

variable "private_subnet_cidr" {
  type    = string
  default = "10.0.2.0/24"
}

variable "instance_type" {
  description = "Type des deux instances EC2 (t3.micro suffit pour le PoC)."
  type        = string
  default     = "t3.micro"
}

variable "ssh_allowed_cidrs" {
  description = "CIDR autorises en SSH (port 22) sur l'EC2 #1. Liste vide = SSH ferme (recommande)."
  type        = list(string)
  default     = []
}

variable "log_retention_days" {
  description = "Retention des CloudWatch Logs (jours)."
  type        = number
  default     = 30
}

variable "backup_retention_days" {
  description = "Retention des points de restauration AWS Backup (jours)."
  type        = number
  default     = 35
}

# --- Interrupteurs : desactiver ce qui n'est pas disponible dans votre Learner Lab ---
variable "enable_cloudtrail_to_cloudwatch" {
  description = "Envoie CloudTrail vers CloudWatch Logs (necessite LabRole)."
  type        = bool
  default     = true
}

variable "enable_guardduty" {
  type    = bool
  default = true
}

variable "enable_config" {
  description = "Active AWS Config (bonus)."
  type        = bool
  default     = true
}

variable "create_config_recorder" {
  description = "Creer l'enregistreur AWS Config. Le Learner Lab en a deja un (limite : 1 par region) : laisser false pour reutiliser l'existant et ne creer que les regles."
  type        = bool
  default     = false
}

variable "create_config_service_linked_role" {
  description = "Creer le role service-linked AWSServiceRoleForConfig (mettre true s'il n'existe pas encore)."
  type        = bool
  default     = false
}

variable "enable_backup" {
  description = "Active AWS Backup (plan quotidien). Sinon utiliser scripts/backup_s3.sh."
  type        = bool
  default     = true
}

# --- Architecture cible : composants "Optional" du schema ---
variable "enable_alb_waf" {
  description = "ALB + WAF devant l'EC2 #1 (necessite un 2e sous-reseau public dans une autre AZ, impose par l'ALB)."
  type        = bool
  default     = true
}

variable "enable_cloudfront" {
  description = "CloudFront devant l'ALB (ignore si enable_alb_waf = false)."
  type        = bool
  default     = true
}

variable "alb_public_subnet_b_cidr" {
  description = "2e sous-reseau public, utilise UNIQUEMENT par l'ALB (les EC2 restent dans une seule AZ)."
  type        = string
  default     = "10.0.3.0/24"
}

variable "waf_rate_limit" {
  description = "Requetes max par IP sur 5 minutes avant blocage WAF."
  type        = number
  default     = 500
}

variable "enable_security_hub" {
  description = "Active Security Hub (standard AWS Foundational Security Best Practices)."
  type        = bool
  default     = true
}

variable "enable_inspector" {
  description = "Active Amazon Inspector. REFUSE par le Learner Lab (inspector2:Enable) : false par defaut, a presenter comme architecture cible."
  type        = bool
  default     = false
}

variable "enable_flow_logs" {
  description = "VPC Flow Logs vers le bucket de logs S3."
  type        = bool
  default     = true
}

variable "enable_auto_containment" {
  description = "La Lambda isole automatiquement (SG de quarantaine) une EC2 du projet visee par un constat GuardDuty de severite >= 7."
  type        = bool
  default     = true
}

# --- Identite et acces (Zero Trust) : INDISPONIBLE dans le Learner Lab (iam:CreateRole refuse) ---
variable "enable_custom_iam" {
  description = "Roles IAM dedies (moindre privilege, separation des taches, MFA) a la place de LabRole. Impossible dans le Learner Lab : a activer sur un compte AWS standard."
  type        = bool
  default     = false
}

variable "enable_identity_center" {
  description = "IAM Identity Center : permission sets + groupes (necessite AWS Organizations, absent du Learner Lab)."
  type        = bool
  default     = false
}

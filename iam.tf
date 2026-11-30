# =====================================================================
# Identite et acces - Zero Trust (architecture cible)
# Dans le Learner Lab, iam:CreateRole est refuse : enable_custom_iam = false et tout
# passe par LabRole. Sur un compte AWS standard, enable_custom_iam = true cree :
#   - 1 role par charge de travail (moindre privilege)
#   - 4 roles humains avec MFA obligatoire et separation des taches
# =====================================================================

locals {
  iam_on = var.enable_custom_iam
  role_lab_arn        = data.aws_iam_role.lab.arn

  # Roles effectivement utilises par le reste de l'infrastructure
  web_profile_name    = local.iam_on ? aws_iam_instance_profile.web[0].name : data.aws_iam_instance_profile.lab.name
  app_profile_name    = local.iam_on ? aws_iam_instance_profile.app[0].name : data.aws_iam_instance_profile.lab.name
  lambda_role_arn     = local.iam_on ? aws_iam_role.lambda[0].arn : local.role_lab_arn
  cloudtrail_role_arn = local.iam_on ? aws_iam_role.cloudtrail[0].arn : local.role_lab_arn
  backup_role_arn     = local.iam_on ? aws_iam_role.backup[0].arn : local.role_lab_arn
}

# ---------------- Politiques (toujours evaluees, utilisees si iam_on) ----------------
data "aws_iam_policy_document" "web" {
  statement {
    sid       = "NginxLogsToCloudWatch"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = [aws_cloudwatch_log_group.web.arn, "${aws_cloudwatch_log_group.web.arn}:*"]
  }
  statement {
    sid       = "ReadAppPublicCertificate"
    actions   = ["s3:GetObject"]
    resources = ["${local.bucket_arn["data"]}/tls/*"]
  }
  statement {
    sid       = "DecryptCertificate"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.data.arn]
  }
}

data "aws_iam_policy_document" "app" {
  statement {
    sid       = "WriteHeartbeatAndCertificate"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn["data"]}/heartbeat/*", "${local.bucket_arn["data"]}/tls/*"]
  }
  statement {
    sid       = "EncryptWithProjectKey"
    actions   = ["kms:GenerateDataKey", "kms:Encrypt", "kms:Decrypt"]
    resources = [aws_kms_key.data.arn]
  }
}

data "aws_iam_policy_document" "lambda" {
  statement {
    sid       = "OwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }
  statement {
    sid       = "PublishAlerts"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }
  statement {
    sid       = "UseSnsKey"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.sns.arn]
  }
  statement {
    sid       = "DescribeForContainment"
    actions   = ["ec2:DescribeInstances"]
    resources = ["*"]
  }
  statement {
    sid       = "IsolateProjectInstancesOnly"
    actions   = ["ec2:ModifyInstanceAttribute"]
    resources = ["arn:aws:ec2:${var.aws_region}:${local.account_id}:instance/*"]
    condition {
      test     = "StringEquals"
      variable = "ec2:ResourceTag/Project"
      values   = [var.project_name]
    }
  }
  statement {
    sid       = "AttachSecurityGroups"
    actions   = ["ec2:ModifyInstanceAttribute"]
    resources = ["arn:aws:ec2:${var.aws_region}:${local.account_id}:security-group/*"]
  }
}

# Responsable incident : confiner et preserver les preuves, sans pouvoir supprimer.
data "aws_iam_policy_document" "responder" {
  statement {
    sid       = "ContainAndSnapshot"
    actions = [
      "ec2:DescribeInstances", "ec2:DescribeSecurityGroups", "ec2:DescribeVolumes",
      "ec2:CreateSecurityGroup", "ec2:ModifyInstanceAttribute", "ec2:CreateSnapshot",
      "ec2:CreateTags", "ec2:StopInstances", "iam:UpdateAccessKey", "iam:ListAccessKeys",
      "guardduty:Get*", "guardduty:List*", "cloudtrail:LookupEvents"
    ]
    resources = ["*"]
  }
  statement {
    sid       = "WriteEvidence"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn["logs"]}/incidents/*"]
  }
  statement {
    sid       = "NoDestruction"
    effect    = "Deny"
    actions   = ["ec2:TerminateInstances", "ec2:DeleteSnapshot", "s3:DeleteObject*", "logs:Delete*"]
    resources = ["*"]
  }
}

# Operateur de donnees : lecture/ecriture sur le seul bucket de donnees, jamais sa configuration.
data "aws_iam_policy_document" "data_operator" {
  statement {
    sid       = "ReadWriteDataBucket"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:ListBucket"]
    resources = [local.bucket_arn["data"], "${local.bucket_arn["data"]}/*"]
  }
  statement {
    sid       = "UseDataKey"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.data.arn]
  }
  statement {
    sid       = "NoPermanentDeleteNoPolicyChange"
    effect    = "Deny"
    actions   = ["s3:DeleteObjectVersion", "s3:PutBucketPolicy", "s3:PutBucketPublicAccessBlock", "s3:DeleteBucket*"]
    resources = ["*"]
  }
}

# Garde-fou de l'administrateur : il ne peut pas effacer les preuves ni couper la detection.
data "aws_iam_policy_document" "admin_guardrails" {
  statement {
    sid    = "ProtectAuditAndDetection"
    effect = "Deny"
    actions = [
      "cloudtrail:StopLogging", "cloudtrail:DeleteTrail", "cloudtrail:UpdateTrail",
      "guardduty:DeleteDetector", "guardduty:DisassociateFromMasterAccount",
      "config:StopConfigurationRecorder", "config:DeleteConfigurationRecorder",
      "securityhub:DisableSecurityHub", "kms:ScheduleKeyDeletion", "kms:DisableKey",
      "logs:DeleteLogGroup", "backup:DeleteBackupVault", "backup:DeleteRecoveryPoint"
    ]
    resources = ["*"]
  }
}

# ---------------- Roles de charge de travail ----------------
data "aws_iam_policy_document" "assume_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "assume_lambda" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "assume_cloudtrail" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "assume_backup" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "web" {
  count              = local.iam_on ? 1 : 0
  name               = "${local.name}-ec2-web-role"
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

resource "aws_iam_role_policy" "web" {
  count  = local.iam_on ? 1 : 0
  name   = "least-privilege"
  role   = aws_iam_role.web[0].id
  policy = data.aws_iam_policy_document.web.json
}

# Necessaire pour l'inventaire Inspector (scan base sur l'agent SSM).
resource "aws_iam_role_policy_attachment" "web_ssm" {
  count      = local.iam_on ? 1 : 0
  role       = aws_iam_role.web[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "web" {
  count = local.iam_on ? 1 : 0
  name  = "${local.name}-ec2-web-profile"
  role  = aws_iam_role.web[0].name
}

resource "aws_iam_role" "app" {
  count              = local.iam_on ? 1 : 0
  name               = "${local.name}-ec2-app-role"
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

resource "aws_iam_role_policy" "app" {
  count  = local.iam_on ? 1 : 0
  name   = "least-privilege"
  role   = aws_iam_role.app[0].id
  policy = data.aws_iam_policy_document.app.json
}

resource "aws_iam_instance_profile" "app" {
  count = local.iam_on ? 1 : 0
  name  = "${local.name}-ec2-app-profile"
  role  = aws_iam_role.app[0].name
}

resource "aws_iam_role" "lambda" {
  count              = local.iam_on ? 1 : 0
  name               = "${local.name}-alert-handler-role"
  assume_role_policy = data.aws_iam_policy_document.assume_lambda.json
}

resource "aws_iam_role_policy" "lambda" {
  count  = local.iam_on ? 1 : 0
  name   = "least-privilege"
  role   = aws_iam_role.lambda[0].id
  policy = data.aws_iam_policy_document.lambda.json
}

resource "aws_iam_role" "cloudtrail" {
  count              = local.iam_on ? 1 : 0
  name               = "${local.name}-cloudtrail-cwl-role"
  assume_role_policy = data.aws_iam_policy_document.assume_cloudtrail.json
}

resource "aws_iam_role_policy" "cloudtrail" {
  count = local.iam_on && var.enable_cloudtrail_to_cloudwatch ? 1 : 0
  name  = "write-trail-logs"
  role  = aws_iam_role.cloudtrail[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "${aws_cloudwatch_log_group.trail[0].arn}:*"
    }]
  })
}

resource "aws_iam_role" "backup" {
  count              = local.iam_on ? 1 : 0
  name               = "${local.name}-backup-role"
  assume_role_policy = data.aws_iam_policy_document.assume_backup.json
}

resource "aws_iam_role_policy_attachment" "backup" {
  for_each = local.iam_on ? toset([
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup",
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores",
    "arn:aws:iam::aws:policy/AWSBackupServiceRolePolicyForS3Backup",
    "arn:aws:iam::aws:policy/AWSBackupServiceRolePolicyForS3Restore",
  ]) : toset([])
  role       = aws_iam_role.backup[0].name
  policy_arn = each.value
}

# ---------------- Roles humains : MFA obligatoire, sessions courtes ----------------
data "aws_iam_policy_document" "assume_human_mfa" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
    condition {
      test     = "Bool"
      variable = "aws:MultiFactorAuthPresent"
      values   = ["true"]
    }
    condition {
      test     = "NumericLessThan"
      variable = "aws:MultiFactorAuthAge"
      values   = ["3600"]
    }
  }
}

locals {
  human_roles = {
    cloud-admin        = { has_inline = true, managed = ["arn:aws:iam::aws:policy/PowerUserAccess"], inline = data.aws_iam_policy_document.admin_guardrails.json }
    soc-auditor        = { has_inline = false, managed = ["arn:aws:iam::aws:policy/SecurityAudit", "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"], inline = null }
    incident-responder = { has_inline = true, managed = [], inline = data.aws_iam_policy_document.responder.json }
    data-operator      = { has_inline = true, managed = [], inline = data.aws_iam_policy_document.data_operator.json }
  }

  human_managed = merge([
    for role, cfg in local.human_roles : {
      for arn in cfg.managed : "${role}|${arn}" => { role = role, arn = arn }
    }
  ]...)
}

resource "aws_iam_role" "human" {
  for_each             = { for k, v in local.human_roles : k => v if local.iam_on }
  name                 = "${local.name}-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.assume_human_mfa.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "human" {
  for_each = { for k, v in local.human_roles : k => v if local.iam_on && v.has_inline }
  name     = "least-privilege"
  role     = aws_iam_role.human[each.key].id
  policy   = each.value.inline
}

resource "aws_iam_role_policy_attachment" "human" {
  for_each   = { for k, v in local.human_managed : k => v if local.iam_on }
  role       = aws_iam_role.human[each.value.role].name
  policy_arn = each.value.arn
}

# Mots de passe forts pour d'eventuels utilisateurs IAM.
resource "aws_iam_account_password_policy" "strict" {
  count                          = local.iam_on ? 1 : 0
  minimum_password_length        = 14
  require_lowercase_characters   = true
  require_uppercase_characters   = true
  require_numbers                = true
  require_symbols                = true
  max_password_age               = 90
  password_reuse_prevention      = 12
  allow_users_to_change_password = true
}

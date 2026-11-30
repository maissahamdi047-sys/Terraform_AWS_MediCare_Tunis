# ---------------- GuardDuty (essai gratuit 30 jours) ----------------
resource "aws_guardduty_detector" "main" {
  count                        = var.enable_guardduty ? 1 : 0
  enable                       = true
  finding_publishing_frequency = "FIFTEEN_MINUTES"
}

# ---------------- AWS Config (bonus) ----------------
resource "aws_iam_service_linked_role" "config" {
  count            = var.enable_config && var.create_config_recorder && var.create_config_service_linked_role ? 1 : 0
  aws_service_name = "config.amazonaws.com"
}

resource "aws_config_configuration_recorder" "main" {
  count    = var.enable_config && var.create_config_recorder ? 1 : 0
  name     = "${local.name}-recorder"
  role_arn = "arn:aws:iam::${local.account_id}:role/aws-service-role/config.amazonaws.com/AWSServiceRoleForConfig"

  recording_group {
    all_supported                 = true
    include_global_resource_types = false
  }

  depends_on = [aws_iam_service_linked_role.config]
}

resource "aws_config_delivery_channel" "main" {
  count          = var.enable_config && var.create_config_recorder ? 1 : 0
  name           = "${local.name}-channel"
  s3_bucket_name = local.bucket_name["logs"]
  s3_key_prefix  = "config"

  depends_on = [aws_config_configuration_recorder.main, aws_s3_bucket_policy.logs]
}

resource "aws_config_configuration_recorder_status" "main" {
  count      = var.enable_config && var.create_config_recorder ? 1 : 0
  name       = aws_config_configuration_recorder.main[0].name
  is_enabled = true

  depends_on = [aws_config_delivery_channel.main]
}

locals {
  config_rules = {
    s3-public-read-prohibited  = "S3_BUCKET_PUBLIC_READ_PROHIBITED"
    s3-public-write-prohibited = "S3_BUCKET_PUBLIC_WRITE_PROHIBITED"
    s3-encryption-enabled      = "S3_BUCKET_SERVER_SIDE_ENCRYPTION_ENABLED"
    s3-versioning-enabled      = "S3_BUCKET_VERSIONING_ENABLED"
    encrypted-volumes          = "ENCRYPTED_VOLUMES"
    ssh-disabled               = "INCOMING_SSH_DISABLED"
    cloudtrail-enabled         = "CLOUD_TRAIL_ENABLED"
    ec2-imdsv2-required        = "EC2_IMDSV2_CHECK"
    kms-key-rotation           = "CMK_BACKING_KEY_ROTATION_ENABLED"
    sns-encrypted-kms          = "SNS_ENCRYPTED_KMS"
    vpc-flow-logs-enabled      = "VPC_FLOW_LOGS_ENABLED"
  }
}

resource "aws_config_config_rule" "this" {
  for_each = var.enable_config ? local.config_rules : {}
  name     = "${local.name}-${each.key}"

  source {
    owner             = "AWS"
    source_identifier = each.value
  }

  depends_on = [aws_config_configuration_recorder_status.main]
}

# ---------------- Lambda : gestionnaire d'alertes ----------------
data "archive_file" "alert_handler" {
  type        = "zip"
  source_file = "${path.module}/lambda/alert_handler.py"
  output_path = "${path.module}/.build/alert_handler.zip"
}

resource "aws_cloudwatch_log_group" "lambda" {
  name              = "/aws/lambda/${local.name}-alert-handler"
  retention_in_days = var.log_retention_days
}

resource "aws_lambda_function" "alert_handler" {
  function_name    = "${local.name}-alert-handler"
  role             = local.lambda_role_arn
  runtime          = "python3.12"
  handler          = "alert_handler.handler"
  timeout          = 30
  filename         = data.archive_file.alert_handler.output_path
  source_code_hash = data.archive_file.alert_handler.output_base64sha256

  environment {
    variables = {
      SNS_TOPIC_ARN  = aws_sns_topic.alerts.arn
      AUTO_CONTAIN   = tostring(var.enable_auto_containment)
      QUARANTINE_SG  = aws_security_group.quarantine.id
      PROJECT_TAG    = var.project_name
    }
  }

  depends_on = [aws_cloudwatch_log_group.lambda, aws_iam_role_policy.lambda]
}

# ---------------- EventBridge -> Lambda ----------------
locals {
  event_rules_base = {
    guardduty = {
      description = "Constats GuardDuty (severite >= 4)"
      pattern = {
        source        = ["aws.guardduty"]
        "detail-type" = ["GuardDuty Finding"]
        detail        = { severity = [{ numeric = [">=", 4] }] }
      }
    }
    config = {
      description = "Ressource non conforme (AWS Config)"
      pattern = {
        source        = ["aws.config"]
        "detail-type" = ["Config Rules Compliance Change"]
        detail        = { newEvaluationResult = { complianceType = ["NON_COMPLIANT"] } }
      }
    }
    alarms = {
      description = "Alarmes CloudWatch en etat ALARM (journalisation de l'incident)"
      pattern = {
        source        = ["aws.cloudwatch"]
        "detail-type" = ["CloudWatch Alarm State Change"]
        detail = {
          state     = { value = ["ALARM"] }
          alarmName = [{ prefix = local.name }]
        }
      }
    }
  }
}

locals {
  event_rules = merge(
    local.event_rules_base,
    var.enable_security_hub ? {
      securityhub = {
        description = "Constats Security Hub HIGH / CRITICAL (nouveaux)"
        pattern = {
          source        = ["aws.securityhub"]
          "detail-type" = ["Security Hub Findings - Imported"]
          detail = {
            findings = {
              Severity = { Label = ["HIGH", "CRITICAL"] }
              Workflow = { Status = ["NEW"] }
            }
          }
        }
      }
    } : {},
    var.enable_inspector ? {
      inspector = {
        description = "Vulnerabilites Inspector HIGH / CRITICAL"
        pattern = {
          source        = ["aws.inspector2"]
          "detail-type" = ["Inspector2 Finding"]
          detail        = { severity = ["HIGH", "CRITICAL"], status = ["ACTIVE"] }
        }
      }
    } : {}
  )
}

resource "aws_cloudwatch_event_rule" "this" {
  for_each      = local.event_rules
  name          = "${local.name}-${each.key}"
  description   = each.value.description
  event_pattern = jsonencode(each.value.pattern)
}

resource "aws_cloudwatch_event_target" "lambda" {
  for_each = local.event_rules
  rule     = aws_cloudwatch_event_rule.this[each.key].name
  arn      = aws_lambda_function.alert_handler.arn
}

resource "aws_lambda_permission" "events" {
  for_each      = local.event_rules
  statement_id  = "AllowEventBridge-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.alert_handler.function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.this[each.key].arn
}

# ---------------- Security Hub (essai 30 jours) ----------------
resource "aws_securityhub_account" "main" {
  count                    = var.enable_security_hub ? 1 : 0
  enable_default_standards = false
  auto_enable_controls     = true
}

resource "aws_securityhub_standards_subscription" "fsbp" {
  count         = var.enable_security_hub ? 1 : 0
  standards_arn = "arn:aws:securityhub:${var.aws_region}::standards/aws-foundational-security-best-practices/v/1.0.0"

  depends_on = [aws_securityhub_account.main, aws_config_configuration_recorder_status.main]
}

# ---------------- Amazon Inspector (essai 15 jours) ----------------
resource "aws_inspector2_enabler" "main" {
  count          = var.enable_inspector ? 1 : 0
  account_ids    = [local.account_id]
  resource_types = ["EC2"]
}

# ---------------- SNS (alertes e-mail) ----------------
resource "aws_sns_topic" "alerts" {
  name              = "${local.name}-security-alerts"
  kms_master_key_id = aws_kms_key.sns.arn # cle geree par le projet (la cle aws/sns bloquerait CloudWatch)
}

data "aws_iam_policy_document" "sns" {
  statement {
    sid       = "AllowAccountOwner"
    actions   = ["SNS:Publish", "SNS:Subscribe", "SNS:GetTopicAttributes", "SNS:ListSubscriptionsByTopic"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "AWS"
      identifiers = ["*"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceOwner"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "AllowCloudWatchAndEventBridge"
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.alerts.arn]

    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com", "events.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.sns.json
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ---------------- CloudTrail ----------------
resource "aws_cloudwatch_log_group" "trail" {
  count             = var.enable_cloudtrail_to_cloudwatch ? 1 : 0
  name              = "/${local.name}/cloudtrail"
  retention_in_days = var.log_retention_days
}

resource "aws_cloudtrail" "main" {
  name                          = "${local.name}-trail"
  s3_bucket_name                = local.bucket_name["logs"]
  s3_key_prefix                 = "cloudtrail"
  include_global_service_events = true
  is_multi_region_trail         = false
  enable_log_file_validation    = true

  cloud_watch_logs_group_arn = var.enable_cloudtrail_to_cloudwatch ? "${aws_cloudwatch_log_group.trail[0].arn}:*" : null
  cloud_watch_logs_role_arn  = var.enable_cloudtrail_to_cloudwatch ? local.cloudtrail_role_arn : null

  event_selector {
    read_write_type           = "All"
    include_management_events = true

    # Data events S3 sur le bucket de donnees : qui lit / ecrit quoi.
    data_resource {
      type   = "AWS::S3::Object"
      values = ["${local.bucket_arn["data"]}/"]
    }
  }

  depends_on = [aws_s3_bucket_policy.logs, aws_iam_role_policy.cloudtrail]
}

# ---------------- Filtres de metriques + alarmes de securite ----------------
locals {
  trail_filters = {
    unauthorized-api-calls = {
      pattern     = "{ ($.errorCode = \"*UnauthorizedOperation\") || ($.errorCode = \"AccessDenied*\") }"
      description = "Appels API refuses (AccessDenied / UnauthorizedOperation)"
    }
    security-group-changes = {
      pattern     = "{ ($.eventName = AuthorizeSecurityGroupIngress) || ($.eventName = AuthorizeSecurityGroupEgress) || ($.eventName = RevokeSecurityGroupIngress) || ($.eventName = RevokeSecurityGroupEgress) || ($.eventName = CreateSecurityGroup) || ($.eventName = DeleteSecurityGroup) }"
      description = "Modification des Security Groups"
    }
    s3-policy-changes = {
      pattern     = "{ ($.eventName = PutBucketPolicy) || ($.eventName = DeleteBucketPolicy) || ($.eventName = PutBucketAcl) || ($.eventName = PutBucketPublicAccessBlock) || ($.eventName = DeletePublicAccessBlock) }"
      description = "Modification de la politique ou de l'acces public d'un bucket"
    }
    console-login-failures = {
      pattern     = "{ ($.eventName = ConsoleLogin) && ($.errorMessage = \"Failed authentication\") }"
      description = "Echecs de connexion a la console"
    }
  }
}

resource "aws_cloudwatch_log_metric_filter" "trail" {
  for_each       = var.enable_cloudtrail_to_cloudwatch ? local.trail_filters : {}
  name           = "${local.name}-${each.key}"
  log_group_name = aws_cloudwatch_log_group.trail[0].name
  pattern        = each.value.pattern

  metric_transformation {
    name          = each.key
    namespace     = "${local.name}/Security"
    value         = "1"
    default_value = "0"
  }
}

resource "aws_cloudwatch_metric_alarm" "trail" {
  for_each            = var.enable_cloudtrail_to_cloudwatch ? local.trail_filters : {}
  alarm_name          = "${local.name}-${each.key}"
  alarm_description   = each.value.description
  namespace           = "${local.name}/Security"
  metric_name         = each.key
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  depends_on = [aws_cloudwatch_log_metric_filter.trail]
}

# ---------------- Alarmes de disponibilite ----------------
resource "aws_cloudwatch_metric_alarm" "cpu" {
  for_each = { web = aws_instance.web.id, app = aws_instance.app.id }

  alarm_name          = "${local.name}-cpu-high-${each.key}"
  alarm_description   = "CPU > 80 % pendant 10 minutes (${each.key})"
  namespace           = "AWS/EC2"
  metric_name         = "CPUUtilization"
  dimensions          = { InstanceId = each.value }
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "status_check" {
  alarm_name          = "${local.name}-status-check-failed-web"
  alarm_description   = "Controle d'etat de l'EC2 #1 en echec"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  dimensions          = { InstanceId = aws_instance.web.id }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

# ---------------- Dashboard ----------------
resource "aws_cloudwatch_dashboard" "security" {
  dashboard_name = "${local.name}-security"

  dashboard_body = jsonencode({
    widgets = [
      {
        type = "text", x = 0, y = 0, width = 24, height = 2
        properties = { markdown = "# ${local.name} - Supervision de securite (PoC)\nEC2 Web + App, journaux Nginx, evenements CloudTrail et alarmes de securite." }
      },
      {
        type = "metric", x = 0, y = 2, width = 12, height = 6
        properties = {
          title   = "CPU des instances EC2"
          region  = var.aws_region
          view    = "timeSeries"
          stat    = "Average"
          period  = 300
          metrics = [
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.web.id, { label = "EC2 #1 Web" }],
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.app.id, { label = "EC2 #2 App" }]
          ]
        }
      },
      {
        type = "metric", x = 12, y = 2, width = 12, height = 6
        properties = {
          title  = "Evenements de securite (CloudTrail)"
          region = var.aws_region
          view   = "timeSeries"
          stat   = "Sum"
          period = 300
          metrics = [
            for k, v in local.trail_filters : ["${local.name}/Security", k]
          ]
        }
      },
      {
        type = "log", x = 0, y = 8, width = 24, height = 6
        properties = {
          title  = "Derniers acces Nginx (EC2 #1)"
          region = var.aws_region
          view   = "table"
          query  = "SOURCE '${aws_cloudwatch_log_group.web.name}' | fields @timestamp, @message | sort @timestamp desc | limit 20"
        }
      }
    ]
  })
}

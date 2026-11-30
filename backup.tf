# AWS Backup : plan quotidien. Si indisponible dans votre Lab : enable_backup = false
# et utiliser scripts/backup_s3.sh (alternative gratuite).
resource "aws_backup_vault" "main" {
  count = var.enable_backup ? 1 : 0
  name  = "${local.name}-vault"
}

resource "aws_backup_plan" "daily" {
  count = var.enable_backup ? 1 : 0
  name  = "${local.name}-daily"

  rule {
    rule_name         = "daily-0200-utc"
    target_vault_name = aws_backup_vault.main[0].name
    schedule          = "cron(0 2 * * ? *)"

    lifecycle {
      delete_after = var.backup_retention_days
    }
  }
}

resource "aws_backup_selection" "main" {
  count        = var.enable_backup ? 1 : 0
  name         = "${local.name}-resources"
  iam_role_arn = local.backup_role_arn
  plan_id      = aws_backup_plan.daily[0].id

  resources = [
    local.bucket_arn["data"],
    aws_instance.web.arn,
    aws_instance.app.arn,
  ]

  depends_on = [aws_s3_bucket_versioning.this, aws_iam_role_policy_attachment.backup]
}

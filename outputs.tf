output "web_public_ip" {
  description = "IP publique de l'EC2 #1 (HTTPS uniquement)"
  value       = aws_instance.web.public_ip
}

output "web_url" {
  description = "URL d'entree : CloudFront (HTTPS valide), sinon ALB (certificat auto-signe), sinon IP de l'EC2 #1"
  value = (
    local.use_cf ? "https://${aws_cloudfront_distribution.main[0].domain_name}/" :
    local.use_alb ? "https://${aws_lb.main[0].dns_name}/" :
    "https://${aws_instance.web.public_ip}/"
  )
}

output "alb_dns_name" {
  value = local.use_alb ? aws_lb.main[0].dns_name : null
}

output "waf_log_group" {
  value = local.use_alb ? aws_cloudwatch_log_group.waf[0].name : null
}

output "quarantine_sg_id" {
  value = aws_security_group.quarantine.id
}

output "custom_iam_roles" {
  description = "Roles humains (MFA) crees si enable_custom_iam = true"
  value       = { for k, r in aws_iam_role.human : k => r.arn }
}

output "app_private_ip" {
  value = aws_instance.app.private_ip
}

output "web_instance_id" {
  value = aws_instance.web.id
}

output "app_instance_id" {
  value = aws_instance.app.id
}

output "bucket_data" {
  value = local.bucket_name["data"]
}

output "bucket_backup" {
  value = local.bucket_name["backup"]
}

output "bucket_logs" {
  value = local.bucket_name["logs"]
}

output "kms_key_arn" {
  value = aws_kms_key.data.arn
}

output "sns_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "dashboard_url" {
  value = "https://${var.aws_region}.console.aws.amazon.com/cloudwatch/home?region=${var.aws_region}#dashboards:name=${aws_cloudwatch_dashboard.security.dashboard_name}"
}

output "project_name" {
  value = local.name
}

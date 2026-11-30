# =====================================================================
# Protection peripherique : CloudFront -> ALB + WAF -> EC2 #1
#  - CloudFront : HTTPS cote client, reduction de l'exposition directe
#  - ALB : seul point d'entree de l'EC2 #1 (le SG web n'accepte plus que l'ALB)
#  - WAF : regles gerees AWS + limitation de debit, journaux CloudWatch
# Limite PoC : pas de nom de domaine => pas de certificat ACM valide. CloudFront
# parle donc a l'ALB en HTTP (port 80), restreint a la liste de prefixes CloudFront
# ET a un en-tete secret. En production : domaine + ACM + origine HTTPS.
# =====================================================================

data "aws_ec2_managed_prefix_list" "cloudfront" {
  count = local.use_cf ? 1 : 0
  name  = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "random_password" "origin_secret" {
  count   = local.use_cf ? 1 : 0
  length  = 40
  special = false
}

# ---------------- Security Group de l'ALB ----------------
resource "aws_security_group" "alb" {
  count       = local.use_alb ? 1 : 0
  name        = "${local.name}-alb-sg"
  description = "ALB : CloudFront (80) ou Internet (443) selon le mode"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-alb-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_cloudfront" {
  count             = local.use_cf ? 1 : 0
  security_group_id = aws_security_group.alb[0].id
  description       = "HTTP depuis CloudFront uniquement (prefix list geree par AWS)"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront[0].id
}

resource "aws_vpc_security_group_ingress_rule" "alb_https_internet" {
  count             = local.use_alb && !local.use_cf ? 1 : 0
  security_group_id = aws_security_group.alb[0].id
  description       = "HTTPS depuis Internet (mode sans CloudFront)"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_web" {
  count                        = local.use_alb ? 1 : 0
  security_group_id            = aws_security_group.alb[0].id
  description                  = "HTTPS vers EC2 #1"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.web.id
}

# ---------------- Certificat auto-signe (mode ALB sans CloudFront) ----------------
resource "tls_private_key" "alb" {
  count     = local.use_alb && !local.use_cf ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "alb" {
  count           = local.use_alb && !local.use_cf ? 1 : 0
  private_key_pem = tls_private_key.alb[0].private_key_pem
  dns_names       = ["${local.name}.internal"]

  subject {
    common_name  = "${local.name}.internal"
    organization = "Tek-Up PoC"
  }

  validity_period_hours = 8760
  allowed_uses          = ["key_encipherment", "digital_signature", "server_auth"]
}

resource "aws_acm_certificate" "alb" {
  count            = local.use_alb && !local.use_cf ? 1 : 0
  private_key      = tls_private_key.alb[0].private_key_pem
  certificate_body = tls_self_signed_cert.alb[0].cert_pem
}

# ---------------- ALB ----------------
resource "aws_lb" "main" {
  count                      = local.use_alb ? 1 : 0
  name                       = "${local.name}-alb"
  load_balancer_type         = "application"
  internal                   = false
  security_groups            = [aws_security_group.alb[0].id]
  subnets                    = [aws_subnet.public.id, aws_subnet.public_b[0].id]
  drop_invalid_header_fields = true
  enable_deletion_protection = false # PoC : permet terraform destroy

  access_logs {
    bucket  = local.bucket_name["logs"]
    prefix  = "alb"
    enabled = true
  }

  depends_on = [aws_s3_bucket_policy.logs, aws_internet_gateway.igw]
}

resource "aws_lb_target_group" "web" {
  count       = local.use_alb ? 1 : 0
  name        = "${local.name}-web-tg"
  port        = 443
  protocol    = "HTTPS" # chiffrement ALB -> EC2 (l'ALB ne verifie pas le certificat auto-signe)
  vpc_id      = aws_vpc.main.id
  target_type = "instance"

  health_check {
    protocol            = "HTTPS"
    path                = "/"
    matcher             = "200"
    interval            = 30
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group_attachment" "web" {
  count            = local.use_alb ? 1 : 0
  target_group_arn = aws_lb_target_group.web[0].arn
  target_id        = aws_instance.web.id
  port             = 443
}

# Mode CloudFront : HTTP:80, refuse tout sauf les requetes portant l'en-tete secret.
resource "aws_lb_listener" "http_cf" {
  count             = local.use_cf ? 1 : 0
  load_balancer_arn = aws_lb.main[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Acces direct refuse"
      status_code  = "403"
    }
  }
}

resource "aws_lb_listener_rule" "from_cf" {
  count        = local.use_cf ? 1 : 0
  listener_arn = aws_lb_listener.http_cf[0].arn
  priority     = 10

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web[0].arn
  }

  condition {
    http_header {
      http_header_name = "X-Origin-Verify"
      values           = [random_password.origin_secret[0].result]
    }
  }
}

# Mode sans CloudFront : HTTPS:443 (TLS 1.3 / 1.2).
resource "aws_lb_listener" "https" {
  count             = local.use_alb && !local.use_cf ? 1 : 0
  load_balancer_arn = aws_lb.main[0].arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate.alb[0].arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web[0].arn
  }
}

# ---------------- WAF (REGIONAL, associe a l'ALB) ----------------
locals {
  waf_managed_groups = {
    common    = { name = "AWSManagedRulesCommonRuleSet", priority = 10 }
    badinputs = { name = "AWSManagedRulesKnownBadInputsRuleSet", priority = 20 }
    sqli      = { name = "AWSManagedRulesSQLiRuleSet", priority = 30 }
  }
}

resource "aws_wafv2_web_acl" "alb" {
  count       = local.use_alb ? 1 : 0
  name        = "${local.name}-waf"
  description = "Regles gerees AWS + limitation de debit"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = local.waf_managed_groups
    content {
      name     = rule.value.name
      priority = rule.value.priority

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          name        = rule.value.name
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.name}-${rule.key}"
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "rate-limit-per-ip"
    priority = 40

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "FORWARDED_IP" # derriere CloudFront, l'IP source est dans X-Forwarded-For

        forwarded_ip_config {
          header_name       = "X-Forwarded-For"
          fallback_behavior = "MATCH"
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-waf"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_association" "alb" {
  count        = local.use_alb ? 1 : 0
  resource_arn = aws_lb.main[0].arn
  web_acl_arn  = aws_wafv2_web_acl.alb[0].arn
}

# Journaux WAF : le nom du groupe DOIT commencer par aws-waf-logs-
resource "aws_cloudwatch_log_group" "waf" {
  count             = local.use_alb ? 1 : 0
  name              = "aws-waf-logs-${local.name}"
  retention_in_days = var.log_retention_days
}

data "aws_iam_policy_document" "waf_logs" {
  count = local.use_alb ? 1 : 0

  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.waf[0].arn}:*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "waf" {
  count           = local.use_alb ? 1 : 0
  policy_name     = "${local.name}-waf-logs"
  policy_document = data.aws_iam_policy_document.waf_logs[0].json
}

resource "aws_wafv2_web_acl_logging_configuration" "alb" {
  count                   = local.use_alb ? 1 : 0
  resource_arn            = aws_wafv2_web_acl.alb[0].arn
  log_destination_configs = [aws_cloudwatch_log_group.waf[0].arn]

  depends_on = [aws_cloudwatch_log_resource_policy.waf]
}

# Alarme : requetes bloquees par le WAF -> SNS
resource "aws_cloudwatch_metric_alarm" "waf_blocked" {
  count               = local.use_alb ? 1 : 0
  alarm_name          = "${local.name}-waf-blocked-requests"
  alarm_description   = "Le WAF a bloque au moins 5 requetes en 5 minutes (attaque applicative probable)"
  namespace           = "AWS/WAFV2"
  metric_name         = "BlockedRequests"
  dimensions          = { WebACL = aws_wafv2_web_acl.alb[0].name, Region = var.aws_region, Rule = "ALL" }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

# ---------------- CloudFront ----------------
resource "aws_cloudfront_distribution" "main" {
  count           = local.use_cf ? 1 : 0
  enabled         = true
  comment         = "${local.name} - point d'entree HTTPS"
  price_class     = "PriceClass_100"
  http_version    = "http2"
  is_ipv6_enabled = true

  origin {
    domain_name = aws_lb.main[0].dns_name
    origin_id   = "alb"

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }

    custom_header {
      name  = "X-Origin-Verify"
      value = random_password.origin_secret[0].result
    }
  }

  default_cache_behavior {
    target_origin_id         = "alb"
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    compress                 = true
    cache_policy_id          = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" # Managed-CachingDisabled
    origin_request_policy_id = "b689b0a8-53d0-40ab-baf2-68738e2966ac" # Managed-AllViewerExceptHostHeader
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  depends_on = [aws_lb_listener_rule.from_cf]
}

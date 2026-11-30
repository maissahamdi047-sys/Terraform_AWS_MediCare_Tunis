resource "random_id" "suffix" {
  byte_length = 3
}

locals {
  suffix = random_id.suffix.hex
  buckets = {
    data   = { sse = "aws:kms" } # donnees applicatives (fictives)
    backup = { sse = "aws:kms" } # copie de secours (scripts de sauvegarde)
    logs   = { sse = "AES256" }  # CloudTrail + Config (SSE-S3 : compatible avec la livraison des journaux)
  }
}

# ---------------- KMS ----------------
resource "aws_kms_key" "data" {
  description             = "${local.name} - chiffrement des donnees S3"
  enable_key_rotation     = true
  deletion_window_in_days = 7
}

resource "aws_kms_alias" "data" {
  name          = "alias/${local.name}-data"
  target_key_id = aws_kms_key.data.key_id
}

# Cle dediee au topic SNS : CloudWatch et EventBridge doivent pouvoir l'utiliser.
resource "aws_kms_key" "sns" {
  description             = "${local.name} - chiffrement du topic SNS d'alertes"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.sns_key.json
}

data "aws_iam_policy_document" "sns_key" {
  statement {
    sid       = "AccountAdministration"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid       = "AllowAlarmSourcesToPublish"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]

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

# ---------------- Buckets S3 ----------------
# Les buckets sont crees par CloudFormation et non par la ressource aws_s3_bucket :
# le fournisseur Terraform relit GetObjectLockConfiguration a chaque lecture, appel REFUSE
# par la politique de controle de service (SCP) du Learner Lab. Toute la configuration
# (versioning, chiffrement, acces public, politiques...) reste geree par Terraform.
# DeletionPolicy = Retain : `terraform destroy` supprime la pile mais conserve les buckets
# (les vider puis les supprimer depuis la console S3 ; leur nom contient un suffixe aleatoire).
resource "aws_cloudformation_stack" "buckets" {
  name = "${local.name}-buckets"

  template_body = jsonencode({
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Buckets S3 du projet ${local.name}"
    Resources = {
      for k, v in local.buckets : "${title(k)}Bucket" => {
        Type           = "AWS::S3::Bucket"
        DeletionPolicy = "Retain"
        Properties     = { BucketName = "${local.name}-${k}-${local.suffix}" }
      }
    }
    Outputs = {
      for k, v in local.buckets : "${title(k)}Name" => { Value = { Ref = "${title(k)}Bucket" } }
    }
  })
}

locals {
  bucket_name = { for k, v in local.buckets : k => aws_cloudformation_stack.buckets.outputs["${title(k)}Name"] }
  bucket_arn  = { for k, v in local.buckets : k => "arn:aws:s3:::${aws_cloudformation_stack.buckets.outputs["${title(k)}Name"]}" }
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = local.buckets
  bucket   = local.bucket_name[each.key]

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each                = local.buckets
  bucket                  = local.bucket_name[each.key]
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = local.buckets
  bucket   = local.bucket_name[each.key]

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.buckets
  bucket   = local.bucket_name[each.key]

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = each.value.sse
      kms_master_key_id = each.value.sse == "aws:kms" ? aws_kms_key.data.arn : null
    }
    bucket_key_enabled = each.value.sse == "aws:kms"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "backup" {
  bucket = local.bucket_name["backup"]

  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.backup_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# ---------------- Politiques de bucket ----------------
# Data + backup : refuser tout acces non chiffre (HTTP).
data "aws_iam_policy_document" "tls_only" {
  for_each = toset(["data", "backup"])

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [local.bucket_arn[each.key], "${local.bucket_arn[each.key]}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "tls_only" {
  for_each   = toset(["data", "backup"])
  bucket     = local.bucket_name[each.key]
  policy     = data.aws_iam_policy_document.tls_only[each.key].json
  depends_on = [aws_s3_bucket_public_access_block.this]
}

# Logs : CloudTrail + AWS Config peuvent ecrire, tout le reste en TLS.
data "aws_iam_policy_document" "logs" {
  statement {
    sid       = "CloudTrailAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [local.bucket_arn["logs"]]

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }

  statement {
    sid       = "CloudTrailWrite"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn["logs"]}/cloudtrail/AWSLogs/${local.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
  }

  statement {
    sid       = "ConfigAclCheck"
    actions   = ["s3:GetBucketAcl", "s3:ListBucket"]
    resources = [local.bucket_arn["logs"]]

    principals {
      type        = "Service"
      identifiers = ["config.amazonaws.com"]
    }
  }

  statement {
    sid       = "ConfigWrite"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn["logs"]}/config/AWSLogs/${local.account_id}/Config/*"]

    principals {
      type        = "Service"
      identifiers = ["config.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
  }

  # Journaux d'acces de l'ALB (compte ELB regional)
  statement {
    sid       = "AlbAccessLogs"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn["logs"]}/alb/AWSLogs/${local.account_id}/*"]

    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.main.arn]
    }
  }

  # VPC Flow Logs
  statement {
    sid       = "FlowLogsAclCheck"
    actions   = ["s3:GetBucketAcl", "s3:ListBucket"]
    resources = [local.bucket_arn["logs"]]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }
  }

  statement {
    sid       = "FlowLogsWrite"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_arn["logs"]}/flowlogs/AWSLogs/${local.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [local.bucket_arn["logs"], "${local.bucket_arn["logs"]}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  bucket     = local.bucket_name["logs"]
  policy     = data.aws_iam_policy_document.logs.json
  depends_on = [aws_s3_bucket_public_access_block.this]
}

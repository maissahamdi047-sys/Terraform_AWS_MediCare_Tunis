data "aws_caller_identity" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
}

# Learner Lab : on ne peut pas creer de roles IAM, on reutilise ceux fournis.
data "aws_iam_role" "lab" {
  name = "LabRole"
}

data "aws_iam_instance_profile" "lab" {
  name = "LabInstanceProfile"
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

locals {
  name       = var.project_name
  account_id = data.aws_caller_identity.current.account_id
}

data "aws_elb_service_account" "main" {}

locals {
  use_alb = var.enable_alb_waf
  use_cf  = var.enable_alb_waf && var.enable_cloudfront
}

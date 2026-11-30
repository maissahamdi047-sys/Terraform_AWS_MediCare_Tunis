# ---------------- EC2 #2 : application interne (sous-reseau prive) ----------------
resource "aws_instance" "app" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = local.app_profile_name
  associate_public_ip_address = false
  user_data_replace_on_change = true

  user_data = templatefile("${path.module}/templates/app_userdata.sh.tftpl", {
    bucket      = local.bucket_name["data"]
    kms_key_arn = aws_kms_key.data.arn
    region      = var.aws_region
    project     = local.name
  })

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 obligatoire
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  tags       = { Name = "${local.name}-ec2-app", Role = "internal-app" }
  depends_on = [aws_vpc_endpoint.s3]
}

# ---------------- EC2 #1 : Web + API (sous-reseau public) ----------------
resource "aws_cloudwatch_log_group" "web" {
  name              = "/${local.name}/web"
  retention_in_days = var.log_retention_days
}

resource "aws_instance" "web" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.web.id]
  iam_instance_profile        = local.web_profile_name
  associate_public_ip_address = true
  user_data_replace_on_change = true

  # Le script (site complet inclus) dépasse 16 Ko en clair : on le compresse (cloud-init décompresse le gzip).
  user_data_base64 = base64gzip(templatefile("${path.module}/templates/web_userdata.sh.tftpl", {
    app_ip    = aws_instance.app.private_ip
    log_group = aws_cloudwatch_log_group.web.name
    project   = local.name
    bucket    = local.bucket_name["data"]
    region    = var.aws_region
  }))

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  tags       = { Name = "${local.name}-ec2-web", Role = "web-api" }
  depends_on = [aws_internet_gateway.igw]
}

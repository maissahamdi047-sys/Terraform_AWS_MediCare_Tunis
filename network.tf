locals {
  az = data.aws_availability_zones.available.names[0] # une seule AZ (pas de multi-AZ)
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-vpc" }
}

# Le SG par defaut du VPC est vide : aucun trafic autorise par accident.
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-default-sg-locked" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = local.az
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-public-subnet" }
}

# 2e sous-reseau public : exige par l'ALB (2 AZ minimum). Aucune EC2 n'y est placee.
resource "aws_subnet" "public_b" {
  count                   = local.use_alb ? 1 : 0
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.alb_public_subnet_b_cidr
  availability_zone       = data.aws_availability_zones.available.names[1]
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-public-subnet-b-alb-only" }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_subnet_cidr
  availability_zone       = local.az
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-private-subnet" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-public-rt" }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-private-rt" } # volontairement sans route Internet (pas de NAT payant)
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_b" {
  count          = local.use_alb ? 1 : 0
  subnet_id      = aws_subnet.public_b[0].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# Endpoint S3 de type Gateway : gratuit, garde le trafic S3 dans le reseau AWS.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id, aws_route_table.public.id]
  tags              = { Name = "${local.name}-s3-gateway-endpoint" }
}

# ---------------- Security Groups ----------------
resource "aws_security_group" "web" {
  name        = "${local.name}-web-sg"
  description = "EC2 #1 (Web + API) - HTTPS uniquement"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-web-sg" }
}

resource "aws_security_group" "app" {
  name        = "${local.name}-app-sg"
  description = "EC2 #2 (App interne) - accepte seulement le SG Web"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-app-sg" }
}

# Sans ALB : HTTPS direct depuis Internet. Avec ALB : uniquement depuis le SG de l'ALB (Zero Trust).
resource "aws_vpc_security_group_ingress_rule" "web_https" {
  count             = local.use_alb ? 0 : 1
  security_group_id = aws_security_group.web.id
  description       = "HTTPS depuis Internet"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "web_https_from_alb" {
  count                        = local.use_alb ? 1 : 0
  security_group_id            = aws_security_group.web.id
  description                  = "HTTPS depuis ALB uniquement"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.alb[0].id
}

resource "aws_vpc_security_group_ingress_rule" "web_ssh" {
  for_each          = toset(var.ssh_allowed_cidrs)
  security_group_id = aws_security_group.web.id
  description       = "SSH restreint"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = each.value
}

resource "aws_vpc_security_group_egress_rule" "web_https_out" {
  security_group_id = aws_security_group.web.id
  description       = "Installation des paquets, CloudWatch, S3"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "web_http_out" {
  security_group_id = aws_security_group.web.id
  description       = "Depots de paquets (dnf)"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "web_to_app" {
  security_group_id            = aws_security_group.web.id
  description                  = "Appels internes vers app (TLS)"
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
  referenced_security_group_id = aws_security_group.app.id
}

resource "aws_vpc_security_group_ingress_rule" "app_from_web" {
  security_group_id            = aws_security_group.app.id
  description                  = "TLS interne depuis le SG Web uniquement"
  ip_protocol                  = "tcp"
  from_port                    = 8443
  to_port                      = 8443
  referenced_security_group_id = aws_security_group.web.id
}

resource "aws_vpc_security_group_egress_rule" "app_to_s3" {
  security_group_id = aws_security_group.app.id
  description       = "S3 via endpoint Gateway uniquement"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
}

# SG de quarantaine : aucune regle (Terraform supprime la regle sortante par defaut).
# Utilise par la Lambda (auto-confinement) et par scripts/incident_response.sh.
resource "aws_security_group" "quarantine" {
  name        = "${local.name}-quarantine-sg"
  description = "Quarantaine : aucun trafic entrant ni sortant"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-quarantine-sg" }
}

# ---------------- VPC Flow Logs ----------------
resource "aws_flow_log" "vpc" {
  count                    = var.enable_flow_logs ? 1 : 0
  vpc_id                   = aws_vpc.main.id
  traffic_type             = "ALL"
  log_destination_type     = "s3"
  log_destination          = "${local.bucket_arn["logs"]}/flowlogs/"
  max_aggregation_interval = 600
  tags                     = { Name = "${local.name}-vpc-flow-logs" }

  depends_on = [aws_s3_bucket_policy.logs]
}

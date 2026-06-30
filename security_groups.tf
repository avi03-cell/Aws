# security_groups.tf
# Three security groups model the trust boundaries:
#   internet -> proxy (80/443) -> web (80, SG-referenced only)
#   restricted CIDRs / web -> postgres (5432 only)
# Uses the modern single-rule resources for clear, auditable rules.

#########################
# 1. Reverse proxy SG (public HTTPS entrypoint)
#########################
resource "aws_security_group" "proxy" {
  name_prefix = "${local.name_prefix}-proxy-"
  description = "Public reverse proxy: 80/443 from internet, all egress."
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-proxy-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "proxy_http" {
  security_group_id = aws_security_group.proxy.id
  description       = "HTTP from internet (ACME challenge + redirect to HTTPS)"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-proxy-http-in" })
}

resource "aws_vpc_security_group_ingress_rule" "proxy_https" {
  security_group_id = aws_security_group.proxy.id
  description       = "HTTPS from internet"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-proxy-https-in" })
}

# All egress: needed for package installs, Let's Encrypt, and proxying to the
# private web backend on port 80 over the VPC-local route.
resource "aws_vpc_security_group_egress_rule" "proxy_all" {
  security_group_id = aws_security_group.proxy.id
  description       = "All outbound (packages, Lets Encrypt, proxy to backend)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-proxy-egress" })
}

#########################
# 2. Private web SG (HTTP only from the proxy SG)
#########################
resource "aws_security_group" "web" {
  name_prefix = "${local.name_prefix}-web-"
  description = "Private web: HTTP 80 only from the reverse proxy SG."
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-web-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

# Source-referenced rule: only instances in the proxy SG may reach port 80.
# There is no internet ingress to the web tier at all.
resource "aws_vpc_security_group_ingress_rule" "web_http_from_proxy" {
  security_group_id            = aws_security_group.web.id
  description                  = "HTTP 80 from reverse proxy SG only"
  referenced_security_group_id = aws_security_group.proxy.id
  from_port                    = 80
  to_port                      = 80
  ip_protocol                  = "tcp"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-web-http-in" })
}

# Outbound via NAT for package installation / sample-site download.
resource "aws_vpc_security_group_egress_rule" "web_all" {
  security_group_id = aws_security_group.web.id
  description       = "All outbound via NAT (packages, sample site download)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-web-egress" })
}

#########################
# 3. PostgreSQL SG (5432 from restricted CIDRs; optional from web SG)
#########################
resource "aws_security_group" "postgres" {
  name_prefix = "${local.name_prefix}-postgres-"
  description = "PostgreSQL: 5432 only from restricted CIDRs (never 0.0.0.0/0)."
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-postgres-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

# One ingress rule per restricted CIDR. SSH is intentionally NOT opened to the
# internet - administration goes through SSM Session Manager.
resource "aws_vpc_security_group_ingress_rule" "postgres_from_cidr" {
  for_each = toset(var.postgres_allowed_cidrs)

  security_group_id = aws_security_group.postgres.id
  description       = "PostgreSQL 5432 from restricted CIDR ${each.value}"
  cidr_ipv4         = each.value
  from_port         = 5432
  to_port           = 5432
  ip_protocol       = "tcp"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-pg-in-${replace(each.value, "/", "_")}" })
}

# Optional: allow the private web tier to reach Postgres over the VPC.
resource "aws_vpc_security_group_ingress_rule" "postgres_from_web" {
  count = var.postgres_allow_from_web ? 1 : 0

  security_group_id            = aws_security_group.postgres.id
  description                  = "PostgreSQL 5432 from private web SG"
  referenced_security_group_id = aws_security_group.web.id
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-pg-in-web" })
}

resource "aws_vpc_security_group_egress_rule" "postgres_all" {
  security_group_id = aws_security_group.postgres.id
  description       = "All outbound (package installation / updates)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-pg-egress" })
}

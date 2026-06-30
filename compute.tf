# compute.tf
# Ubuntu AMI lookup (no hardcoded IDs) + a single for_each instance block that
# scales to all defined machines. Role drives subnet, SG, IP, and user_data.

#########################
# Latest Ubuntu AMI
#########################
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = [var.ubuntu_ami_owner]

  filter {
    name   = "name"
    values = [var.ubuntu_ami_name_filter]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "architecture"
    values = [var.ubuntu_ami_architecture]
  }
  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

#########################
# EC2 instances (dynamic, up to 10)
#########################
resource "aws_instance" "node" {
  for_each = var.instances

  ami           = data.aws_ami.ubuntu.id
  instance_type = each.value.instance_type

  # Subnet + SG + IP are all chosen from the instance's role/subnet_type.
  subnet_id                   = each.value.subnet_type == "public" ? aws_subnet.public.id : aws_subnet.private.id
  vpc_security_group_ids      = [local.role_security_group[each.value.role]]
  associate_public_ip_address = each.value.associate_public_ip
  private_ip                  = each.value.role == "web" ? local.web_private_ips[each.key] : null

  iam_instance_profile = aws_iam_instance_profile.ec2_ssm.name
  key_name             = var.key_pair_name != "" ? var.key_pair_name : null

  user_data                   = local.user_data[each.key]
  user_data_replace_on_change = true

  # Enforce IMDSv2.
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-${each.key}"
    Role = each.value.role
  })

  # Ensure egress paths exist before instances boot and run user_data.
  depends_on = [
    aws_route.public_internet,
    aws_route.private_nat,
    aws_nat_gateway.nat,
    aws_iam_role_policy_attachment.ssm_core,
  ]
}

#########################
# Elastic IPs for instances that request one
#########################
resource "aws_eip" "instance" {
  for_each = { for k, v in var.instances : k => v if try(v.allocate_eip, false) }

  domain   = "vpc"
  instance = aws_instance.node[each.key].id

  tags = merge(local.common_tags, { Name = "${local.name_prefix}-${each.key}-eip" })

  depends_on = [aws_internet_gateway.igw]
}

#########################
# Optional Route53 A record -> reverse proxy public IP
#########################
resource "aws_route53_record" "proxy" {
  count = var.route53_zone_id != "" && var.domain_name != "" && local.primary_proxy_key != "" ? 1 : 0

  zone_id = var.route53_zone_id
  name    = var.domain_name
  type    = "A"
  ttl     = 300
  records = [local.proxy_public_ips[local.primary_proxy_key]]
}

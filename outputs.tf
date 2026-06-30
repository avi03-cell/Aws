# outputs.tf
# Only safe values are exposed. Secrets (postgres_password) are never output.

output "vpc_id" {
  description = "ID of the custom VPC."
  value       = aws_vpc.main.id
}

output "public_subnet_id" {
  description = "ID of the public subnet."
  value       = aws_subnet.public.id
}

output "private_subnet_id" {
  description = "ID of the private subnet."
  value       = aws_subnet.private.id
}

output "nat_gateway_public_ip" {
  description = "Elastic IP of the NAT Gateway (outbound source address for private subnet)."
  value       = aws_eip.nat.public_ip
}

output "ubuntu_ami_id" {
  description = "Resolved Ubuntu AMI used for all instances."
  value       = data.aws_ami.ubuntu.id
}

output "instance_ids" {
  description = "Map of instance key -> instance id."
  value       = { for k, i in aws_instance.node : k => i.id }
}

output "instance_private_ips" {
  description = "Map of instance key -> private IP."
  value       = { for k, i in aws_instance.node : k => i.private_ip }
}

output "reverse_proxy_public_ips" {
  description = "Public IP(s) of the reverse proxy - point your DNS A record here."
  value       = { for k in local.proxy_keys : k => local.proxy_public_ips[k] }
}

output "web_backend_ip" {
  description = "Private IP the proxy forwards to (primary web backend)."
  value       = local.proxy_backend_ip
}

output "postgres_servers" {
  description = "Safe Postgres connection details (NO password)."
  value = {
    for k in local.postgres_keys : k => {
      public_ip  = aws_instance.node[k].public_ip
      private_ip = aws_instance.node[k].private_ip
      port       = 5432
      database   = var.postgres_db_name
      username   = var.postgres_username
    }
  }
}

output "ssm_session_hint" {
  description = "How to connect to an instance without SSH."
  value       = "aws ssm start-session --target <instance-id>  (instance ids are in instance_ids)"
}

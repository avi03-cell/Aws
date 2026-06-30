# locals.tf
# Derived values and per-role wiring. Keeping this logic here means the
# resource files stay declarative and free of repetition.

locals {
  name_prefix = "${var.project_name}-${var.environment}"

  # Baseline tags applied (via merge) to every resource.
  common_tags = merge({
    Project     = var.project_name
    Environment = var.environment
    ManagedBy   = "terraform"
  }, var.tags)

  # Resolve the AZ once: explicit value wins, otherwise first available.
  az = var.availability_zone != "" ? var.availability_zone : data.aws_availability_zones.available.names[0]

  # ---- Role groupings -------------------------------------------------------
  web_keys      = sort([for k, v in var.instances : k if v.role == "web"])
  proxy_keys    = sort([for k, v in var.instances : k if v.role == "proxy"])
  postgres_keys = sort([for k, v in var.instances : k if v.role == "postgres"])

  primary_proxy_key = length(local.proxy_keys) > 0 ? local.proxy_keys[0] : ""

  # ---- Static private IPs for web backends ----------------------------------
  # The proxy user_data must know the web backend's address. Referencing
  # aws_instance.node[web].private_ip from inside aws_instance.node[proxy] would
  # be a self-reference on the same resource (cycle), so instead we assign each
  # web a deterministic private IP derived purely from the subnet CIDR and reuse
  # that same value in the proxy template. Hosts .0-.3 are AWS-reserved, so we
  # start at .10.
  web_private_ips  = { for idx, k in local.web_keys : k => cidrhost(var.private_subnet_cidr, 10 + idx) }
  proxy_backend_ip = length(local.web_keys) > 0 ? local.web_private_ips[local.web_keys[0]] : ""

  # ---- Role -> security group ----------------------------------------------
  role_security_group = {
    web      = aws_security_group.web.id
    proxy    = aws_security_group.proxy.id
    postgres = aws_security_group.postgres.id
  }

  # ---- Rendered user_data per instance, selected by role --------------------
  user_data = {
    for k, v in var.instances : k => (
      v.role == "web" ? templatefile("${path.module}/templates/web_user_data.sh.tftpl", {
        hostname           = k
        sample_website_url = var.sample_website_url
      }) :
      v.role == "proxy" ? templatefile("${path.module}/templates/proxy_user_data.sh.tftpl", {
        hostname           = k
        web_backend_ip     = local.proxy_backend_ip
        domain_name        = var.domain_name
        letsencrypt_email  = var.letsencrypt_email
        enable_letsencrypt = var.enable_letsencrypt
      }) :
      templatefile("${path.module}/templates/postgres_user_data.sh.tftpl", {
        hostname          = k
        postgres_db_name  = var.postgres_db_name
        postgres_username = var.postgres_username
        postgres_password = var.postgres_password
        allowed_cidrs     = var.postgres_allowed_cidrs
        vpc_cidr          = var.vpc_cidr
      })
    )
  }

  # ---- Public IP resolution (EIP if allocated, else launch-time public IP) ---
  proxy_public_ips = {
    for k in local.proxy_keys : k =>
    try(var.instances[k].allocate_eip, false) ? aws_eip.instance[k].public_ip : aws_instance.node[k].public_ip
  }
}

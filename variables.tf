# variables.tf
# Every tunable lives here. No CIDR, region, AMI, instance type, domain, or
# machine definition is hardcoded in the resource files.

#########################
# Region / placement
#########################
variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "availability_zone" {
  description = "AZ for both subnets. Leave empty to use the first available AZ in the region."
  type        = string
  default     = ""
}

#########################
# Naming / tagging
#########################
variable "project_name" {
  description = "Short project slug used in resource names and tags."
  type        = string
  default     = "client-aws"
}

variable "environment" {
  description = "Deployment environment (dev/staging/prod)."
  type        = string
  default     = "dev"
}

variable "tags" {
  description = "Extra tags merged into every resource."
  type        = map(string)
  default     = {}
}

#########################
# Network
#########################
variable "vpc_cidr" {
  description = "CIDR block for the custom VPC."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "public_subnet_cidr" {
  description = "CIDR block for the public subnet (must be inside vpc_cidr)."
  type        = string
  default     = "10.20.1.0/24"
}

variable "private_subnet_cidr" {
  description = "CIDR block for the private subnet (must be inside vpc_cidr)."
  type        = string
  default     = "10.20.2.0/24"
}

#########################
# Ubuntu AMI lookup (no hardcoded AMI IDs)
#########################
variable "ubuntu_ami_owner" {
  description = "AMI owner account id. 099720109477 = Canonical."
  type        = string
  default     = "099720109477"
}

variable "ubuntu_ami_name_filter" {
  description = "Name filter for the Ubuntu AMI lookup."
  type        = string
  default     = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"
}

variable "ubuntu_ami_architecture" {
  description = "CPU architecture for the AMI lookup."
  type        = string
  default     = "x86_64"
}

#########################
# Access
#########################
variable "key_pair_name" {
  description = "Optional existing EC2 key pair. Empty = rely on SSM Session Manager (recommended)."
  type        = string
  default     = ""
}

#########################
# Web / sample site
#########################
variable "sample_website_url" {
  description = "URL of the sample website (single HTML file, .tar.gz, or .zip)."
  type        = string
  default     = "https://github.com/StartBootstrap/startbootstrap-clean-blog/archive/refs/heads/master.tar.gz"
}

#########################
# Reverse proxy / TLS
#########################
variable "domain_name" {
  description = "Public FQDN served by the reverse proxy. Empty = HTTP-only (no valid TLS possible)."
  type        = string
  default     = ""
}

variable "letsencrypt_email" {
  description = "Contact email for Let's Encrypt registration."
  type        = string
  default     = ""
}

variable "enable_letsencrypt" {
  description = "Issue a Let's Encrypt cert on the proxy. Requires a real domain_name resolving to the proxy."
  type        = bool
  default     = false
}

variable "route53_zone_id" {
  description = "Optional Route53 hosted zone id. If set (with domain_name), an A record is created for the proxy."
  type        = string
  default     = ""
}

#########################
# PostgreSQL (standalone EC2 - not RDS/Aurora/serverless)
#########################
variable "postgres_version" {
  description = "Informational Postgres major version (actual version is the Ubuntu distro default; auto-detected at boot)."
  type        = string
  default     = "14"
}

variable "postgres_db_name" {
  description = "Application database created on the Postgres server."
  type        = string
  default     = "appdb"
}

variable "postgres_username" {
  description = "Application database role."
  type        = string
  default     = "appuser"
}

variable "postgres_password" {
  description = "Password for the Postgres role. Passed through user_data - see state caveat in README."
  type        = string
  sensitive   = true
}

variable "postgres_allowed_cidrs" {
  description = "CIDRs permitted to reach Postgres on 5432. Public 0.0.0.0/0 is rejected by validation."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.postgres_allowed_cidrs, "0.0.0.0/0")
    error_message = "postgres_allowed_cidrs must not contain 0.0.0.0/0 - restrict to specific addresses."
  }
  validation {
    condition     = alltrue([for c in var.postgres_allowed_cidrs : can(cidrhost(c, 0))])
    error_message = "Every entry in postgres_allowed_cidrs must be a valid IPv4 CIDR (e.g. 203.0.113.10/32)."
  }
}

variable "postgres_allow_from_web" {
  description = "Also allow the private web SG to reach Postgres on 5432."
  type        = bool
  default     = true
}

#########################
# Dynamic machine definitions (scale up to 10)
#########################
variable "instances" {
  description = "Map of EC2 instances to create. Role drives subnet, SG, and user_data selection."
  type = map(object({
    role                = string
    subnet_type         = string
    instance_type       = string
    associate_public_ip = optional(bool, false)
    allocate_eip        = optional(bool, false)
  }))

  validation {
    condition     = length(var.instances) <= 10
    error_message = "A maximum of 10 instances is allowed."
  }
  validation {
    condition     = length(var.instances) >= 1
    error_message = "Define at least one instance."
  }
  validation {
    condition     = alltrue([for k, v in var.instances : contains(["web", "proxy", "postgres"], v.role)])
    error_message = "Each instance.role must be one of: web, proxy, postgres."
  }
  validation {
    condition     = alltrue([for k, v in var.instances : contains(["public", "private"], v.subnet_type)])
    error_message = "Each instance.subnet_type must be one of: public, private."
  }
  validation {
    condition     = alltrue([for k, v in var.instances : v.role != "web" || v.subnet_type == "private"])
    error_message = "web instances must be placed in the private subnet (no public IP)."
  }
  validation {
    condition     = alltrue([for k, v in var.instances : v.role != "web" || v.associate_public_ip == false])
    error_message = "web instances must not associate a public IP."
  }
}

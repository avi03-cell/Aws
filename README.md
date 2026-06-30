# Secure AWS Web Stack + Standalone PostgreSQL (Terraform)

A native, module-free Terraform project that provisions a custom VPC, a public
Nginx **reverse proxy** terminating Let's Encrypt TLS, a **private** Nginx web
server with no public IP, a **NAT Gateway** for private outbound traffic, and a
**standalone PostgreSQL EC2** locked down to restricted CIDRs. Administration is
via **SSM Session Manager** — no inbound SSH by default.

> All commands in this repo are executed through the **`rtk`** proxy. See
> [`CLAUDE.md`](./CLAUDE.md). Examples below show the `rtk` prefix.

---

## Architecture

```
                          Internet
                             │
              80/443 ┌───────┴────────┐  TCP 5432 (only from
                     │                │  postgres_allowed_cidrs)
                     ▼                ▼
        ┌──────────────────────────────────────────────────────────┐
        │ VPC  10.20.0.0/16  (DNS support + hostnames enabled)      │
        │                                                          │
        │  ┌──────────── PUBLIC subnet 10.20.1.0/24 ────────────┐  │
        │  │  Internet Gateway  ◄── public route 0.0.0.0/0      │  │
        │  │                                                    │  │
        │  │   [proxy1]  Nginx + Certbot  (EIP, public IP)      │  │
        │  │      │  terminates HTTPS, proxies HTTP             │  │
        │  │      │                                             │  │
        │  │   [db1]  PostgreSQL EC2 (public IP, SG-restricted) │  │
        │  │                                                    │  │
        │  │   [NAT Gateway + EIP]  ── outbound for private ──┐ │  │
        │  └──────────────────────────────────────────────────┼─┘  │
        │                                                      │    │
        │         proxy_pass http://10.20.2.10  (VPC-local)    │    │
        │                       │                              │    │
        │  ┌──────────── PRIVATE subnet 10.20.2.0/24 ──────────▼─┐  │
        │  │  private route 0.0.0.0/0 ──► NAT Gateway (outbound)  │  │
        │  │                                                     │  │
        │  │   [web1]  Nginx  (NO public IP, static 10.20.2.10)  │  │
        │  │      inbound 80 only from proxy SG                  │  │
        │  └─────────────────────────────────────────────────────┘  │
        └──────────────────────────────────────────────────────────┘
```

**Traffic flow**
1. Client hits `https://<domain>` → resolves to the proxy's EIP.
2. Proxy (public subnet) terminates TLS and `proxy_pass` to the web instance's
   static private IP over the VPC-local route.
3. Web instance (private subnet) serves the sample site on port 80, accepting
   connections only from the proxy security group.
4. Private instances reach the internet for `apt`/downloads **outbound only**
   through the NAT Gateway.
5. A DBA connects to PostgreSQL on 5432 only from an address in
   `postgres_allowed_cidrs`.

---

## Prerequisites
- Terraform >= 1.5, AWS provider ~> 5.60 (pinned in `versions.tf`).
- AWS credentials in the environment (`aws sts get-caller-identity` works).
- `rtk` installed and on `PATH`.
- For real TLS: a **real domain** whose DNS A record points to the proxy EIP.

---

## Configuration
Copy the example and edit:
```bash
rtk cp terraform.tfvars.example terraform.tfvars
```
Key inputs (full list in `variables.tf`):
- `aws_region`, `availability_zone`
- `vpc_cidr`, `public_subnet_cidr`, `private_subnet_cidr`
- `instances` — the dynamic machine map (max 10; roles `web`/`proxy`/`postgres`)
- `sample_website_url`
- `domain_name`, `letsencrypt_email`, `enable_letsencrypt`, `route53_zone_id`
- `postgres_db_name`, `postgres_username`, `postgres_password` (sensitive),
  `postgres_allowed_cidrs`, `postgres_allow_from_web`

Pass the DB password without writing it to disk:
```bash
export TF_VAR_postgres_password='a-strong-secret'
```

---

## Remote state backend (recommended before team/prod use)
By default the project uses **local state** so `init` works immediately. For any
shared or production use, switch to an encrypted, locking S3 backend. A
ready-to-uncomment block is already in `versions.tf`.

1. **Bootstrap the bucket once** (a one-time, out-of-band step — the bucket that
   holds state cannot itself live in this state):
   ```bash
   rtk aws s3api create-bucket --bucket my-tf-state-bucket --region us-east-1
   rtk aws s3api put-bucket-versioning --bucket my-tf-state-bucket \
     --versioning-configuration Status=Enabled
   rtk aws s3api put-bucket-encryption --bucket my-tf-state-bucket \
     --server-side-encryption-configuration \
     '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"aws:kms"}}]}'
   ```
2. **Uncomment** the `backend "s3"` block in `versions.tf` and set `bucket`/`key`/`region`.
3. **Migrate** existing local state into it:
   ```bash
   rtk terraform init -migrate-state
   ```

`use_lockfile = true` gives native S3 state locking (Terraform >= 1.10) with no
DynamoDB table required. Commit `.terraform.lock.hcl` (already tracked) so
provider versions are pinned across the team.

---

## Deploy
```bash
rtk terraform fmt -recursive
rtk terraform init
rtk terraform validate
rtk terraform plan  -var-file="terraform.tfvars"
rtk terraform apply -var-file="terraform.tfvars"
rtk terraform output
```

## Validate
```bash
rtk bash scripts/validate.sh
# or individually:
rtk terraform validate
rtk terraform plan -var-file="terraform.tfvars"

# Optional AWS-side checks:
rtk aws sts get-caller-identity
rtk aws ec2 describe-instances
rtk aws ec2 describe-nat-gateways
```

Connect to an instance without SSH (uses the SSM instance profile):
```bash
rtk aws ssm start-session --target <instance-id>   # ids from `terraform output instance_ids`
```

## Destroy
```bash
rtk bash scripts/destroy.sh
# or:
rtk terraform destroy -var-file="terraform.tfvars"
```

---

## Scaling to N machines (up to 10)
Add entries to the `instances` map — role drives everything:
```hcl
instances = {
  web1   = { role = "web",      subnet_type = "private", instance_type = "t3.micro", associate_public_ip = false }
  web2   = { role = "web",      subnet_type = "private", instance_type = "t3.micro", associate_public_ip = false }
  proxy1 = { role = "proxy",    subnet_type = "public",  instance_type = "t3.micro", associate_public_ip = true, allocate_eip = true }
  db1    = { role = "postgres", subnet_type = "public",  instance_type = "t3.micro", associate_public_ip = true }
}
```
Validation blocks: more than 10 instances, unknown roles, `web` with a public IP,
`web` outside the private subnet, and `0.0.0.0/0` in `postgres_allowed_cidrs`.
Each `web` gets a deterministic private IP (`10.20.2.10`, `.11`, …); the proxy
forwards to the first one. For multiple web backends, extend the proxy template
with an `upstream` block.

---

## Let's Encrypt behavior
- `enable_letsencrypt = false` (default) **or** empty `domain_name`: the proxy
  serves **HTTP only**. A valid certificate **cannot** be issued without a real
  domain that resolves to the proxy — this is expected, not a bug.
- `enable_letsencrypt = true` **and** a real `domain_name` whose DNS A record
  points at the proxy EIP: Certbot obtains the cert and configures the
  HTTP→HTTPS redirect automatically on first boot.
- If `route53_zone_id` + `domain_name` are set, Terraform creates the A record
  pointing to the proxy. Otherwise create the DNS record yourself **before**
  enabling Let's Encrypt.

---

## Security notes
- **No inbound SSH** from the internet. Use SSM Session Manager (instance role
  has `AmazonSSMManagedInstanceCore`). An optional `key_pair_name` is supported
  but not required.
- **PostgreSQL** is never exposed to `0.0.0.0/0` (validation-enforced). 5432 is
  open only to `postgres_allowed_cidrs` and optionally the web SG; `pg_hba.conf`
  mirrors those CIDRs with **SCRAM** auth as defense in depth.
- **Private web tier** has no public IP and only accepts port 80 from the proxy
  SG.
- **NAT Gateway** is outbound-only source-NAT for the private subnet — it is not
  an inbound forwarding device.
- IMDSv2 is required; root EBS volumes are encrypted.
- **State & secrets:** `postgres_password` is marked `sensitive` and is never an
  output, but because it is injected through EC2 `user_data`, it **will appear in
  the Terraform state file and in the instance's user_data**. Use the encrypted,
  locking S3 backend described in "Remote state backend" above and treat state as
  secret. In production, fetch the password at boot from SSM Parameter Store /
  Secrets Manager via the instance role instead of passing it through user_data.

---

## Known limitations / production improvements
- **Public DB exposure** exists only to satisfy the "restricted public external
  access" requirement. In production, place Postgres in the **private** subnet
  and reach it via SSM port-forwarding, a bastion, Client VPN, or VPN/Direct
  Connect — or use **RDS**.
- **Single AZ / single NAT.** One AZ and one NAT Gateway = no HA. Production
  would span ≥2 AZs with redundant NAT and subnets.
- **Self-managed TLS on one proxy** is a single point of failure. Prefer an
  **ALB + ACM** for managed certs and redundancy.
- **Secrets in state/user_data** as noted above — move to Secrets Manager.
- **Local state by default.** A ready-to-uncomment encrypted S3 backend with
  native locking is provided in `versions.tf` (see "Remote state backend"); enable
  it before any team or production use.
- Sample-site download depends on an external URL; a fallback page is generated
  if it fails.

# Secure Two-Tier Web Stack on AWS — Project Documentation

**Prepared for:** Assignment delivery
**Status:** Deployed, tested, and serving live traffic over HTTPS
**Live example:** `https://avneet.site (valid Let's Encrypt certificate, HTTP→HTTPS redirect)

---

## 0. How to read this document

This document is written for **two audiences at once**:

- **Managers / non-technical readers** — read sections 1, 2, 3, 12, and 13. They explain *what* was built, *why*, what it costs, and what it does and does not protect against, in plain language.
- **Technical reviewers** — every section applies. Sections 4–11 contain the
  architecture, the exact AWS components, and the reasoning behind every design decision.

Wherever a technical term first appears it is **bolded** and explained, and there is a
full **glossary in section 14**.

---

## Table of contents

1. Executive summary
2. What was delivered (at a glance)
3. How each assignment requirement was met (Step 1 → Step 13)
4. Architecture overview & diagram
5. The network layer (VPC, subnets, gateways, routing)
6. The compute layer (the three servers)
7. Security model (firewalls, access, secrets)
8. The web tier and HTTPS (reverse proxy + Let's Encrypt)
9. The database tier (PostgreSQL on EC2)
10. Infrastructure as Code (Terraform) & how it stays "no hardcoding"
11. Scaling to 10 machines
12. Problems encountered during deployment and how they were solved
13. Security posture, known limitations & production recommendations
14. Glossary (plain-language definitions)
15. Appendix: file-by-file reference

---

## 1. Executive summary

This project builds a **secure, production-style web platform on Amazon Web Services
(AWS)**, entirely from code. Nothing was clicked together by hand in the AWS web console —
the whole environment is described in **Terraform** (an Infrastructure-as-Code tool), so it
can be reviewed, version-controlled, destroyed, and rebuilt identically on demand.

The platform follows a **two-tier "defence in depth" design**:

- A **public entry point** (a hardened reverse proxy) is the only thing exposed to the
  internet. It terminates **HTTPS** with a free, auto-renewing **Let's Encrypt** certificate.
- The **actual website lives on a private server** that has **no public address at all**.
  It can only be reached *through* the proxy, over the internal private network.
- A separate **PostgreSQL database server** runs on its own machine, reachable only from a
  small, explicitly allowed list of IP addresses — never the whole internet.
- The private server still needs to download updates and the sample website, so a
  **NAT Gateway** gives it *outbound-only* internet access. The internet can never start a
  connection *inwards* through it.
- Administrators connect to the servers through **AWS Systems Manager Session Manager**, so
  there is **no SSH port open to the internet**.

The result is a layout that mirrors how real companies expose web applications safely, while
remaining small, understandable, and fully reproducible.

---

## 2. What was delivered (at a glance)

| Deliverable | Delivered? | Where |
|---|---|---|
| Custom VPC built before any compute | ✅ | `network.tf` |
| Exactly one public + one private subnet | ✅ | `network.tf` |
| Ubuntu web server, private, running Nginx | ✅ | `compute.tf`, `templates/web_user_data.sh.tftpl` |
| Sample website pulled from the internet | ✅ | StartBootstrap "Clean Blog" theme |
| HTTPS via Let's Encrypt | ✅ | `templates/proxy_user_data.sh.tftpl` |
| NAT Gateway + Elastic IP for private egress | ✅ | `network.tf` |
| Standalone PostgreSQL on EC2 (no RDS) | ✅ | `compute.tf`, `templates/postgres_user_data.sh.tftpl` |
| DB config + Security Group for restricted public access | ✅ | `templates/postgres_user_data.sh.tftpl`, `security_groups.tf` |
| 100% Terraform, native resources, no console clicks | ✅ | whole repo |
| Fully variable-driven, scalable to 10 machines | ✅ | `variables.tf`, `terraform.tfvars` |
| Admin without internet-facing SSH | ✅ | `iam.tf` (SSM Session Manager) |

---

## 3. How each assignment requirement was met

| # | Assignment step | How it was satisfied |
|---|---|---|
| **1** | Automation / DevOps only, no console clicks | The entire environment is Terraform code. Every change goes through `terraform plan` → `terraform apply`. No resource was created or edited by hand in the AWS console. |
| **2** | Build natively on AWS | Only native AWS primitives are used: VPC, Subnet, Internet Gateway, NAT Gateway, EIP, Route Tables, Security Groups, EC2, IAM. No third-party "black-box" modules. |
| **3** | Custom VPC before compute | The VPC, subnets, gateways and routes are defined in `network.tf` and Terraform's dependency graph guarantees they exist *before* any server is launched. |
| **4** | Exactly two subnets (1 public, 1 private) | One public subnet (`10.20.1.0/24`) and one private subnet (`10.20.2.0/24`). |
| **5** | Ubuntu EC2 in the **private** subnet | `web1` runs Ubuntu 22.04 in the private subnet with **no public IP** (enforced by code validation). |
| **6** | Nginx + sample website from the internet | The private server installs Nginx and downloads the StartBootstrap "Clean Blog" site, extracting it into the web root (with a generated fallback page if the download ever fails). |
| **7** | Let's Encrypt SSL | The public reverse proxy obtains and installs a real Let's Encrypt certificate and redirects HTTP to HTTPS. |
| **8** | NAT Gateway + EIP for safe private→internet | A NAT Gateway with its own Elastic IP lets the private server reach the internet **outbound only**. |
| **9** | Standalone PostgreSQL on EC2 (no RDS/serverless) | `db1` runs PostgreSQL installed directly on an Ubuntu EC2 instance. |
| **10** | DB config + Security Group for restricted public access | `postgresql.conf` listens on all interfaces, `pg_hba.conf` is generated from an allow-list, and the Security Group opens port 5432 **only** to specific IP ranges (never `0.0.0.0/0`). |
| **11** | Entirely in Terraform | Yes — see the file list in the appendix. |
| **12** | Understand the network, don't blindly copy | The design deliberately separates public/private tiers, uses a reverse proxy (not NAT) for inbound, and documents *why* at every step (this document). |
| **13** | Variable-driven, scale/recreate up to 10 machines | All inputs live in `.tfvars`. Servers are defined as a map and created with a `for_each` loop, with validation capping the count at 10. |

---
---
---
---
---
---

## 4. Architecture overview & diagram

```
                                  Internet
                                     │
                 (DNS: avneet.site → proxy Elastic IP)
                                     │
         80/443 ┌───────────────────┴───────────────────┐  TCP 5432
                │                                        │  (only from
                ▼                                        ▼   allowed CIDRs)
   ┌───────────────────────────────────────────────────────────────────────┐
   │  VPC  10.20.0.0/16   (DNS resolution + hostnames enabled)              │
   │                                                                        │
   │  ┌──────────────── PUBLIC subnet  10.20.1.0/24 ───────────────────┐    │
   │  │  Internet Gateway ◄── route 0.0.0.0/0 (in + out)               │    │
   │  │                                                                │    │
   │  │   [proxy1]  Nginx + Certbot   (Elastic IP, public)             │    │
   │  │       │  terminates HTTPS, forwards cleartext HTTP             │    │
   │  │       │                                                        │    │
   │  │   [db1]    PostgreSQL  (public IP, port 5432 SG-restricted)    │    │
   │  │                                                                │    │
   │  │   [NAT Gateway + Elastic IP] ── outbound path for private ──┐  │    │
   │  └─────────────────────────────────────────────────────────────┼──┘   │
   │                                                                 │      │
   │     proxy forwards to → http://10.20.2.10  (private, VPC-local) │      │
   │                              │                                  │      │
   │  ┌──────────────── PRIVATE subnet 10.20.2.0/24 ─────────────────▼──┐   │
   │  │  route 0.0.0.0/0 → NAT Gateway  (outbound only)                 │   │
   │  │                                                                 │   │
   │  │   [web1]  Nginx + sample website   (NO public IP, 10.20.2.10)   │   │
   │  │           inbound port 80 allowed ONLY from the proxy's SG      │   │
   │  └─────────────────────────────────────────────────────────────────┘  │
   └───────────────────────────────────────────────────────────────────────┘

   Admin access to ALL servers:  AWS Systems Manager Session Manager
   (no SSH port 22 open to the internet)
```

**The request journey (what happens when a visitor opens the site):**

1. The visitor's browser resolves `avneet.site to the proxy's **Elastic IP**.
2. The request hits the **reverse proxy** in the public subnet on port 443 (HTTPS).
3. The proxy decrypts the request and forwards it as plain HTTP to the **private web
   server** at `10.20.2.10`, travelling only over the VPC's internal network.
4. The web server returns the page; the proxy re-encrypts it and sends it back to the visitor.
5. The private web server never talks to the internet directly except for *outbound* updates
   through the NAT Gateway.

---

## 5. The network layer

Everything sits inside one **custom VPC** — an isolated private network in AWS.

| Component | Value / role | Why |
|---|---|---|
| **VPC** | `10.20.0.0/16`, DNS support + hostnames enabled | A private, isolated address space we fully control. DNS hostnames are needed for the SSM agent and general name resolution. |
| **Public subnet** | `10.20.1.0/24` | Holds anything that may be reached from the internet: the reverse proxy, the database server, and the NAT Gateway. |
| **Private subnet** | `10.20.2.0/24` | Holds the web server, which must stay hidden from the internet. |
| **Internet Gateway (IGW)** | Attached to the VPC | The doorway between the **public** subnet and the internet (both directions). |
| **NAT Gateway + Elastic IP** | Lives in the public subnet | Lets **private** servers reach the internet **outbound only** (updates, downloads). The internet cannot initiate connections inward through it. |
| **Public route table** | `0.0.0.0/0 → Internet Gateway` | Sends public-subnet traffic to the internet. |
| **Private route table** | `0.0.0.0/0 → NAT Gateway` | Sends private-subnet outbound traffic through the NAT. |

### Why a NAT Gateway is **outbound-only** (a key concept)

A NAT Gateway performs **source network address translation**: when the private server
reaches out, the NAT rewrites the "from" address to its own Elastic IP and remembers the
connection so the reply can find its way back. It has **no inbound listener and no port
forwarding** — so the internet physically cannot use it to start a connection *into* the
private subnet. This is precisely why the private web server can download software while
staying unreachable from outside.

> **Common misconception (deliberately avoided):** A NAT Gateway is *not* a way to publish a
> private server. Publishing inbound traffic is the job of the reverse proxy (next section).

---

## 6. The compute layer — the three servers

All three servers are **Ubuntu 22.04** EC2 instances of type `t3.micro`. The Ubuntu image
is **looked up automatically** at deploy time (so we always get the latest patched image and
never hardcode an image ID).

| Server | Subnet | Public? | Role |
|---|---|---|---|
| **proxy1** | Public | Yes (Elastic IP) | Public HTTPS entry point; reverse proxy + Let's Encrypt |
| **web1** | Private | **No** | The actual website (Nginx + sample site) |
| **db1** | Public | Yes | Standalone PostgreSQL database |

Each server configures itself on first boot using a **cloud-init script** (a startup script
AWS runs automatically). There is one script per role, so a server's behaviour is decided
entirely by its declared role.

Each server also has hardening applied: **IMDSv2 required** (protects instance credentials),
**encrypted disks**, and an **IAM role for SSM** instead of SSH keys.

---

## 7. Security model

Security is layered. Each layer is independent, so a mistake in one does not collapse the
whole system ("defence in depth").

### 7.1 Firewalls (Security Groups)

A **Security Group** is a virtual firewall attached to a server.

| Security Group | Inbound allowed | Meaning |
|---|---|---|
| **proxy** | 80 + 443 from anywhere | The public web entry point. |
| **web** | 80 **only from the proxy's Security Group** | The website can be reached *only* through the proxy — not directly, not from the internet. |
| **postgres** | 5432 only from `postgres_allowed_cidrs` (+ optionally the web server) | The database is reachable only from explicitly approved addresses. `0.0.0.0/0` (the whole internet) is **rejected automatically by the code**. |

> Note: the web firewall rule references the proxy *by Security Group*, not by IP. This means
> it keeps working even if the proxy is rebuilt and gets a new address.

### 7.2 No internet-facing SSH

Instead of opening port 22 to the world (a constant target for attackers), every server has
an **IAM role** granting **AWS Systems Manager Session Manager**. Administrators open a shell
through AWS's authenticated, audited channel:

```
aws ssm start-session --target <instance-id>
```

### 7.3 Secrets

The database password is marked **sensitive** in Terraform (never shown in logs or outputs).
Because it is injected into the server's startup script, it does end up inside the Terraform
**state file** and the instance's startup data — this is documented honestly, and the
recommended hardening (a managed secret store) is listed in section 13.

---

## 8. The web tier and HTTPS

### 8.1 Why a reverse proxy exists

The assignment requires the website server to be **private** (no public IP) yet still serve
the public internet over HTTPS. Those two requirements are only compatible with a **two-tier
ingress**:

- The **reverse proxy** in the public subnet holds the public address and the TLS certificate.
- It forwards each request inward to the **private** web server over the VPC's internal
  network.
- The web server's firewall only trusts the proxy.

This is exactly how production systems expose private application servers.

### 8.2 The sample website

The private server downloads the **StartBootstrap "Clean Blog"** theme (a real, multi-page
static website: `index.html`, `about.html`, `post.html`, `contact.html`) and serves it with
Nginx. If the download ever fails, the server generates a fallback page showing its hostname,
private IP, and deployment time, so the backend always answers.

### 8.3 Let's Encrypt — and how it survives a rebuild

The proxy uses **Certbot** to obtain a free Let's Encrypt certificate and to switch the site
to HTTPS with an automatic HTTP→HTTPS redirect. Certificates auto-renew via a built-in timer.

Because this domain's DNS is managed **outside** AWS, the proxy's public IP can change when
the whole stack is destroyed and rebuilt, and the certificate cannot be issued until DNS
points at the new address. To handle this gracefully, the proxy runs a **self-healing
certificate routine**: a background timer keeps retrying issuance until DNS resolves to the
proxy, then installs the certificate and switches itself off. In practice this means: rebuild
the stack, point your DNS record at the new IP, and HTTPS comes up automatically within a few
minutes — with no manual certificate step.

---

## 9. The database tier (PostgreSQL on EC2)

PostgreSQL is installed **directly on an Ubuntu EC2 instance** — no AWS RDS, Aurora, or
serverless database, exactly as required.

On first boot the server:

- Sets `listen_addresses = '*'` so PostgreSQL accepts network connections.
- Enables **SCRAM-SHA-256** password hashing (modern, secure).
- Generates `pg_hba.conf` (PostgreSQL's host-based access list) from the **same allow-list**
  used by the firewall, plus the VPC's own range.
- Creates the application **database**, **user**, and **password** from variables.

### Why the database is in the **public** subnet

The assignment explicitly asks for **restricted public external connections** to PostgreSQL —
for example, a database administrator connecting from an office IP. A fully private server has
no public address and cannot be reached externally at all. To satisfy the requirement, the
database instance is in the public subnet, but it is locked down on **two** levels:

1. The **Security Group** opens 5432 only to the approved IP ranges (`postgres_allowed_cidrs`).
2. **`pg_hba.conf`** independently restricts which networks may authenticate.

This is the most exposed part of the design *by request*; section 13 explains the safer
production alternative.

---

## 10. Infrastructure as Code (Terraform) & "no hardcoding"

Everything is Terraform. There are **no hardcoded values** in the resource files — they all
read from variables, and the real values live in `terraform.tfvars`.

Configurable inputs include: region and availability zone, all CIDR ranges, the Ubuntu image
filter, instance types, the sample-website URL, the domain and Let's Encrypt settings, the
database name/user/password, the allowed database CIDRs, tags, and the full list of machines.

The code also **validates its own inputs** before anything is built — it will refuse to:

- create more than **10** machines,
- give the private web server a public IP,
- open the database to `0.0.0.0/0`,
- accept an unknown server role.

---

## 11. Scaling to 10 machines

Servers are defined as a simple map in `terraform.tfvars`. To add or remove machines, you
edit the map — nothing else. Example:

```hcl
instances = {
  web1   = { role = "web",      subnet_type = "private", instance_type = "t3.micro", associate_public_ip = false }
  web2   = { role = "web",      subnet_type = "private", instance_type = "t3.micro", associate_public_ip = false }
  proxy1 = { role = "proxy",    subnet_type = "public",  instance_type = "t3.micro", associate_public_ip = true, allocate_eip = true }
  db1    = { role = "postgres", subnet_type = "public",  instance_type = "t3.micro", associate_public_ip = true }
}
```

Terraform creates one server per entry, automatically choosing the right subnet, firewall,
and startup script from each server's **role**. The code caps the total at 10.

---

## 12. Problems encountered during deployment and how they were solved

This section is included for full transparency — real deployments hit real issues, and each
was fixed *in the code* so the fix is permanent and reproducible.

| # | Symptom | Root cause | Permanent fix |
|---|---|---|---|
| 1 | `terraform apply` failed creating a firewall rule | AWS rejects apostrophes in Security Group rule *descriptions*; "Let's Encrypt" contained one | Removed the apostrophe from the description text |
| 2 | Website returned **502 Bad Gateway** | The private web server's startup ran `apt-get` *before* the NAT Gateway's data path was ready, so Nginx never installed | Hardened all startup scripts: force IPv4, **wait for the network**, and **retry** package installs |
| 3 | Site reachable on HTTP but **not HTTPS (port 443)** | Let's Encrypt was disabled in the config | Enabled Let's Encrypt |
| 4 | After a destroy + rebuild, HTTPS broke again ("connection refused") | The proxy's public IP changed, DNS still pointed at the old IP, and the one-shot certificate attempt gave up | Added a **self-healing certificate timer** that keeps retrying until DNS is correct, then stops itself |
| 5 | Could open the home page but "couldn't navigate" to other pages | Not a real bug — all pages existed and worked over HTTP; the browser was forcing HTTPS (which was temporarily down) | Resolved automatically once HTTPS (#4) was fixed |

**Takeaway:** the trickiest issues were *timing* problems (private servers booting before the
network is ready; certificates issued before DNS is updated). Both are now self-correcting.

---

## 13. Security posture, known limitations & production recommendations

**What this design protects well:**

- The website server is genuinely private and only reachable through the proxy.
- No SSH is exposed to the internet; access is authenticated and audited via SSM.
- The database is never open to the whole internet.
- Disks are encrypted and instance metadata is protected (IMDSv2).
- HTTPS is real, valid, and auto-renewing.

**Known limitations (and the production-grade improvement for each):**

| Limitation | Why it exists | Recommended for production |
|---|---|---|
| Database has a public IP | The assignment requires restricted *public* DB access | Move the DB to the private subnet; reach it via SSM port-forwarding, a bastion, or VPN |
| Single Availability Zone & single NAT | Keeps the assignment small and low-cost | Span 2+ AZs with redundant NAT for high availability |
| Self-managed TLS on one proxy | Demonstrates Let's Encrypt directly | Use an AWS Application Load Balancer + ACM-managed certificates |
| DB password passes through startup data/state | Simplicity | Store secrets in AWS Secrets Manager / SSM Parameter Store and fetch at boot |
| Local Terraform state by default | Works out of the box | Use the provided (commented) encrypted S3 backend with state locking |

---

## 14. Glossary (plain language)

- **AWS** — Amazon Web Services, a cloud provider that rents computing/network resources.
- **Terraform** — a tool that builds cloud infrastructure from text files ("Infrastructure as
  Code"), so it's repeatable and reviewable.
- **VPC (Virtual Private Cloud)** — your own isolated private network inside AWS.
- **Subnet** — a slice of the VPC's address range. "Public" can reach the internet directly;
  "private" cannot.
- **CIDR (e.g. `10.20.0.0/16`)** — a notation for a range of IP addresses.
- **EC2 instance** — a virtual server.
- **AMI** — the template image an EC2 server boots from (here, Ubuntu).
- **Internet Gateway** — the VPC's door to the internet for public subnets.
- **NAT Gateway** — lets private servers reach *out* to the internet, but never lets the
  internet reach *in*.
- **Elastic IP (EIP)** — a fixed public IP address you own and can attach to a server.
- **Security Group** — a virtual firewall around a server.
- **Reverse proxy** — a public server that receives requests and forwards them to a hidden
  backend server.
- **Nginx** — popular web server / reverse proxy software.
- **Let's Encrypt / Certbot** — a free certificate authority / the tool that fetches and
  installs its HTTPS certificates.
- **HTTPS / TLS / SSL** — encryption that protects traffic between browser and server.
- **PostgreSQL** — a popular open-source relational database.
- **`pg_hba.conf`** — PostgreSQL's file that decides which networks may connect.
- **SSM Session Manager** — AWS's secure way to open a shell on a server without SSH.
- **IAM role** — a set of AWS permissions assigned to a server (instead of stored keys).
- **cloud-init / user_data** — the startup script AWS runs automatically on a new server.
- **IMDSv2** — the hardened way servers read their own metadata/credentials.

---

## 15. Appendix: file-by-file reference

```
.
├── versions.tf               # Terraform & provider versions; (commented) S3 remote-state backend
├── providers.tf              # AWS provider (region only)
├── variables.tf              # All inputs + validation (max 10, role checks, no 0.0.0.0/0, no public web IP)
├── locals.tf                 # Derived wiring: role→subnet/SG/startup-script, static web IP
├── network.tf                # VPC, subnets, Internet Gateway, NAT Gateway + EIP, route tables
├── security_groups.tf        # proxy / web / postgres firewalls
├── iam.tf                    # SSM instance role + profile (no SSH)
├── compute.tf                # Ubuntu image lookup, the servers (for_each), EIPs, optional DNS record
├── outputs.tf                # Safe outputs only (never the DB password)
├── terraform.tfvars.example  # Sample inputs to copy and edit
├── templates/
│   ├── web_user_data.sh.tftpl       # Private web server bootstrap (Nginx + sample site)
│   ├── proxy_user_data.sh.tftpl     # Reverse proxy bootstrap (Nginx + self-healing Let's Encrypt)
│   └── postgres_user_data.sh.tftpl  # PostgreSQL bootstrap (config + restricted access)
└── scripts/
    ├── validate.sh           # format + init + validate + plan
    └── destroy.sh            # guarded teardown
```

**Everyday commands:**

```bash
terraform init                                 # one-time setup
terraform plan  -var-file="terraform.tfvars"   # preview changes
terraform apply -var-file="terraform.tfvars"   # build / update
terraform output                               # show endpoints
terraform destroy -var-file="terraform.tfvars" # tear everything down
```

---

*End of client documentation.*

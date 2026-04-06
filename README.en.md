# infra-terraform-public

[한국어 README](./README.md)

Terraform and platform bootstrap repo for an AWS-primary / GCP-DR-candidate Petclinic PoC.  
The goal is not to oversell “multi-cloud” by itself, but to show how the platform was structured around `separate Terraform roots`, `private-cluster operations`, `GitHub Actions + OIDC`, `staged bootstrap`, and a `create/destroy-friendly PoC operating model`.

> This is not a finished DR platform. It is a time-boxed PoC snapshot.  
> The point of the repo is to make the execution order, operating boundaries, and deliberate out-of-repo decisions understandable.

## Highlights

- Separate Terraform roots for AWS core, GCP core, and VPN
- Private EKS / private GKE operated through management hosts and self-hosted runners
- Core infrastructure and platform bootstrap separated on purpose
- GitHub Actions authentication uses OIDC for AWS and GCP
- Tracked `.terraform.lock.hcl`, drift detection workflow, and narrower Argo CD exposure
- Some areas such as Route 53, CloudFront, ACM, WAF, and DMS were intentionally handled outside this repo

## Architecture

```mermaid
flowchart LR
  subgraph AWS["AWS Primary"]
    AWSVPC["VPC + Subnets"]
    EKS["Private EKS"]
    RDS["RDS MySQL"]
    AWSMGMT["Mgmt EC2 Runner"]
    AWSADD["Platform Bootstrap"]
    AWSVPC --> EKS
    AWSVPC --> RDS
    AWSVPC --> AWSMGMT
    EKS --> AWSADD
  end

  subgraph GCP["GCP DR"]
    GCPVPC["VPC + Subnets"]
    GCPRTR["Cloud Router + NAT"]
    GKE["Private GKE"]
    GCPMGMT["Mgmt VM Runner"]
    GCPADD["Platform Bootstrap"]
    GCPVPC --> GKE
    GCPVPC --> GCPRTR
    GCPVPC --> GCPMGMT
    GKE --> GCPADD
  end

  GitHub["GitHub Actions"]
  AWSCFG["SSM Parameter Store"]
  GCPCFG["Parameter Manager / Secret Manager"]

  GitHub --> AWSMGMT
  GitHub --> GCPMGMT
  AWSCFG --> AWSMGMT
  GCPCFG --> GCPMGMT
  AWSVPC <-.-> GCPVPC
```

## Summary

| Area | Contents |
|---|---|
| Core infra | AWS: VPC, EKS, RDS, management EC2 / GCP: VPC, Cloud Router, NAT, private GKE, management VM |
| Interconnect | AWS ↔ GCP VPN + BGP route propagation |
| Platform bootstrap | AWS: ALB Controller, ExternalDNS, External Secrets, Argo CD, Karpenter / GCP: External Secrets, Argo CD, Gateway API |
| Auth | GitHub Actions OIDC for AWS and GCP, including the VPN workflow |
| Reproducibility | tracked lock files, validatable Terraform roots, drift-detection workflow |

## Repo Structure

```text
terraform/
├── aws/seoul-core
├── gcp/seoul-core
├── vpn-aws-gcp
└── modules/

scripts/
├── aws/
└── gcp/
```

## Quick Reproduction Guide

### 1. Prepare config files

- Terraform examples
  - `terraform/aws/seoul-core/terraform.tfvars.example`
  - `terraform/gcp/seoul-core/terraform.tfvars.example`
  - `terraform/vpn-aws-gcp/terraform.tfvars.example`
- Platform env examples
  - `scripts/aws/config/aws.env.example`
  - `scripts/gcp/config/gcp.env.example`

### 2. Prepare GitHub Actions / config sources

Required GitHub repository variables:

- `AWS_IAM_ROLE_ARN`
- `GCP_WORKLOAD_IDENTITY_PROVIDER`
- `GCP_TF_SERVICE_ACCOUNT`

Main config sources:

- AWS Terraform tfvars: `CORE_TFVARS`
- AWS platform env: `PLATFORM_ENV`
- GCP Terraform tfvars: `TERRAFORM_TFVARS`
- GCP platform env: `platform-env`

### 3. Validate locally

```bash
terraform fmt -check -recursive terraform
terraform -chdir=terraform/aws/seoul-core validate
terraform -chdir=terraform/gcp/seoul-core validate
terraform -chdir=terraform/vpn-aws-gcp validate
```

### 4. Recommended execution order

Apply:

1. `terraform-aws-apply`
2. `terraform-gcp-apply`
3. `terraform-vpn-apply`
4. `platform-aws-install`
5. `platform-gcp-install`

Destroy:

1. `platform-gcp-destroy`
2. `platform-aws-destroy`
3. `terraform-vpn-destroy`
4. `terraform-gcp-destroy`
5. `terraform-aws-destroy`

## Operational / Security Notes

- Terraform lock files are committed for each root.
- Workflow tfvars are written to `RUNNER_TEMP` and cleaned up after the job.
- PR quality checks run through `.github/workflows/terraform-quality.yml` with `fmt`, `init -backend=false`, `validate`, and `bash -n`.
- Drift detection runs through `.github/workflows/terraform-drift-detection.yml` and only auto-runs when `ENABLE_DRIFT_DETECTION=true`.
- Scheduled drift checks first verify that the self-hosted runners are actually online.
- Dependabot monitors GitHub Actions and Terraform root dependencies on a weekly cadence.
- AWS Argo CD can be narrowed with `ARGOCD_ALLOWED_CIDRS` and `ARGOCD_ACM_CERT_ARN`.
- GCP Argo CD can be narrowed with HTTPS Gateway plus optional Cloud Armor allowlisting through `argocd_allowed_cidrs` and `ARGOCD_SECURITY_POLICY_NAME`.

## What Is Not In This Repo, And Why

This repo does not try to force every infrastructure item into Terraform. The scope was cut based on operational value and project time.

- Route 53, CloudFront, ACM, and WAF were treated as low-churn edge resources and created manually.
- Repeated destroy/create brought little value for those resources while DNS propagation and CloudFront deployment time slowed the project significantly.
- DMS endpoints and tasks required live RDS state plus extra permissions and configuration, so the time-boxed project prioritized proving the connection path before codifying that layer.

So this repo is not meant to prove “everything was Terraform-managed.” It is meant to show **which core infra and platform bootstrap layers were worth making reproducible first**.

## Scope And Trade-Offs

What this repo proves:

- Multi-cloud core infra split into explicit execution boundaries
- A real operating path for private clusters
- Production-aware basics such as OIDC auth, state separation, and staged bootstrap

What this repo does not prove:

- Production-grade HA VPN
- Full automatic failover / failback
- Edge automation covering Route 53, CloudFront, ACM, and WAF
- DMS task orchestration, promotion, and validated RPO/RTO outcomes
- Ephemeral runners, strict least privilege, and full observability maturity

Known trade-offs:

- The management-host and self-hosted-runner model was a PoC shortcut to make private clusters operable quickly.
- Broad IAM and public SSH were accepted under time and budget constraints, not presented as the desired end state.
- Manual edge resources were a prioritization choice, not a capability gap.
- Manual DMS work reflects live-state and permission complexity; the stronger next step is to turn it into IaC or at least a reproducible runbook.

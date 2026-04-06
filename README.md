# infra-terraform-public

[English README](./README.en.md)

이 레포는 AWS primary / GCP DR 후보 구조의 Petclinic PoC를 위한 Terraform 및 platform bootstrap repo입니다.  
핵심은 멀티클라우드 자체를 과장하는 것이 아니라, `Terraform root 분리`, `private cluster 운영 경로`, `GitHub Actions + OIDC`, `staged bootstrap`, `반복 생성/삭제를 전제로 한 PoC 운영 방식`을 어떻게 설계했는지 보여주는 데 있습니다.

> 이 레포는 완성된 DR 플랫폼이 아니라 time-boxed PoC snapshot입니다.  
> 다만 “데모처럼만 보이는 인프라 레포”가 아니라, 실제 실행 순서, 운영 경계, 그리고 왜 일부 영역을 repo 밖에 뒀는지까지 설명할 수 있게 정리했습니다.

## 핵심 포인트

- AWS core, GCP core, VPN을 별도 Terraform root로 분리
- private EKS / private GKE 운영을 위해 management host + self-hosted runner 경로 구성
- core infra와 platform bootstrap을 분리해 실패 지점과 실행 순서를 명확히 구분
- GitHub Actions는 AWS/GCP 모두 OIDC 기반 인증 사용
- `.terraform.lock.hcl` 추적, drift detection workflow, Argo CD 노출 범위 축소 적용
- Route 53, CloudFront, ACM, WAF, DMS 같은 일부 영역은 의도적으로 이 repo 밖에서 다룸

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

## 구성 요약

| 영역 | 내용 |
|---|---|
| Core infra | AWS: VPC, EKS, RDS, management EC2 / GCP: VPC, Cloud Router, NAT, private GKE, management VM |
| Interconnect | AWS ↔ GCP VPN + BGP route propagation |
| Platform bootstrap | AWS: ALB Controller, ExternalDNS, External Secrets, Argo CD, Karpenter / GCP: External Secrets, Argo CD, Gateway API |
| Auth | GitHub Actions OIDC for AWS / GCP, VPN workflow까지 OIDC로 통일 |
| Reproducibility | lock file 추적, validate 가능한 Terraform roots, drift detection workflow |

## 레포 구성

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

## 빠른 재현 가이드

### 1. 설정 파일 준비

- Terraform 예시 파일
  - `terraform/aws/seoul-core/terraform.tfvars.example`
  - `terraform/gcp/seoul-core/terraform.tfvars.example`
  - `terraform/vpn-aws-gcp/terraform.tfvars.example`
- Platform env 예시 파일
  - `scripts/aws/config/aws.env.example`
  - `scripts/gcp/config/gcp.env.example`

### 2. GitHub Actions / config source 준비

필수 GitHub repository variable:

- `AWS_IAM_ROLE_ARN`
- `GCP_WORKLOAD_IDENTITY_PROVIDER`
- `GCP_TF_SERVICE_ACCOUNT`

주요 config source:

- AWS Terraform tfvars: `CORE_TFVARS`
- AWS platform env: `PLATFORM_ENV`
- GCP Terraform tfvars: `TERRAFORM_TFVARS`
- GCP platform env: `platform-env`

### 3. 로컬 검증

```bash
terraform fmt -check -recursive terraform
terraform -chdir=terraform/aws/seoul-core validate
terraform -chdir=terraform/gcp/seoul-core validate
terraform -chdir=terraform/vpn-aws-gcp validate
```

### 4. 권장 실행 순서

적용:

1. `terraform-aws-apply`
2. `terraform-gcp-apply`
3. `terraform-vpn-apply`
4. `platform-aws-install`
5. `platform-gcp-install`

삭제:

1. `platform-gcp-destroy`
2. `platform-aws-destroy`
3. `terraform-vpn-destroy`
4. `terraform-gcp-destroy`
5. `terraform-aws-destroy`

## 운영 / 보안 메모

- Terraform lock file은 각 root에 커밋해 두었습니다.
- Terraform workflow는 tfvars를 `RUNNER_TEMP`에 생성하고 job 종료 시 정리합니다.
- PR quality gate는 `.github/workflows/terraform-quality.yml`에서 `fmt`, `init -backend=false`, `validate`, `bash -n`을 수행합니다.
- drift detection은 `.github/workflows/terraform-drift-detection.yml`로 관리하며, `ENABLE_DRIFT_DETECTION=true`일 때 12시간 주기로 동작합니다.
- scheduled drift는 self-hosted runner의 online 여부를 먼저 확인해 불필요한 queue 적체를 줄이도록 구성했습니다.
- Dependabot은 GitHub Actions와 Terraform root dependency 업데이트를 주기적으로 점검합니다.
- AWS Argo CD는 `ARGOCD_ALLOWED_CIDRS`, `ARGOCD_ACM_CERT_ARN`으로 노출 범위를 줄일 수 있습니다.
- GCP Argo CD는 HTTPS Gateway + optional Cloud Armor allowlist(`argocd_allowed_cidrs`, `ARGOCD_SECURITY_POLICY_NAME`)를 지원합니다.

## 이 repo에 없는 것과 그 이유

이 repo는 모든 인프라를 무조건 IaC로 담으려 하기보다, 시간과 운영 가치 기준으로 범위를 잘랐습니다.

- Route 53, CloudFront, ACM, WAF는 low-churn edge resource로 보고 수동 생성했습니다.
- 이 자원들은 반복 destroy/create 이점이 작고, DNS 전파와 CloudFront 배포 시간이 전체 실습 속도를 크게 늦췄습니다.
- DMS endpoint/task는 live RDS 상태값과 추가 권한/설정이 필요해, time-boxed PoC에서는 연결 검증을 우선하고 코드화는 뒤로 미뤘습니다.

즉, 이 repo는 “모든 것을 다 Terraform으로 만들었다”를 증명하는 레포가 아니라, **반복 생성/삭제가 필요한 core infra와 platform bootstrap을 어디까지 코드화했는지**를 보여주는 레포입니다.

## 이 repo가 증명하는 것 / 아닌 것

증명하는 것:

- 멀티클라우드 core infra를 root 분리 방식으로 운영하는 구조
- private cluster를 실제로 다루기 위한 실행 경로 설계
- GitHub Actions OIDC, 상태 분리, staged bootstrap 같은 운영 기본기

증명하지 않는 것:

- production-grade HA VPN
- 완전 자동 failover / failback
- Route 53, CloudFront, ACM, WAF 전체를 포함한 edge automation
- DMS task, promotion, RPO/RTO 전반에 대한 검증
- ephemeral runner, strict least privilege, full observability

## Trade-offs

- management host + self-hosted runner는 private cluster 운영 경로를 빠르게 검증하기 위한 PoC 선택입니다.
- broad IAM과 public SSH는 시간과 예산 제약 아래에서 수용한 타협이며, production 권장안은 아닙니다.
- edge resource를 수동으로 둔 것은 기술적으로 몰라서가 아니라, low-churn 자원의 반복 재생성 가치가 낮다고 판단했기 때문입니다.
- DMS를 수동으로 둔 것은 live DB 상태와 권한 이슈를 먼저 해결해야 했기 때문이며, 다음 단계에서는 IaC 또는 runbook 수준으로 끌어올리는 것이 맞습니다.

#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${SCRIPT_DIR}/config"
CONFIG_FILE="${1:-}"
KUBECTL_CACHE_DIR="${KUBECTL_CACHE_DIR:-$(mktemp -d)}"
trap 'rm -rf "$KUBECTL_CACHE_DIR"' EXIT

log() {
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $*"
}

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Missing required command: $cmd" >&2
    exit 1
  fi
}

require_var() {
  local name="$1"
  if [ -z "${!name:-}" ]; then
    echo "Missing required config: $name" >&2
    exit 1
  fi
}

require_any() {
  local required_names=("$@")
  local name
  for name in "${required_names[@]}"; do
    if [ -n "${!name:-}" ]; then
      return 0
    fi
  done
  echo "Missing required config: one of ${required_names[*]}" >&2
  exit 1
}

ensure_file() {
  local path="$1"
  if [ ! -f "$path" ]; then
    echo "Missing file: $path" >&2
    exit 1
  fi
}

role_name_from_arn() {
  local arn="$1"
  local name="${arn##*/}"
  if [ -z "$name" ] || [ "$name" = "$arn" ]; then
    echo "Unable to extract role name from ARN: $arn" >&2
    exit 1
  fi
  printf '%s' "$name"
}

resolve_role_arn() {
  local role_name="$1"
  local arn
  arn="$(aws iam get-role \
    --role-name "$role_name" \
    --query 'Role.Arn' \
    --output text)"

  if [ -z "$arn" ] || [ "$arn" = "None" ]; then
    echo "Unable to resolve ARN for IAM role: $role_name" >&2
    exit 1
  fi
  printf '%s' "$arn"
}

role_uses_web_identity() {
  local role_name="$1"
  local actions
  actions="$(aws iam get-role \
    --role-name "$role_name" \
    --query 'Role.AssumeRolePolicyDocument.Statement[].Action' \
    --output text)"
  echo "$actions" | grep -q "AssumeRoleWithWebIdentity"
}

log_aws_identity() {
  local account
  account="$(aws sts get-caller-identity --query 'Account' --output text 2>/dev/null || true)"
  if [ -n "$account" ] && [ "$account" != "None" ]; then
    log "AWS identity account: ${account} (profile: ${AWS_PROFILE:-default})"
  else
    log "AWS identity check failed; verify credentials (profile: ${AWS_PROFILE:-default})"
  fi
}

run_helm() {
  local label="$1"
  shift
  local tmp
  tmp="$(mktemp)"
  if "$@" >"$tmp" 2>&1; then
    log "${label}: ok"
    rm -f "$tmp"
  else
    echo "Helm failed: ${label}" >&2
    tail -n 80 "$tmp" >&2
    rm -f "$tmp"
    exit 1
  fi
}

wait_for_nodes_ready() {
  local timeout_seconds="${1:-600}"
  local start now ready_count
  start="$(date +%s)"
  log "Waiting for Ready nodes (timeout: ${timeout_seconds}s)"
  while true; do
    ready_count="$(kubectl get nodes --no-headers 2>/dev/null | awk '$2 ~ /Ready/ {count++} END {print count+0}')"
    if [ "$ready_count" -gt 0 ]; then
      log "Ready nodes: ${ready_count}"
      return 0
    fi
    now="$(date +%s)"
    if [ $((now - start)) -ge "$timeout_seconds" ]; then
      echo "No Ready nodes after ${timeout_seconds}s. Wait for node groups to become Ready, then re-run." >&2
      return 1
    fi
    sleep 10
  done
}

wait_for_crd() {
  local crd_name="$1"
  local timeout_seconds="${2:-180}"
  log "Waiting for CRD ${crd_name} (timeout: ${timeout_seconds}s)"
  if ! kubectl wait --for=condition=Established "crd/${crd_name}" --timeout="${timeout_seconds}s" >/dev/null 2>&1; then
    echo "CRD ${crd_name} not established after ${timeout_seconds}s" >&2
    return 1
  fi
  kubectl api-resources --api-group=external-secrets.io >/dev/null 2>&1 || true
  return 0
}

sed_escape() {
  printf '%s' "$1" | sed -e 's/[\\&|]/\\\\&/g'
}

apply_template() {
  local template="$1"
  shift
  local tmp
  tmp="$(mktemp)"
  cp "$template" "$tmp"

  local pair key value escaped
  for pair in "$@"; do
    key="${pair%%=*}"
    value="${pair#*=}"
    escaped="$(sed_escape "$value")"
    sed -i "s|__${key}__|${escaped}|g" "$tmp"
  done

  kubectl apply -f "$tmp"
  rm -f "$tmp"
}

load_ssm_env_param() {
  local name="$1"
  local region="$2"
  local decrypt_flag="${3:-true}"
  local decrypt_arg=""
  local env_blob

  if [ "$decrypt_flag" = "true" ]; then
    decrypt_arg="--with-decryption"
  fi

  env_blob="$(aws ssm get-parameter \
    --region "$region" \
    --name "$name" \
    $decrypt_arg \
    --query 'Parameter.Value' \
    --output text)"

  if [ -z "$env_blob" ] || [ "$env_blob" = "None" ]; then
    echo "No parameter value found for $name" >&2
    exit 1
  fi

  while IFS= read -r line; do
    line="${line%$'\r'}"
    [ -z "$line" ] && continue
    case "$line" in
      \#*) continue ;;
    esac
    if [[ "$line" == export\ * ]]; then
      line="${line#export }"
    fi
    if [[ "$line" == *"="* ]]; then
      export "${line%%=*}"="${line#*=}"
    fi
  done <<< "$env_blob"
}

# --------------------------------------------------------
# Config loading (SSM + optional local overrides)
# --------------------------------------------------------
require_cmd aws

if [ -n "$CONFIG_FILE" ] && [ ! -f "$CONFIG_FILE" ]; then
  echo "Config file not found: $CONFIG_FILE" >&2
  exit 1
fi

CONFIG_SSM_PARAMETER="${CONFIG_SSM_PARAMETER:-PLATFORM_ENV}"
CONFIG_SSM_REGION="${CONFIG_SSM_REGION:-${AWS_REGION:-${AWS_DEFAULT_REGION:-ap-northeast-2}}}"
CONFIG_SSM_WITH_DECRYPTION="${CONFIG_SSM_WITH_DECRYPTION:-true}"

if [ -n "$CONFIG_SSM_PARAMETER" ]; then
  if [ -z "$CONFIG_SSM_REGION" ]; then
    echo "CONFIG_SSM_REGION (or AWS_REGION/AWS_DEFAULT_REGION) is required to read SSM" >&2
    exit 1
  fi
  log "Loading configuration from SSM parameter: $CONFIG_SSM_PARAMETER"
  load_ssm_env_param "$CONFIG_SSM_PARAMETER" "$CONFIG_SSM_REGION" "$CONFIG_SSM_WITH_DECRYPTION"
fi

if [ -n "$CONFIG_FILE" ]; then
  log "Loading overrides from file: $CONFIG_FILE"
  # shellcheck disable=SC1090
  set -a
  source "$CONFIG_FILE"
  set +a
fi

if [ -z "$CONFIG_SSM_PARAMETER" ] && [ -z "$CONFIG_FILE" ]; then
  echo "Set CONFIG_SSM_PARAMETER or pass a config file as the first argument." >&2
  exit 1
fi

# --------------------------------------------------------
# Required tools and defaults
# --------------------------------------------------------
require_cmd kubectl
require_cmd helm

: "${AWS_REGION:=ap-northeast-2}"
: "${AWS_DEFAULT_REGION:=$AWS_REGION}"

require_var AWS_REGION
require_var CLUSTER_NAME
require_var KARPENTER_QUEUE_NAME
require_var DB_USERNAME_PARAM
require_var DB_PASSWORD_SECRET_ID

: "${AWS_PROFILE:=}"
: "${EXTERNAL_SECRETS_NAMESPACE:=external-secrets}"
: "${EXTERNAL_SECRETS_SERVICE_ACCOUNT:=external-secrets}"
: "${EXTERNAL_SECRETS_STORE_SM_NAME:=aws-secretsmanager}"
: "${EXTERNAL_SECRETS_STORE_SSM_NAME:=aws-parameterstore}"
: "${EXTERNAL_SECRETS_CHART_VERSION:=}"
: "${EXTERNAL_DNS_ENABLED:=true}"
: "${EXTERNAL_DNS_NAMESPACE:=kube-system}"
: "${EXTERNAL_DNS_SERVICE_ACCOUNT:=external-dns}"
: "${EXTERNAL_DNS_CHART_VERSION:=}"
: "${ARGOCD_NAMESPACE:=argocd}"
: "${ARGOCD_CHART_VERSION:=}"
: "${ARGOCD_VALUES_FILE:=}"
: "${ARGOCD_VALUES_TEMPLATE:=${CONFIG_DIR}/argocd-values.yaml}"
: "${ARGOCD_ALLOWED_CIDRS:=}"
: "${ARGOCD_ACM_CERT_ARN:=}"
: "${ARGOCD_LB_SCHEME:=internet-facing}"
: "${KARPENTER_NAMESPACE:=karpenter}"
: "${KARPENTER_VERSION:=}"
: "${KARPENTER_DEFAULT_INSTANCE_PROFILE:=}"
: "${KARPENTER_APPLY_NODEPOOL:=false}"
: "${AWS_LB_CONTROLLER_ROLE_NAME:=}"
: "${AWS_LB_CONTROLLER_ROLE_ARN:=}"
: "${KARPENTER_IAM_ROLE_NAME:=}"
: "${KARPENTER_IAM_ROLE_ARN:=}"
: "${EXTERNAL_SECRETS_ROLE_NAME:=}"
: "${EXTERNAL_SECRETS_ROLE_ARN:=}"
: "${EXTERNAL_DNS_ROLE_NAME:=}"
: "${EXTERNAL_DNS_ROLE_ARN:=}"
: "${KARPENTER_NODE_ROLE_NAME:=}"
: "${KARPENTER_NODE_ROLE_ARN:=}"
: "${KARPENTER_AMI_FAMILY:=AL2023}"
: "${APP_NAMESPACE:=petclinic}"
: "${DB_SECRET_NAME:=petclinic-db}"
: "${DB_PASSWORD_SECRET_PROPERTY:=password}"
: "${KUBECONFIG_USERS:=root,runner,ubuntu}"
: "${AWS_LB_VALUES_FILE:=${CONFIG_DIR}/aws-load-balancer-controller.yaml}"
: "${EXTERNAL_SECRETS_VALUES_FILE:=${CONFIG_DIR}/external-secrets.yaml}"
: "${EXTERNAL_DNS_VALUES_FILE:=${CONFIG_DIR}/external-dns.yaml}"
: "${KARPENTER_VALUES_FILE:=${CONFIG_DIR}/karpenter.yaml}"
: "${CLUSTER_SECRET_STORES_TEMPLATE:=${CONFIG_DIR}/cluster-secret-stores.yaml}"
: "${DB_EXTERNAL_SECRET_TEMPLATE:=${CONFIG_DIR}/db-external-secret.yaml}"
: "${KARPENTER_NODEPOOL_TEMPLATE:=${CONFIG_DIR}/karpenter-nodepool.yaml}"
: "${EXTERNAL_DNS_DOMAIN_FILTER:=}"
: "${EXTERNAL_DNS_INGRESS_CLASS:=alb}"
: "${EXTERNAL_DNS_ANNOTATION_FILTER:=external-dns.alpha.kubernetes.io/hostname}"
: "${EXTERNAL_DNS_TXT_OWNER_ID:=external-dns}"

require_any AWS_LB_CONTROLLER_ROLE_ARN AWS_LB_CONTROLLER_ROLE_NAME
require_any KARPENTER_IAM_ROLE_ARN KARPENTER_IAM_ROLE_NAME
require_any EXTERNAL_SECRETS_ROLE_ARN EXTERNAL_SECRETS_ROLE_NAME
if [ "$EXTERNAL_DNS_ENABLED" = "true" ]; then
  require_any EXTERNAL_DNS_ROLE_ARN EXTERNAL_DNS_ROLE_NAME
fi

if [ -n "$AWS_PROFILE" ]; then
  export AWS_PROFILE
fi

export AWS_REGION
export AWS_DEFAULT_REGION

log_aws_identity

ensure_file "$AWS_LB_VALUES_FILE"
ensure_file "$EXTERNAL_SECRETS_VALUES_FILE"
ensure_file "$KARPENTER_VALUES_FILE"
ensure_file "$CLUSTER_SECRET_STORES_TEMPLATE"
ensure_file "$DB_EXTERNAL_SECRET_TEMPLATE"
if [ -n "$ARGOCD_VALUES_FILE" ]; then
  ensure_file "$ARGOCD_VALUES_FILE"
else
  ensure_file "$ARGOCD_VALUES_TEMPLATE"
fi
if [ "$EXTERNAL_DNS_ENABLED" = "true" ]; then
  ensure_file "$EXTERNAL_DNS_VALUES_FILE"
fi

# --------------------------------------------------------
# Resolve IAM role ARNs from names (names are stable in SSM)
# --------------------------------------------------------
if [ -z "$AWS_LB_CONTROLLER_ROLE_ARN" ]; then
  AWS_LB_CONTROLLER_ROLE_ARN="$(resolve_role_arn "$AWS_LB_CONTROLLER_ROLE_NAME")"
fi

if [ -z "$KARPENTER_IAM_ROLE_ARN" ]; then
  KARPENTER_IAM_ROLE_ARN="$(resolve_role_arn "$KARPENTER_IAM_ROLE_NAME")"
fi

if [ -z "$EXTERNAL_SECRETS_ROLE_ARN" ]; then
  EXTERNAL_SECRETS_ROLE_ARN="$(resolve_role_arn "$EXTERNAL_SECRETS_ROLE_NAME")"
fi

if [ "$EXTERNAL_DNS_ENABLED" = "true" ] && [ -z "$EXTERNAL_DNS_ROLE_ARN" ]; then
  EXTERNAL_DNS_ROLE_ARN="$(resolve_role_arn "$EXTERNAL_DNS_ROLE_NAME")"
fi

if [ -z "${AWS_LB_CONTROLLER_REGION:-}" ]; then
  AWS_LB_CONTROLLER_REGION="$AWS_REGION"
fi

KARPENTER_ROLE_NAME="${KARPENTER_IAM_ROLE_NAME:-$(role_name_from_arn "$KARPENTER_IAM_ROLE_ARN")}"
KARPENTER_USE_IRSA=true
if ! role_uses_web_identity "$KARPENTER_ROLE_NAME"; then
  KARPENTER_USE_IRSA=false
  log "Karpenter role uses pod identity; skipping IRSA annotation."
fi

if [ -z "${AWS_LB_CONTROLLER_VPC_ID:-}" ]; then
  AWS_LB_CONTROLLER_VPC_ID="$(aws eks describe-cluster \
    --region "$AWS_REGION" \
    --name "$CLUSTER_NAME" \
    --query 'cluster.resourcesVpcConfig.vpcId' \
    --output text)"
fi

if [ -z "${AWS_LB_CONTROLLER_VPC_ID:-}" ] || [ "$AWS_LB_CONTROLLER_VPC_ID" = "None" ]; then
  echo "Unable to resolve AWS_LB_CONTROLLER_VPC_ID from EKS cluster; set it explicitly in PLATFORM_ENV." >&2
  exit 1
fi

if [ "$KARPENTER_APPLY_NODEPOOL" = "true" ]; then
  if [ -z "$KARPENTER_NODE_ROLE_NAME" ]; then
    if [ -n "$KARPENTER_NODE_ROLE_ARN" ]; then
      KARPENTER_NODE_ROLE_NAME="$(role_name_from_arn "$KARPENTER_NODE_ROLE_ARN")"
    else
      echo "Set KARPENTER_NODE_ROLE_NAME (or KARPENTER_NODE_ROLE_ARN) to apply NodePool" >&2
      exit 1
    fi
  fi
fi

# --------------------------------------------------------
# Ensure kubeconfig + cluster reachability (private endpoint)
# --------------------------------------------------------
log "Ensuring kubeconfig for cluster access"
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" >/dev/null

if [ -n "$KUBECONFIG_USERS" ]; then
  current_user="$(id -un)"
  IFS=',' read -r -a kube_users <<< "$KUBECONFIG_USERS"
  for kube_user in "${kube_users[@]}"; do
    kube_user="$(printf '%s' "$kube_user" | xargs)"
    [ -z "$kube_user" ] && continue
    if ! id "$kube_user" >/dev/null 2>&1; then
      log "Skipping kubeconfig for missing user: ${kube_user}"
      continue
    fi
    if [ "$kube_user" = "$current_user" ]; then
      log "Configuring kubeconfig for current user: ${kube_user}"
      aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" >/dev/null
      continue
    fi
    if ! sudo -n true >/dev/null 2>&1; then
      log "Skipping kubeconfig for ${kube_user} (sudo requires password)."
      continue
    fi
    kube_home="$(getent passwd "$kube_user" | awk -F: '{print $6}')"
    if [ -z "$kube_home" ]; then
      kube_home="/home/$kube_user"
    fi
    log "Configuring kubeconfig for ${kube_user}"
    sudo -n -u "$kube_user" env HOME="$kube_home" \
      aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" >/dev/null
  done
fi

log "Validating EKS API reachability"
if ! kubectl get namespaces >/dev/null 2>&1; then
  echo "Unable to reach the EKS API. Run this script from inside the VPC (e.g., management EC2) or provide network access to the private endpoint." >&2
  exit 1
fi

if ! wait_for_nodes_ready 600; then
  exit 1
fi

# --------------------------------------------------------
# Helm repos
# --------------------------------------------------------
log "Adding Helm repositories"
helm repo add eks https://aws.github.io/eks-charts >/dev/null
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo add external-secrets https://charts.external-secrets.io >/dev/null
helm repo add external-dns https://kubernetes-sigs.github.io/external-dns/ >/dev/null
helm repo update >/dev/null

# --------------------------------------------------------
# AWS Load Balancer Controller
# --------------------------------------------------------
log "Installing AWS Load Balancer Controller"

alb_args=(
  --values "$AWS_LB_VALUES_FILE"
  --set "clusterName=${CLUSTER_NAME}"
  --set "serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn=${AWS_LB_CONTROLLER_ROLE_ARN}"
  --wait
  --timeout 5m
)

if [ -n "${AWS_LB_CONTROLLER_VPC_ID:-}" ]; then
  alb_args+=(--set "vpcId=${AWS_LB_CONTROLLER_VPC_ID}")
fi

if [ -n "${AWS_LB_CONTROLLER_REGION:-}" ]; then
  alb_args+=(--set "region=${AWS_LB_CONTROLLER_REGION}")
fi

if [ -n "${AWS_LB_CONTROLLER_CHART_VERSION:-}" ]; then
  alb_args+=(--version "${AWS_LB_CONTROLLER_CHART_VERSION}")
fi

run_helm "AWS Load Balancer Controller" \
  helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system "${alb_args[@]}"

# --------------------------------------------------------
# ExternalDNS
# --------------------------------------------------------
if [ "$EXTERNAL_DNS_ENABLED" = "true" ]; then
  log "Installing ExternalDNS"

  external_dns_args=(
    --values "$EXTERNAL_DNS_VALUES_FILE"
    --set "serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn=${EXTERNAL_DNS_ROLE_ARN}"
    --set "serviceAccount.name=${EXTERNAL_DNS_SERVICE_ACCOUNT}"
    --set "serviceAccount.create=true"
    --set-string "annotationFilter=${EXTERNAL_DNS_ANNOTATION_FILTER}"
    --set "txtOwnerId=${EXTERNAL_DNS_TXT_OWNER_ID}"
    --set "env[0].name=AWS_REGION"
    --set "env[0].value=${AWS_REGION}"
    --set "extraArgs[0]=--ingress-class=${EXTERNAL_DNS_INGRESS_CLASS}"
    --wait
    --timeout 5m
  )

  if [ -n "$EXTERNAL_DNS_DOMAIN_FILTER" ]; then
    external_dns_args+=(--set "domainFilters[0]=${EXTERNAL_DNS_DOMAIN_FILTER}")
  fi

  if [ -n "$EXTERNAL_DNS_CHART_VERSION" ]; then
    external_dns_args+=(--version "$EXTERNAL_DNS_CHART_VERSION")
  fi

  run_helm "ExternalDNS" \
    helm upgrade --install external-dns external-dns/external-dns \
    -n "$EXTERNAL_DNS_NAMESPACE" --create-namespace "${external_dns_args[@]}"
else
  log "Skipping ExternalDNS (EXTERNAL_DNS_ENABLED=false)"
fi

# --------------------------------------------------------
# External Secrets Operator
# --------------------------------------------------------
log "Installing External Secrets"

eso_args=(
  --values "$EXTERNAL_SECRETS_VALUES_FILE"
  --set "serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn=${EXTERNAL_SECRETS_ROLE_ARN}"
  --wait
  --timeout 5m
)
if [ -n "$EXTERNAL_SECRETS_CHART_VERSION" ]; then
  eso_args+=(--version "$EXTERNAL_SECRETS_CHART_VERSION")
fi

run_helm "External Secrets" \
  helm upgrade --install external-secrets external-secrets/external-secrets \
  -n "$EXTERNAL_SECRETS_NAMESPACE" --create-namespace "${eso_args[@]}"

if ! wait_for_crd "clustersecretstores.external-secrets.io" 180; then
  exit 1
fi
if ! wait_for_crd "externalsecrets.external-secrets.io" 180; then
  exit 1
fi

log "Configuring ClusterSecretStores"
apply_template "$CLUSTER_SECRET_STORES_TEMPLATE" \
  AWS_REGION="$AWS_REGION" \
  EXTERNAL_SECRETS_NAMESPACE="$EXTERNAL_SECRETS_NAMESPACE" \
  EXTERNAL_SECRETS_SERVICE_ACCOUNT="$EXTERNAL_SECRETS_SERVICE_ACCOUNT" \
  EXTERNAL_SECRETS_STORE_SM_NAME="$EXTERNAL_SECRETS_STORE_SM_NAME" \
  EXTERNAL_SECRETS_STORE_SSM_NAME="$EXTERNAL_SECRETS_STORE_SSM_NAME"

log "Creating ExternalSecret for database credentials"
kubectl create namespace "$APP_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - >/dev/null

password_property_line=""
if [ -n "$DB_PASSWORD_SECRET_PROPERTY" ]; then
  password_property_line="property: \"${DB_PASSWORD_SECRET_PROPERTY}\""
fi

apply_template "$DB_EXTERNAL_SECRET_TEMPLATE" \
  APP_NAMESPACE="$APP_NAMESPACE" \
  DB_SECRET_NAME="$DB_SECRET_NAME" \
  DB_USERNAME_PARAM="$DB_USERNAME_PARAM" \
  DB_PASSWORD_SECRET_ID="$DB_PASSWORD_SECRET_ID" \
  DB_PASSWORD_SECRET_PROPERTY_LINE="$password_property_line" \
  EXTERNAL_SECRETS_STORE_SM_NAME="$EXTERNAL_SECRETS_STORE_SM_NAME" \
  EXTERNAL_SECRETS_STORE_SSM_NAME="$EXTERNAL_SECRETS_STORE_SSM_NAME"

# --------------------------------------------------------
# Argo CD
# --------------------------------------------------------
log "Installing Argo CD"
argo_args=()
rendered_values=""
if [ -n "$ARGOCD_CHART_VERSION" ]; then
  argo_args+=(--version "$ARGOCD_CHART_VERSION")
fi

if [ -n "$ARGOCD_VALUES_FILE" ]; then
  argo_args+=(--values "$ARGOCD_VALUES_FILE")
else
  argocd_listen_ports='[{"HTTP":80}]'
  argocd_certificate_annotation=""
  argocd_ssl_redirect_annotation=""
  argocd_inbound_cidrs_annotation=""

  if [ -n "$ARGOCD_ACM_CERT_ARN" ]; then
    argocd_listen_ports='[{"HTTP":80},{"HTTPS":443}]'
    argocd_certificate_annotation="alb.ingress.kubernetes.io/certificate-arn: ${ARGOCD_ACM_CERT_ARN}"
    argocd_ssl_redirect_annotation="alb.ingress.kubernetes.io/ssl-redirect: '443'"
  fi

  if [ -n "$ARGOCD_ALLOWED_CIDRS" ]; then
    argocd_inbound_cidrs_annotation="alb.ingress.kubernetes.io/inbound-cidrs: ${ARGOCD_ALLOWED_CIDRS}"
  fi

  rendered_values="$(render_template "$ARGOCD_VALUES_TEMPLATE" \
    ARGOCD_LB_SCHEME="$ARGOCD_LB_SCHEME" \
    ARGOCD_LISTEN_PORTS="$argocd_listen_ports" \
    ARGOCD_CERTIFICATE_ANNOTATION="$argocd_certificate_annotation" \
    ARGOCD_SSL_REDIRECT_ANNOTATION="$argocd_ssl_redirect_annotation" \
    ARGOCD_INBOUND_CIDRS_ANNOTATION="$argocd_inbound_cidrs_annotation")"
  argo_args+=(--values "$rendered_values")
fi

argo_args+=(--wait --timeout 10m)
run_helm "Argo CD" \
  helm upgrade --install argocd argo/argo-cd \
  -n "$ARGOCD_NAMESPACE" --create-namespace "${argo_args[@]}"

if [ -n "$rendered_values" ]; then
  rm -f "$rendered_values"
fi

# --------------------------------------------------------
# Karpenter
# --------------------------------------------------------
log "Installing Karpenter"
karpenter_args=(
  --values "$KARPENTER_VALUES_FILE"
  --set "settings.clusterName=${CLUSTER_NAME}"
  --set "settings.interruptionQueue=${KARPENTER_QUEUE_NAME}"
  --wait
  --timeout 10m
)
if [ "$KARPENTER_USE_IRSA" = "true" ]; then
  karpenter_args+=(--set "serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn=${KARPENTER_IAM_ROLE_ARN}")
fi

if [ -n "$KARPENTER_DEFAULT_INSTANCE_PROFILE" ]; then
  karpenter_args+=(--set "settings.aws.defaultInstanceProfile=${KARPENTER_DEFAULT_INSTANCE_PROFILE}")
fi

if [ -n "$KARPENTER_VERSION" ]; then
  karpenter_args+=(--version "$KARPENTER_VERSION")
fi

run_helm "Karpenter" \
  helm upgrade --install karpenter oci://public.ecr.aws/karpenter/karpenter \
  -n "$KARPENTER_NAMESPACE" --create-namespace "${karpenter_args[@]}"

if [ "$KARPENTER_APPLY_NODEPOOL" = "true" ]; then
  log "Applying default Karpenter NodeClass/NodePool"

  ensure_file "$KARPENTER_NODEPOOL_TEMPLATE"
  apply_template "$KARPENTER_NODEPOOL_TEMPLATE" \
    CLUSTER_NAME="$CLUSTER_NAME" \
    KARPENTER_NODE_ROLE_NAME="$KARPENTER_NODE_ROLE_NAME" \
    KARPENTER_AMI_FAMILY="$KARPENTER_AMI_FAMILY"
fi

log "Done"

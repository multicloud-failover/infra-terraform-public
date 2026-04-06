#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${SCRIPT_DIR}/config"
CONFIG_FILE="${1:-}"
TMP_DIR="${TMP_DIR:-$(mktemp -d)}"
trap 'rm -rf "$TMP_DIR"' EXIT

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

ensure_file() {
  local path="$1"
  if [ ! -f "$path" ]; then
    echo "Missing file: $path" >&2
    exit 1
  fi
}

sed_escape() {
  printf '%s' "$1" | sed -e 's/[\\&|]/\\\\&/g'
}

render_template() {
  local template="$1"
  shift
  local tmp
  tmp="$(mktemp -p "$TMP_DIR")"
  cp "$template" "$tmp"

  local pair key value escaped
  for pair in "$@"; do
    key="${pair%%=*}"
    value="${pair#*=}"
    escaped="$(sed_escape "$value")"
    sed -i "s|__${key}__|${escaped}|g" "$tmp"
  done

  printf '%s' "$tmp"
}

delete_template() {
  local template="$1"
  shift
  local rendered
  rendered="$(render_template "$template" "$@")"
  kubectl delete -f "$rendered" --ignore-not-found
  rm -f "$rendered"
}

helm_release_exists() {
  local name="$1"
  local namespace="$2"
  helm status "$name" -n "$namespace" >/dev/null 2>&1
}

helm_uninstall_if_present() {
  local name="$1"
  local namespace="$2"
  if helm_release_exists "$name" "$namespace"; then
    log "Uninstalling Helm release: ${name} (${namespace})"
    helm uninstall "$name" -n "$namespace"
  else
    log "Skipping Helm release ${name} (not installed in ${namespace})"
  fi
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
: "${EXTERNAL_DNS_ENABLED:=true}"
: "${EXTERNAL_DNS_NAMESPACE:=kube-system}"
: "${EXTERNAL_SECRETS_NAMESPACE:=external-secrets}"
: "${EXTERNAL_SECRETS_SERVICE_ACCOUNT:=external-secrets}"
: "${EXTERNAL_SECRETS_STORE_SM_NAME:=aws-secretsmanager}"
: "${EXTERNAL_SECRETS_STORE_SSM_NAME:=aws-parameterstore}"
: "${ARGOCD_NAMESPACE:=argocd}"
: "${KARPENTER_NAMESPACE:=karpenter}"
: "${KARPENTER_APPLY_NODEPOOL:=false}"
: "${APP_NAMESPACE:=petclinic}"
: "${DB_SECRET_NAME:=petclinic-db}"
: "${DB_PASSWORD_SECRET_PROPERTY:=password}"
: "${KUBECONFIG_USERS:=root,runner,ubuntu}"
: "${AWS_LB_VALUES_FILE:=${CONFIG_DIR}/aws-load-balancer-controller.yaml}"
: "${EXTERNAL_SECRETS_VALUES_FILE:=${CONFIG_DIR}/external-secrets.yaml}"
: "${KARPENTER_VALUES_FILE:=${CONFIG_DIR}/karpenter.yaml}"
: "${CLUSTER_SECRET_STORES_TEMPLATE:=${CONFIG_DIR}/cluster-secret-stores.yaml}"
: "${DB_EXTERNAL_SECRET_TEMPLATE:=${CONFIG_DIR}/db-external-secret.yaml}"
: "${KARPENTER_NODEPOOL_TEMPLATE:=${CONFIG_DIR}/karpenter-nodepool.yaml}"

require_var AWS_REGION
require_var CLUSTER_NAME

ensure_file "$CLUSTER_SECRET_STORES_TEMPLATE"
ensure_file "$DB_EXTERNAL_SECRET_TEMPLATE"
ensure_file "$KARPENTER_NODEPOOL_TEMPLATE"

export AWS_REGION
export AWS_DEFAULT_REGION

# --------------------------------------------------------
# Ensure kubeconfig + cluster reachability (private endpoint)
# --------------------------------------------------------
log "Ensuring kubeconfig for cluster access"
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME" >/dev/null

log "Validating EKS API reachability"
if ! kubectl get namespaces >/dev/null 2>&1; then
  echo "Unable to reach the EKS API. Run this script from inside the VPC (e.g., management EC2) or provide network access to the private endpoint." >&2
  exit 1
fi

# --------------------------------------------------------
# Argo CD (removes ALB ingress)
# --------------------------------------------------------
helm_uninstall_if_present "argocd" "$ARGOCD_NAMESPACE"

# --------------------------------------------------------
# ExternalDNS
# --------------------------------------------------------
if [ "$EXTERNAL_DNS_ENABLED" = "true" ]; then
  helm_uninstall_if_present "external-dns" "$EXTERNAL_DNS_NAMESPACE"
fi

# --------------------------------------------------------
# AWS Load Balancer Controller (uninstall after Argo CD)
# --------------------------------------------------------
helm_uninstall_if_present "aws-load-balancer-controller" "kube-system"

# --------------------------------------------------------
# External Secrets cleanup
# --------------------------------------------------------
if [ -n "${DB_USERNAME_PARAM:-}" ] && [ -n "${DB_PASSWORD_SECRET_ID:-}" ]; then
  log "Deleting DB ExternalSecret"
  password_property_line=""
  if [ -n "$DB_PASSWORD_SECRET_PROPERTY" ]; then
    password_property_line="property: \"${DB_PASSWORD_SECRET_PROPERTY}\""
  fi
  delete_template "$DB_EXTERNAL_SECRET_TEMPLATE" \
    APP_NAMESPACE="$APP_NAMESPACE" \
    DB_SECRET_NAME="$DB_SECRET_NAME" \
    DB_USERNAME_PARAM="$DB_USERNAME_PARAM" \
    DB_PASSWORD_SECRET_ID="$DB_PASSWORD_SECRET_ID" \
    DB_PASSWORD_SECRET_PROPERTY_LINE="$password_property_line" \
    EXTERNAL_SECRETS_STORE_SM_NAME="$EXTERNAL_SECRETS_STORE_SM_NAME" \
    EXTERNAL_SECRETS_STORE_SSM_NAME="$EXTERNAL_SECRETS_STORE_SSM_NAME"
else
  log "Skipping DB ExternalSecret (set DB_USERNAME_PARAM + DB_PASSWORD_SECRET_ID to enable)"
fi

log "Deleting ClusterSecretStores"
delete_template "$CLUSTER_SECRET_STORES_TEMPLATE" \
  AWS_REGION="$AWS_REGION" \
  EXTERNAL_SECRETS_NAMESPACE="$EXTERNAL_SECRETS_NAMESPACE" \
  EXTERNAL_SECRETS_SERVICE_ACCOUNT="$EXTERNAL_SECRETS_SERVICE_ACCOUNT" \
  EXTERNAL_SECRETS_STORE_SM_NAME="$EXTERNAL_SECRETS_STORE_SM_NAME" \
  EXTERNAL_SECRETS_STORE_SSM_NAME="$EXTERNAL_SECRETS_STORE_SSM_NAME"

helm_uninstall_if_present "external-secrets" "$EXTERNAL_SECRETS_NAMESPACE"

# --------------------------------------------------------
# Karpenter cleanup
# --------------------------------------------------------
if [ "$KARPENTER_APPLY_NODEPOOL" = "true" ]; then
  if [ -n "${KARPENTER_NODE_ROLE_NAME:-}" ]; then
    log "Deleting Karpenter NodeClass/NodePool"
    delete_template "$KARPENTER_NODEPOOL_TEMPLATE" \
      CLUSTER_NAME="$CLUSTER_NAME" \
      KARPENTER_NODE_ROLE_NAME="$KARPENTER_NODE_ROLE_NAME" \
      KARPENTER_AMI_FAMILY="${KARPENTER_AMI_FAMILY:-AL2}"
  else
    log "Skipping Karpenter NodePool delete (KARPENTER_NODE_ROLE_NAME not set)"
  fi
fi

helm_uninstall_if_present "karpenter" "$KARPENTER_NAMESPACE"

log "Done"

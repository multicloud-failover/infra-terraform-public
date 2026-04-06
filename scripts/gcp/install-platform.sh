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

run_helm() {
  local label="$1"
  shift
  local tmp
  tmp="$(mktemp -p "$TMP_DIR")"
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
      echo "No Ready nodes after ${timeout_seconds}s. Wait for node pools to become Ready, then re-run." >&2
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

wait_for_api_resource_name() {
  local resource="$1"
  local group="$2"
  local timeout_seconds="${3:-120}"
  local start now
  start="$(date +%s)"
  log "Waiting for API resource ${resource}.${group} (timeout: ${timeout_seconds}s)"
  while true; do
    if kubectl api-resources --api-group="$group" -o name 2>/dev/null | grep -qx "${resource}.${group}"; then
      return 0
    fi
    now="$(date +%s)"
    if [ $((now - start)) -ge "$timeout_seconds" ]; then
      echo "API resource ${resource}.${group} not discoverable after ${timeout_seconds}s" >&2
      return 1
    fi
    sleep 5
  done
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

apply_template() {
  local template="$1"
  shift
  local rendered
  rendered="$(render_template "$template" "$@")"
  kubectl apply -f "$rendered"
  rm -f "$rendered"
}

load_secret_env() {
  local secret="$1"
  local project="$2"
  local version="${3:-latest}"
  local env_blob

  env_blob="$(gcloud secrets versions access "$version" \
    --secret "$secret" \
    --project "$project")"

  if [ -z "$env_blob" ] || [ "$env_blob" = "None" ]; then
    echo "No secret payload found for $secret (project: $project)" >&2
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

load_param_env() {
  local parameter="$1"
  local location="$2"
  local version="${3:-latest}"
  local project="${4:-}"
  local payload
  local resp data_b64 data_txt
  local project_arg=()

  if [ -n "$project" ]; then
    project_arg=(--project "$project")
  fi

  resp="$(gcloud beta parametermanager parameters versions render "$version" \
    --parameter "$parameter" \
    --location "$location" \
    "${project_arg[@]}" \
    --format="json" 2>/dev/null || true)"

  data_b64="$(jq -r '.payload.data // empty' <<< "$resp")"
  data_txt="$(jq -r '.payload.text // empty' <<< "$resp")"

  if [ -n "$data_b64" ]; then
    payload="$(printf '%s' "$data_b64" | base64 -d)"
  else
    payload="$data_txt"
  fi

  if [ -z "$payload" ] || [ "$payload" = "None" ]; then
    echo "No parameter payload found for $parameter (location: $location)" >&2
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
  done <<< "$payload"
}

# --------------------------------------------------------
# Config loading (Parameter Manager, Secret Manager, local overrides)
# --------------------------------------------------------
require_cmd gcloud

if [ -n "$CONFIG_FILE" ] && [ ! -f "$CONFIG_FILE" ]; then
  echo "Config file not found: $CONFIG_FILE" >&2
  exit 1
fi

CONFIG_PM_PARAMETER="${CONFIG_PM_PARAMETER:-platform-env}"
CONFIG_PM_VERSION="${CONFIG_PM_VERSION:-v5}"
CONFIG_PM_LOCATION="${CONFIG_PM_LOCATION:-asia-northeast1}"
CONFIG_PM_PROJECT_ID="${CONFIG_PM_PROJECT_ID:-${GCP_PROJECT_ID:-}}"

if [ -n "$CONFIG_PM_PARAMETER" ]; then
  resolved_project="$(gcloud config get-value project 2>/dev/null || true)"
  if [ -z "$resolved_project" ] || [ "$resolved_project" = "unset" ]; then
    resolved_project="$CONFIG_PM_PROJECT_ID"
  fi
  if [[ "$resolved_project" =~ ^[0-9]+$ ]]; then
    resolved_project="$(gcloud projects describe "$resolved_project" --format='value(projectId)' 2>/dev/null || true)"
  fi
  CONFIG_PM_PROJECT_ID="$resolved_project"
  if [ -z "$CONFIG_PM_PROJECT_ID" ] || [ "$CONFIG_PM_PROJECT_ID" = "unset" ]; then
    echo "CONFIG_PM_PROJECT_ID (or GCP_PROJECT_ID) is required to read Parameter Manager" >&2
    exit 1
  fi
  if [ "$CONFIG_PM_LOCATION" != "global" ]; then
    gcloud --quiet config set api_endpoint_overrides/parametermanager \
      "https://parametermanager.${CONFIG_PM_LOCATION}.rep.googleapis.com/"
  else
    gcloud --quiet config unset api_endpoint_overrides/parametermanager || true
  fi
  log "Parameter Manager project: ${CONFIG_PM_PROJECT_ID}"
  log "Loading configuration from Parameter Manager: ${CONFIG_PM_PARAMETER}"
  load_param_env "$CONFIG_PM_PARAMETER" "$CONFIG_PM_LOCATION" "$CONFIG_PM_VERSION" "$CONFIG_PM_PROJECT_ID"
fi

CONFIG_SM_SECRET="${CONFIG_SM_SECRET:-}"
CONFIG_SM_VERSION="${CONFIG_SM_VERSION:-latest}"
CONFIG_SM_PROJECT_ID="${CONFIG_SM_PROJECT_ID:-${GCP_PROJECT_ID:-}}"

if [ -n "$CONFIG_SM_SECRET" ]; then
  if [ -z "$CONFIG_SM_PROJECT_ID" ]; then
    CONFIG_SM_PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"
  fi
  if [ -z "$CONFIG_SM_PROJECT_ID" ] || [ "$CONFIG_SM_PROJECT_ID" = "unset" ]; then
    echo "CONFIG_SM_PROJECT_ID (or GCP_PROJECT_ID) is required to read Secret Manager" >&2
    exit 1
  fi
  log "Loading configuration from Secret Manager: ${CONFIG_SM_SECRET}"
  load_secret_env "$CONFIG_SM_SECRET" "$CONFIG_SM_PROJECT_ID" "$CONFIG_SM_VERSION"
fi

if [ -n "$CONFIG_FILE" ]; then
  log "Loading overrides from file: $CONFIG_FILE"
  # shellcheck disable=SC1090
  set -a
  source "$CONFIG_FILE"
  set +a
fi

# --------------------------------------------------------
# Required tools and defaults
# --------------------------------------------------------
require_cmd kubectl
require_cmd helm

if [ -z "${GCP_PROJECT_ID:-}" ]; then
  GCP_PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"
  if [ "$GCP_PROJECT_ID" = "unset" ]; then
    GCP_PROJECT_ID=""
  fi
fi

: "${GCP_REGION:=}"
: "${CLUSTER_NAME:=}"
: "${GCP_WORKLOAD_SA_EMAIL:=}"
: "${EXTERNAL_SECRETS_NAMESPACE:=external-secrets}"
: "${EXTERNAL_SECRETS_SERVICE_ACCOUNT:=external-secrets}"
: "${EXTERNAL_SECRETS_STORE_GCP_NAME:=gcp-secretmanager}"
: "${EXTERNAL_SECRETS_CHART_VERSION:=}"
: "${EXTERNAL_SECRETS_VALUES_FILE:=${CONFIG_DIR}/external-secrets.yaml}"
: "${GCP_CLUSTER_SECRET_STORE_TEMPLATE:=${CONFIG_DIR}/gcp-cluster-secret-store.yaml}"
: "${GCP_DB_EXTERNAL_SECRET_TEMPLATE:=${CONFIG_DIR}/gcp-db-external-secret.yaml}"
: "${GCP_SECRET_LOCATION:=}"
: "${ARGOCD_NAMESPACE:=argocd}"
: "${ARGOCD_CHART_VERSION:=}"
: "${ARGOCD_VALUES_FILE:=}"
: "${ARGOCD_VALUES_TEMPLATE:=${CONFIG_DIR}/argocd-values-gke.yaml}"
: "${ARGOCD_GATEWAY_TEMPLATE:=${CONFIG_DIR}/argocd-gateway.yaml}"
: "${ARGOCD_BACKEND_POLICY_TEMPLATE:=${CONFIG_DIR}/argocd-backend-policy.yaml}"
: "${ARGOCD_GATEWAY_NAME:=argocd-gateway}"
: "${ARGOCD_ROUTE_NAME:=argocd-route}"
: "${ARGOCD_BACKEND_POLICY_NAME:=argocd-backend-policy}"
: "${ARGOCD_SERVER_SERVICE:=argocd-server}"
: "${ARGOCD_SERVER_PORT:=80}"
: "${ARGOCD_GATEWAY_ADDRESS_NAME:=argocd}"
: "${ARGOCD_HOSTNAME:=gcp-argocd.yourcloudless.site}"
: "${ARGOCD_CERT_MAP_NAME:=petclinic-map}"
: "${ARGOCD_SECURITY_POLICY_NAME:=}"
: "${GATEWAY_CLASS_NAME:=gke-l7-global-external-managed}"
: "${KUBECONFIG_USERS:=root,runner}"
: "${APP_NAMESPACE:=petclinic}"
: "${DB_SECRET_NAME:=petclinic-db}"
: "${DB_CREDENTIALS_SECRET_KEY:=}"
: "${DB_USERNAME_PROPERTY:=username}"
: "${DB_PASSWORD_PROPERTY:=password}"

require_var GCP_PROJECT_ID
require_var GCP_REGION
require_var CLUSTER_NAME

# Normalize whitespace from config payloads (e.g., trailing spaces).
GCP_PROJECT_ID="$(printf '%s' "$GCP_PROJECT_ID" | xargs)"
GCP_REGION="$(printf '%s' "$GCP_REGION" | xargs)"
CLUSTER_NAME="$(printf '%s' "$CLUSTER_NAME" | xargs)"

if [ -z "${GCP_WORKLOAD_SA_EMAIL:-}" ]; then
  GCP_WORKLOAD_SA_EMAIL="external-secrets@${GCP_PROJECT_ID}.iam.gserviceaccount.com"
  export GCP_WORKLOAD_SA_EMAIL
fi

require_var GCP_WORKLOAD_SA_EMAIL

ensure_file "$EXTERNAL_SECRETS_VALUES_FILE"
ensure_file "$GCP_CLUSTER_SECRET_STORE_TEMPLATE"

if [ -n "$ARGOCD_VALUES_FILE" ]; then
  ensure_file "$ARGOCD_VALUES_FILE"
else
  ensure_file "$ARGOCD_VALUES_TEMPLATE"
  ensure_file "$ARGOCD_GATEWAY_TEMPLATE"
fi
if [ -n "$ARGOCD_SECURITY_POLICY_NAME" ]; then
  ensure_file "$ARGOCD_BACKEND_POLICY_TEMPLATE"
fi

if [ -n "$GCP_DB_EXTERNAL_SECRET_TEMPLATE" ] && [ -f "$GCP_DB_EXTERNAL_SECRET_TEMPLATE" ]; then
  :
fi

# --------------------------------------------------------
# Ensure kubeconfig + cluster reachability (private endpoint)
# --------------------------------------------------------
log "Ensuring kubeconfig for cluster access"
mkdir -p "$HOME/.kube"
gcloud container clusters get-credentials "$CLUSTER_NAME" \
  --region "$GCP_REGION" \
  --project "$GCP_PROJECT_ID" \
  --internal-ip >/dev/null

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
      mkdir -p "$HOME/.kube"
      gcloud container clusters get-credentials "$CLUSTER_NAME" \
        --region "$GCP_REGION" \
        --project "$GCP_PROJECT_ID" \
        --internal-ip >/dev/null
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
    sudo -n -u "$kube_user" env HOME="$kube_home" mkdir -p "$kube_home/.kube"
    sudo -n -u "$kube_user" env HOME="$kube_home" \
      gcloud container clusters get-credentials "$CLUSTER_NAME" \
        --region "$GCP_REGION" \
        --project "$GCP_PROJECT_ID" \
        --internal-ip >/dev/null
  done
fi

log "Validating GKE API reachability"
kubectl_error="${TMP_DIR}/kubectl-error.log"
if ! kubectl get namespaces >/dev/null 2>"$kubectl_error"; then
  if grep -qi "gke-gcloud-auth-plugin" "$kubectl_error" \
    || grep -qi "exec plugin" "$kubectl_error" \
    || grep -qi "client.authentication.k8s.io" "$kubectl_error"; then
    echo "kubectl auth plugin failure. Install gke-gcloud-auth-plugin (or set USE_GKE_GCLOUD_AUTH_PLUGIN=True) and re-run." >&2
  else
    cat "$kubectl_error" >&2
    echo "Unable to reach the GKE API. Run this script from inside the VPC (e.g., management VM) or provide network access to the private endpoint." >&2
  fi
  exit 1
fi

if ! wait_for_nodes_ready 600; then
  exit 1
fi

log "Validating Gateway API availability"
if ! kubectl get gatewayclass "$GATEWAY_CLASS_NAME" >/dev/null 2>&1; then
  echo "GatewayClass '$GATEWAY_CLASS_NAME' not found. Enable Gateway API before running this script." >&2
  exit 1
fi

# --------------------------------------------------------
# Helm repos
# --------------------------------------------------------
log "Adding Helm repositories"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo add external-secrets https://charts.external-secrets.io >/dev/null
helm repo update >/dev/null

# --------------------------------------------------------
# External Secrets Operator
# --------------------------------------------------------
log "Installing External Secrets"

eso_args=(
  --values "$EXTERNAL_SECRETS_VALUES_FILE"
  --set "serviceAccount.annotations.iam\\.gke\\.io/gcp-service-account=${GCP_WORKLOAD_SA_EMAIL}"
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
if ! wait_for_api_resource_name "clustersecretstores" "external-secrets.io" 120; then
  exit 1
fi
if ! wait_for_api_resource_name "externalsecrets" "external-secrets.io" 120; then
  exit 1
fi

log "Configuring ClusterSecretStore"
location_line=""
if [ -n "$GCP_SECRET_LOCATION" ]; then
  location_line="location: \"${GCP_SECRET_LOCATION}\""
fi

apply_template "$GCP_CLUSTER_SECRET_STORE_TEMPLATE" \
  GCP_PROJECT_ID="$GCP_PROJECT_ID" \
  GCP_REGION="$GCP_REGION" \
  CLUSTER_NAME="$CLUSTER_NAME" \
  GCP_SECRET_LOCATION_LINE="$location_line" \
  EXTERNAL_SECRETS_NAMESPACE="$EXTERNAL_SECRETS_NAMESPACE" \
  EXTERNAL_SECRETS_SERVICE_ACCOUNT="$EXTERNAL_SECRETS_SERVICE_ACCOUNT" \
  EXTERNAL_SECRETS_STORE_GCP_NAME="$EXTERNAL_SECRETS_STORE_GCP_NAME"

if [ -n "$DB_CREDENTIALS_SECRET_KEY" ] && [ -f "$GCP_DB_EXTERNAL_SECRET_TEMPLATE" ]; then
  log "Creating ExternalSecret for database credentials"
  kubectl create namespace "$APP_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  apply_template "$GCP_DB_EXTERNAL_SECRET_TEMPLATE" \
    APP_NAMESPACE="$APP_NAMESPACE" \
    DB_SECRET_NAME="$DB_SECRET_NAME" \
    DB_CREDENTIALS_SECRET_KEY="$DB_CREDENTIALS_SECRET_KEY" \
    DB_USERNAME_PROPERTY="$DB_USERNAME_PROPERTY" \
    DB_PASSWORD_PROPERTY="$DB_PASSWORD_PROPERTY" \
    EXTERNAL_SECRETS_STORE_GCP_NAME="$EXTERNAL_SECRETS_STORE_GCP_NAME"
else
  log "Skipping DB ExternalSecret (set DB_CREDENTIALS_SECRET_KEY to enable)"
fi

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
  rendered_values="$(render_template "$ARGOCD_VALUES_TEMPLATE")"
  argo_args+=(--values "$rendered_values")
fi

argo_args+=(--wait --timeout 10m)
run_helm "Argo CD" \
  helm upgrade --install argocd argo/argo-cd \
  -n "$ARGOCD_NAMESPACE" --create-namespace "${argo_args[@]}"

if [ -n "$rendered_values" ]; then
  rm -f "$rendered_values"
fi

log "Configuring Argo CD Gateway"
apply_template "$ARGOCD_GATEWAY_TEMPLATE" \
  ARGOCD_GATEWAY_NAME="$ARGOCD_GATEWAY_NAME" \
  ARGOCD_ROUTE_NAME="$ARGOCD_ROUTE_NAME" \
  ARGOCD_NAMESPACE="$ARGOCD_NAMESPACE" \
  GATEWAY_CLASS_NAME="$GATEWAY_CLASS_NAME" \
  ARGOCD_SERVER_SERVICE="$ARGOCD_SERVER_SERVICE" \
  ARGOCD_SERVER_PORT="$ARGOCD_SERVER_PORT" \
  ARGOCD_GATEWAY_ADDRESS_NAME="$ARGOCD_GATEWAY_ADDRESS_NAME" \
  ARGOCD_HOSTNAME="$ARGOCD_HOSTNAME" \
  ARGOCD_CERT_MAP_NAME="$ARGOCD_CERT_MAP_NAME"

if [ -n "$ARGOCD_SECURITY_POLICY_NAME" ]; then
  log "Applying Argo CD backend security policy"
  apply_template "$ARGOCD_BACKEND_POLICY_TEMPLATE" \
    ARGOCD_BACKEND_POLICY_NAME="$ARGOCD_BACKEND_POLICY_NAME" \
    ARGOCD_NAMESPACE="$ARGOCD_NAMESPACE" \
    ARGOCD_SERVER_SERVICE="$ARGOCD_SERVER_SERVICE" \
    ARGOCD_SECURITY_POLICY_NAME="$ARGOCD_SECURITY_POLICY_NAME"
fi

log "Done"

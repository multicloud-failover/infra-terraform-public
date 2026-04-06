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
require_cmd jq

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
: "${EXTERNAL_SECRETS_NAMESPACE:=external-secrets}"
: "${EXTERNAL_SECRETS_SERVICE_ACCOUNT:=external-secrets}"
: "${EXTERNAL_SECRETS_STORE_GCP_NAME:=gcp-secretmanager}"
: "${GCP_CLUSTER_SECRET_STORE_TEMPLATE:=${CONFIG_DIR}/gcp-cluster-secret-store.yaml}"
: "${GCP_DB_EXTERNAL_SECRET_TEMPLATE:=${CONFIG_DIR}/gcp-db-external-secret.yaml}"
: "${GCP_SECRET_LOCATION:=}"
: "${ARGOCD_NAMESPACE:=argocd}"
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
: "${APP_NAMESPACE:=petclinic}"
: "${DB_SECRET_NAME:=petclinic-db}"
: "${DB_CREDENTIALS_SECRET_KEY:=}"
: "${DB_USERNAME_PROPERTY:=username}"
: "${DB_PASSWORD_PROPERTY:=password}"

require_var GCP_PROJECT_ID
require_var GCP_REGION
require_var CLUSTER_NAME

GCP_PROJECT_ID="$(printf '%s' "$GCP_PROJECT_ID" | xargs)"
GCP_REGION="$(printf '%s' "$GCP_REGION" | xargs)"
CLUSTER_NAME="$(printf '%s' "$CLUSTER_NAME" | xargs)"

ensure_file "$ARGOCD_GATEWAY_TEMPLATE"
ensure_file "$GCP_CLUSTER_SECRET_STORE_TEMPLATE"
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

# --------------------------------------------------------
# Remove Gateway + Routes (detach target proxies / cert map)
# --------------------------------------------------------
if [ -n "$ARGOCD_SECURITY_POLICY_NAME" ]; then
  log "Deleting Argo CD backend security policy"
  delete_template "$ARGOCD_BACKEND_POLICY_TEMPLATE" \
    ARGOCD_BACKEND_POLICY_NAME="$ARGOCD_BACKEND_POLICY_NAME" \
    ARGOCD_NAMESPACE="$ARGOCD_NAMESPACE" \
    ARGOCD_SERVER_SERVICE="$ARGOCD_SERVER_SERVICE" \
    ARGOCD_SECURITY_POLICY_NAME="$ARGOCD_SECURITY_POLICY_NAME"
fi

log "Deleting Argo CD Gateway/Routes"
delete_template "$ARGOCD_GATEWAY_TEMPLATE" \
  ARGOCD_GATEWAY_NAME="$ARGOCD_GATEWAY_NAME" \
  ARGOCD_ROUTE_NAME="$ARGOCD_ROUTE_NAME" \
  ARGOCD_NAMESPACE="$ARGOCD_NAMESPACE" \
  GATEWAY_CLASS_NAME="$GATEWAY_CLASS_NAME" \
  ARGOCD_SERVER_SERVICE="$ARGOCD_SERVER_SERVICE" \
  ARGOCD_SERVER_PORT="$ARGOCD_SERVER_PORT" \
  ARGOCD_GATEWAY_ADDRESS_NAME="$ARGOCD_GATEWAY_ADDRESS_NAME" \
  ARGOCD_HOSTNAME="$ARGOCD_HOSTNAME" \
  ARGOCD_CERT_MAP_NAME="$ARGOCD_CERT_MAP_NAME"

# --------------------------------------------------------
# Helm releases
# --------------------------------------------------------
helm_uninstall_if_present "argocd" "$ARGOCD_NAMESPACE"

# --------------------------------------------------------
# External Secrets cleanup
# --------------------------------------------------------
if [ -n "$DB_CREDENTIALS_SECRET_KEY" ] && [ -f "$GCP_DB_EXTERNAL_SECRET_TEMPLATE" ]; then
  log "Deleting DB ExternalSecret"
  delete_template "$GCP_DB_EXTERNAL_SECRET_TEMPLATE" \
    APP_NAMESPACE="$APP_NAMESPACE" \
    DB_SECRET_NAME="$DB_SECRET_NAME" \
    DB_CREDENTIALS_SECRET_KEY="$DB_CREDENTIALS_SECRET_KEY" \
    DB_USERNAME_PROPERTY="$DB_USERNAME_PROPERTY" \
    DB_PASSWORD_PROPERTY="$DB_PASSWORD_PROPERTY" \
    EXTERNAL_SECRETS_STORE_GCP_NAME="$EXTERNAL_SECRETS_STORE_GCP_NAME"
else
  log "Skipping DB ExternalSecret (set DB_CREDENTIALS_SECRET_KEY to enable)"
fi

log "Deleting ClusterSecretStore"
location_line=""
if [ -n "$GCP_SECRET_LOCATION" ]; then
  location_line="location: \"${GCP_SECRET_LOCATION}\""
fi

delete_template "$GCP_CLUSTER_SECRET_STORE_TEMPLATE" \
  GCP_PROJECT_ID="$GCP_PROJECT_ID" \
  GCP_REGION="$GCP_REGION" \
  CLUSTER_NAME="$CLUSTER_NAME" \
  GCP_SECRET_LOCATION_LINE="$location_line" \
  EXTERNAL_SECRETS_NAMESPACE="$EXTERNAL_SECRETS_NAMESPACE" \
  EXTERNAL_SECRETS_SERVICE_ACCOUNT="$EXTERNAL_SECRETS_SERVICE_ACCOUNT" \
  EXTERNAL_SECRETS_STORE_GCP_NAME="$EXTERNAL_SECRETS_STORE_GCP_NAME"

helm_uninstall_if_present "external-secrets" "$EXTERNAL_SECRETS_NAMESPACE"

log "Done"

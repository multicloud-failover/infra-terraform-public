#!/bin/bash
set -euo pipefail

PROJECT_ID="${project_id}"
REGION="${region}"
INSTANCE_NAME="${instance_name}"
GKE_CLUSTER_NAME="${gke_cluster_name}"
KUBECONFIG_USERS="${kubeconfig_users}"
GITHUB_REPO="${github_repo}"
RUNNER_LABEL="${github_runner_label}"
RUNNER_VERSION="${github_runner_version}"
RUNNER_SCOPE="${github_runner_scope}"
GITHUB_ORG="${github_org}"
RUNNER_NAME="${github_runner_name}"
GITHUB_APP_ID="${github_app_id}"
GITHUB_APP_INSTALLATION_ID="${github_app_installation_id}"
GITHUB_APP_PRIVATE_KEY_SECRET_ID="${github_app_private_key_secret}"
RUNNER_DIR="/opt/actions-runner"
RUNNER_USER="runner"
INSTALL_TOKEN=""

LOG_FILE="/var/log/startup-mgmt.log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "==== [$(date -Is)] Starting petcl mgmt bootstrap on $INSTANCE_NAME ===="

CURL_RETRY_ARGS="--retry 5 --retry-all-errors --retry-delay 2 --connect-timeout 10 --max-time 60"

apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y \
  curl unzip tar jq less ca-certificates git lsb-release gnupg software-properties-common \
  mysql-client apt-transport-https

ensure_google_repo() {
  if [ ! -f /usr/share/keyrings/cloud.google.gpg ]; then
    curl -s https://packages.cloud.google.com/apt/doc/apt-key.gpg | gpg --dearmor > /usr/share/keyrings/cloud.google.gpg
  fi
  if [ ! -f /etc/apt/sources.list.d/google-cloud-sdk.list ]; then
    echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" > /etc/apt/sources.list.d/google-cloud-sdk.list
  fi
}

# --------------------------------------------------------
# Google Cloud CLI + GKE auth plugin
# --------------------------------------------------------
if ! command -v gcloud >/dev/null 2>&1; then
  echo "Installing Google Cloud CLI..."
  ensure_google_repo
  apt-get update -y
  DEBIAN_FRONTEND=noninteractive apt-get install -y google-cloud-cli
fi

if ! command -v gke-gcloud-auth-plugin >/dev/null 2>&1; then
  echo "Installing GKE auth plugin..."
  ensure_google_repo
  apt-get update -y
  DEBIAN_FRONTEND=noninteractive apt-get install -y google-cloud-sdk-gke-gcloud-auth-plugin
fi

# --------------------------------------------------------
# kubectl
# --------------------------------------------------------
if ! command -v kubectl >/dev/null 2>&1; then
  echo "Installing kubectl..."
  ensure_google_repo
  apt-get update -y
  DEBIAN_FRONTEND=noninteractive apt-get install -y kubectl
fi

gcloud config set project "$PROJECT_ID" || true
gcloud config set compute/region "$REGION" || true

# --------------------------------------------------------
# GKE kubeconfig (optional)
# --------------------------------------------------------
if [ -n "$GKE_CLUSTER_NAME" ]; then
  echo "Configuring kubeconfig for GKE cluster: $GKE_CLUSTER_NAME"
  if ! gcloud container clusters get-credentials "$GKE_CLUSTER_NAME" \
    --region "$REGION" \
    --project "$PROJECT_ID" \
    --internal-ip >/dev/null; then
    echo "WARN: Failed to fetch kubeconfig for $GKE_CLUSTER_NAME (root)." >&2
  fi

  if [ -n "$KUBECONFIG_USERS" ]; then
    current_user="$(id -un)"
    IFS=',' read -r -a kube_users <<< "$KUBECONFIG_USERS"
    for kube_user in "$${kube_users[@]}"; do
      kube_user="$(printf '%s' "$kube_user" | xargs)"
      [ -z "$kube_user" ] && continue
      if ! id "$kube_user" >/dev/null 2>&1; then
        echo "Skipping kubeconfig for missing user: $kube_user"
        continue
      fi
      if [ "$kube_user" = "$current_user" ]; then
        continue
      fi
      kube_home="$(getent passwd "$kube_user" | awk -F: '{print $6}')"
      if [ -z "$kube_home" ]; then
        kube_home="/home/$kube_user"
      fi
      echo "Configuring kubeconfig for $kube_user"
      sudo -u "$kube_user" env HOME="$kube_home" mkdir -p "$kube_home/.kube"
      if ! sudo -u "$kube_user" env HOME="$kube_home" \
        gcloud container clusters get-credentials "$GKE_CLUSTER_NAME" \
          --region "$REGION" \
          --project "$PROJECT_ID" \
          --internal-ip >/dev/null; then
        echo "WARN: Failed to fetch kubeconfig for $kube_user." >&2
      fi
    done
  fi
fi

# --------------------------------------------------------
# AWS CLI v2 (for cross-cloud tasks)
# --------------------------------------------------------
if ! command -v aws >/dev/null 2>&1; then
  echo "Installing AWS CLI v2..."
  TMP_DIR="$(mktemp -d)"
  curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "$TMP_DIR/awscliv2.zip"
  unzip -q "$TMP_DIR/awscliv2.zip" -d "$TMP_DIR"
  "$TMP_DIR/aws/install" --update
  rm -rf "$TMP_DIR"
fi

aws --version || echo "WARN: aws command not found after install?"

# --------------------------------------------------------
# Helm
# --------------------------------------------------------
if ! command -v helm >/dev/null 2>&1; then
  echo "Installing Helm..."
  curl -fsSL -o /tmp/get_helm.sh https://raw.githubusercontent.com/helm/helm/master/scripts/get-helm-3
  chmod +x /tmp/get_helm.sh
  /tmp/get_helm.sh
fi

helm version || echo "WARN: helm not working?"

# --------------------------------------------------------
# Terraform
# --------------------------------------------------------
if ! command -v terraform >/dev/null 2>&1; then
  echo "Installing Terraform..."
  curl -fsSL https://apt.releases.hashicorp.com/gpg | gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
  echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" > /etc/apt/sources.list.d/hashicorp.list
  apt-get update -y
  DEBIAN_FRONTEND=noninteractive apt-get install -y terraform
fi

terraform version || echo "WARN: terraform not working?"

# --------------------------------------------------------
# GitHub Actions runner
# --------------------------------------------------------
echo "Setting up GitHub Actions runner for $GITHUB_REPO with label $RUNNER_LABEL..."

if [ -z "$GITHUB_REPO" ]; then
  echo "ERROR: github_repo is required to register the runner." >&2
  exit 1
fi

if ! id "$RUNNER_USER" >/dev/null 2>&1; then
  useradd --system --create-home --shell /bin/bash "$RUNNER_USER"
fi

mkdir -p "$RUNNER_DIR"
chown "$RUNNER_USER":"$RUNNER_USER" "$RUNNER_DIR"
cd "$RUNNER_DIR"

if [ ! -f ".runner" ]; then
  if [ -z "$RUNNER_VERSION" ]; then
    echo "RUNNER_VERSION not set; resolving latest GitHub Actions runner version..."
    RUNNER_VERSION="$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | jq -r '.tag_name' | sed 's/^v//')"
  fi
  if [ -z "$RUNNER_VERSION" ] || [ "$RUNNER_VERSION" = "null" ]; then
    echo "ERROR: Unable to determine GitHub Actions runner version." >&2
    exit 1
  fi

  if [ -z "$GITHUB_APP_ID" ] || [ -z "$GITHUB_APP_INSTALLATION_ID" ] || [ -z "$GITHUB_APP_PRIVATE_KEY_SECRET_ID" ]; then
    echo "ERROR: GitHub App configuration missing. Cannot register runner." >&2
    exit 1
  fi

  APP_ID="$GITHUB_APP_ID"
  INSTALL_ID="$GITHUB_APP_INSTALLATION_ID"

  echo "Fetching GitHub App private key from Secret Manager..."
  APP_KEY=""
  for attempt in 1 2 3 4 5; do
    if APP_KEY="$(gcloud --quiet secrets versions access latest \
      --secret "$GITHUB_APP_PRIVATE_KEY_SECRET_ID" \
      --project "$PROJECT_ID")"; then
      break
    fi
    echo "WARN: Secret Manager read failed (attempt $attempt). Retrying..." >&2
    sleep 3
  done

  if [ -z "$APP_ID" ] || [ -z "$INSTALL_ID" ] || [ -z "$APP_KEY" ]; then
    echo "ERROR: Failed to read GitHub App credentials (expected App IDs and Secret Manager private key)." >&2
    exit 1
  fi

  APP_KEY_FILE="$(mktemp)"
  printf '%s\n' "$APP_KEY" > "$APP_KEY_FILE"

  create_app_jwt() {
    local app_id="$1"
    local key_file="$2"
    local now exp header payload unsigned sig
    now="$(date +%s)"
    exp=$((now + 540))
    header="$(printf '{"alg":"RS256","typ":"JWT"}' | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
    payload="$(printf '{"iat":%s,"exp":%s,"iss":%s}' "$((now - 60))" "$exp" "$app_id" | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
    unsigned="$header.$payload"
    sig="$(printf '%s' "$unsigned" | openssl dgst -sha256 -sign "$key_file" | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
    echo "$unsigned.$sig"
  }

  APP_JWT="$(create_app_jwt "$APP_ID" "$APP_KEY_FILE")"
  rm -f "$APP_KEY_FILE"

  INSTALL_TOKEN="$(curl -fsSL $CURL_RETRY_ARGS -XPOST \
    -H "Authorization: Bearer $APP_JWT" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/app/installations/$INSTALL_ID/access_tokens" \
    | jq -r '.token')"

  if [ -z "$INSTALL_TOKEN" ] || [ "$INSTALL_TOKEN" = "null" ]; then
    echo "ERROR: Failed to retrieve installation access token from GitHub" >&2
    exit 1
  fi

  if [ "$RUNNER_SCOPE" = "org" ]; then
    if [ -z "$GITHUB_ORG" ]; then
      echo "ERROR: github_org is required when github_runner_scope='org'" >&2
      exit 1
    fi
    REG_URL="https://api.github.com/orgs/$GITHUB_ORG/actions/runners/registration-token"
    CFG_URL="https://github.com/$GITHUB_ORG"
  else
    REG_URL="https://api.github.com/repos/$GITHUB_REPO/actions/runners/registration-token"
    CFG_URL="https://github.com/$GITHUB_REPO"
  fi

  REG_TOKEN="$(curl -fsSL $CURL_RETRY_ARGS -XPOST \
    -H "Authorization: Bearer $INSTALL_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "$REG_URL" \
    | jq -r '.token')"

  if [ -z "$REG_TOKEN" ] || [ "$REG_TOKEN" = "null" ]; then
    echo "ERROR: Failed to retrieve runner registration token from GitHub" >&2
    exit 1
  fi

  curl -fsSL $CURL_RETRY_ARGS -o actions-runner.tar.gz \
    "https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-linux-x64-$RUNNER_VERSION.tar.gz"
  sudo -u "$RUNNER_USER" tar xzf actions-runner.tar.gz
  ./bin/installdependencies.sh

  if [ -n "$RUNNER_NAME" ]; then
    sudo -u "$RUNNER_USER" ./config.sh \
      --url "$CFG_URL" \
      --token "$REG_TOKEN" \
      --labels "$RUNNER_LABEL" \
      --name "$RUNNER_NAME" \
      --unattended \
      --replace
  else
    sudo -u "$RUNNER_USER" ./config.sh \
      --url "$CFG_URL" \
      --token "$REG_TOKEN" \
      --labels "$RUNNER_LABEL" \
      --unattended \
      --replace
  fi

  if ! sudo ./svc.sh status >/dev/null 2>&1; then
    sudo ./svc.sh install "$RUNNER_USER"
  fi
fi

sudo ./svc.sh start

if ! sudo ./svc.sh status >/dev/null 2>&1; then
  echo "WARN: runner service is not active after start; check systemd logs." >&2
fi

if [ -n "$INSTALL_TOKEN" ]; then
  EFFECTIVE_RUNNER_NAME="$RUNNER_NAME"
  if [ -z "$EFFECTIVE_RUNNER_NAME" ]; then
    EFFECTIVE_RUNNER_NAME="$(hostname)"
  fi
  if [ "$RUNNER_SCOPE" = "org" ]; then
    RUNNERS_URL="https://api.github.com/orgs/$GITHUB_ORG/actions/runners"
  else
    RUNNERS_URL="https://api.github.com/repos/$GITHUB_REPO/actions/runners"
  fi

  RUNNER_STATUS="$(curl -fsSL $CURL_RETRY_ARGS \
    -H "Authorization: Bearer $INSTALL_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "$RUNNERS_URL?per_page=100" \
    | jq -r --arg NAME "$EFFECTIVE_RUNNER_NAME" '.runners[]? | select(.name == $NAME) | .status' | head -n1)"

  if [ -z "$RUNNER_STATUS" ] || [ "$RUNNER_STATUS" = "null" ]; then
    echo "WARN: Runner '$EFFECTIVE_RUNNER_NAME' not visible in GitHub yet." >&2
  else
    echo "Runner '$EFFECTIVE_RUNNER_NAME' status in GitHub: $RUNNER_STATUS"
  fi
fi

# Do not keep tokens in memory longer than needed
unset APP_ID INSTALL_ID APP_KEY APP_JWT INSTALL_TOKEN REG_TOKEN

echo "==== [$(date -Is)] petcl mgmt bootstrap complete ===="

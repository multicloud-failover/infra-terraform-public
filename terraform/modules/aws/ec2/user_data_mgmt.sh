#!/bin/bash
set -euo pipefail

# Rendered by Terraform (templatefile)
REGION="${aws_region}"
CLUSTER_NAME="${eks_cluster_name}"
LINUX_USER="ubuntu"
GITHUB_REPO="${github_repo}"
RUNNER_LABEL="${github_runner_label}"
RUNNER_VERSION="${github_runner_version}"
RUNNER_SCOPE="${github_runner_scope}"
GITHUB_ORG="${github_org}"
RUNNER_NAME="${github_runner_name}"
GITHUB_APP_ID="${github_app_id}"
GITHUB_APP_INSTALLATION_ID="${github_app_installation_id}"
GITHUB_APP_PRIVATE_KEY_SECRET_ID="${github_app_private_key_secret_id}"
RDS_INSTANCE_IDENTIFIER="${rds_instance_identifier}"
DB_PASSWORD_SECRET_ID="${db_password_secret_id}"
DB_BINLOG_RETENTION_HOURS="${db_binlog_retention_hours}"
RUNNER_DIR="/opt/actions-runner"
RUNNER_USER="runner"
INSTALL_TOKEN=""

LOG_FILE="/var/log/user-data-mgmt.log"
exec > >(tee -a "$LOG_FILE") 2>&1
trap 'echo "ERROR: user-data failed at line $LINENO: $BASH_COMMAND" >&2' ERR

echo "==== [$(date -Is)] Starting management node bootstrap ===="

# --------------------------------------------------------
# Basic packages
# --------------------------------------------------------
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y \
  curl unzip tar jq less ca-certificates git lsb-release gnupg software-properties-common libicu-dev apache2-utils \
  mysql-client

# --------------------------------------------------------
# AWS CLI v2
# --------------------------------------------------------
if ! command -v aws >/dev/null 2>&1; then
  TMP_DIR="$(mktemp -d)"
  curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "$TMP_DIR/awscliv2.zip"
  unzip -q "$TMP_DIR/awscliv2.zip" -d "$TMP_DIR"
  "$TMP_DIR/aws/install" --update
  rm -rf "$TMP_DIR"
fi

aws --version || echo "WARN: aws command not found after install?"

# --------------------------------------------------------
# RDS binlog retention
# --------------------------------------------------------
configure_rds_binlog_retention() {
  if [ -z "$DB_BINLOG_RETENTION_HOURS" ]; then
    DB_BINLOG_RETENTION_HOURS="24"
  fi

  if [ -z "$RDS_INSTANCE_IDENTIFIER" ]; then
    if [[ "$CLUSTER_NAME" == *-eks-cluster ]]; then
      RDS_INSTANCE_IDENTIFIER="$${CLUSTER_NAME%-eks-cluster}-mysql"
    fi
  fi

  if [ -z "$RDS_INSTANCE_IDENTIFIER" ]; then
    RDS_INSTANCE_IDENTIFIER="petcl-apne2-mysql"
  fi

  if [ -z "$DB_PASSWORD_SECRET_ID" ]; then
    DB_PASSWORD_SECRET_ID="petcl/db/password"
  fi

  if [ -z "$RDS_INSTANCE_IDENTIFIER" ] || [ -z "$DB_PASSWORD_SECRET_ID" ]; then
    echo "INFO: Skipping RDS binlog retention (missing rds_instance_identifier or db_password_secret_id)."
    return 0
  fi

  local status endpoint username secret password
  local start now timeout_seconds
  timeout_seconds=900
  start="$(date +%s)"
  echo "Waiting for RDS instance $RDS_INSTANCE_IDENTIFIER to be available..."
  while true; do
    status="$(aws rds describe-db-instances \
      --region "$REGION" \
      --db-instance-identifier "$RDS_INSTANCE_IDENTIFIER" \
      --query 'DBInstances[0].DBInstanceStatus' \
      --output text 2>/dev/null || true)"
    if [ "$status" = "available" ]; then
      break
    fi
    now="$(date +%s)"
    if [ $((now - start)) -ge "$timeout_seconds" ]; then
      echo "WARN: RDS instance $RDS_INSTANCE_IDENTIFIER not available after $timeout_seconds s; skipping binlog retention." >&2
      return 0
    fi
    sleep 15
  done

  endpoint="$(aws rds describe-db-instances \
    --region "$REGION" \
    --db-instance-identifier "$RDS_INSTANCE_IDENTIFIER" \
    --query 'DBInstances[0].Endpoint.Address' \
    --output text)"
  secret="$(aws secretsmanager get-secret-value \
    --region "$REGION" \
    --secret-id "$DB_PASSWORD_SECRET_ID" \
    --query 'SecretString' \
    --output text)"
  if echo "$secret" | jq -e . >/dev/null 2>&1; then
    username="$(echo "$secret" | jq -r '.username // .Username // empty')"
    password="$(echo "$secret" | jq -r '.password // .Password // empty')"
  else
    password="$secret"
  fi

  if [ -z "$username" ] || [ "$username" = "null" ]; then
    username="$(aws rds describe-db-instances \
      --region "$REGION" \
      --db-instance-identifier "$RDS_INSTANCE_IDENTIFIER" \
      --query 'DBInstances[0].MasterUsername' \
      --output text)"
  fi

  if [ -z "$endpoint" ] || [ -z "$username" ]; then
    echo "WARN: Unable to resolve RDS endpoint/username for $RDS_INSTANCE_IDENTIFIER; skipping binlog retention." >&2
    return 0
  fi

  if [ -z "$password" ] || [ "$password" = "null" ]; then
    echo "WARN: Unable to resolve RDS password from secret $DB_PASSWORD_SECRET_ID; skipping binlog retention." >&2
    return 0
  fi

  echo "Setting RDS binlog retention to $DB_BINLOG_RETENTION_HOURS hours on $RDS_INSTANCE_IDENTIFIER..."
  MYSQL_PWD="$password" mysql \
    --connect-timeout=5 \
    --host "$endpoint" \
    --user "$username" \
    -e "CALL mysql.rds_set_configuration('binlog retention hours', $DB_BINLOG_RETENTION_HOURS);"
  echo "RDS binlog retention configured."
}

configure_rds_binlog_retention

# --------------------------------------------------------
# kubectl
# --------------------------------------------------------
if ! command -v kubectl >/dev/null 2>&1; then
  KUBECTL_VERSION="$(curl -L -s https://dl.k8s.io/release/stable.txt)"
  curl -L "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/amd64/kubectl" -o /usr/local/bin/kubectl
  chmod +x /usr/local/bin/kubectl
fi

kubectl version --client || echo "WARN: kubectl not working?"

# --------------------------------------------------------
# eksctl
# --------------------------------------------------------
if ! command -v eksctl >/dev/null 2>&1; then
  curl -fsSL "https://github.com/eksctl-io/eksctl/releases/latest/download/eksctl_$(uname -s)_amd64.tar.gz" -o /tmp/eksctl.tar.gz
  tar -xzf /tmp/eksctl.tar.gz -C /tmp
  install -m 0755 /tmp/eksctl /usr/local/bin/eksctl
  rm -f /tmp/eksctl.tar.gz /tmp/eksctl
fi

eksctl version || echo "WARN: eksctl not working?"

# --------------------------------------------------------
# Helm
# --------------------------------------------------------
if ! command -v helm >/dev/null 2>&1; then
  curl -fsSL -o /tmp/get_helm.sh https://raw.githubusercontent.com/helm/helm/master/scripts/get-helm-3
  chmod +x /tmp/get_helm.sh
  /tmp/get_helm.sh
fi

helm version || echo "WARN: helm not working?"

# --------------------------------------------------------
# Terraform
# --------------------------------------------------------
if ! command -v terraform >/dev/null 2>&1; then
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

  echo "Fetching GitHub App private key from Secrets Manager..."
  APP_KEY="$(aws secretsmanager get-secret-value \
    --region "$REGION" \
    --secret-id "$GITHUB_APP_PRIVATE_KEY_SECRET_ID" \
    --query 'SecretString' \
    --output text)"

  if [ -z "$APP_ID" ] || [ -z "$INSTALL_ID" ] || [ -z "$APP_KEY" ]; then
    echo "ERROR: Failed to read GitHub App credentials (expected SSM params for app_id and installation_id, Secrets Manager secret for private key)." >&2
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

  INSTALL_TOKEN="$(curl -fsSL -XPOST \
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

  REG_TOKEN="$(curl -fsSL -XPOST \
    -H "Authorization: Bearer $INSTALL_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "$REG_URL" \
    | jq -r '.token')"

  if [ -z "$REG_TOKEN" ] || [ "$REG_TOKEN" = "null" ]; then
    echo "ERROR: Failed to retrieve runner registration token from GitHub" >&2
    exit 1
  fi

  curl -fsSL -o actions-runner.tar.gz \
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

  RUNNER_STATUS="$(curl -fsSL \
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

# --------------------------------------------------------
# Configure kubeconfig (retry until cluster is ACTIVE)
# --------------------------------------------------------
ROOT_KUBECONFIG="/root/.kube/config"
mkdir -p "$(dirname "$ROOT_KUBECONFIG")"

wait_for_cluster_active() {
  local timeout_seconds="$${1:-1200}"
  local start now status
  start="$(date +%s)"
  while true; do
    status="$(aws eks describe-cluster \
      --region "$REGION" \
      --name "$CLUSTER_NAME" \
      --query 'cluster.status' \
      --output text 2>/dev/null || true)"
    if [ "$status" = "ACTIVE" ]; then
      return 0
    fi
    if [ -n "$status" ] && [ "$status" != "None" ]; then
      echo "EKS cluster '$CLUSTER_NAME' status is $status; waiting..."
    else
      echo "EKS cluster '$CLUSTER_NAME' not reachable yet; waiting..."
    fi
    now="$(date +%s)"
    if [ $((now - start)) -ge "$timeout_seconds" ]; then
      return 1
    fi
    sleep 15
  done
}

if wait_for_cluster_active 1200; then
  echo "Configuring kubeconfig for root into $ROOT_KUBECONFIG ..."
  aws eks update-kubeconfig \
    --region "$REGION" \
    --name "$CLUSTER_NAME" \
    --kubeconfig "$ROOT_KUBECONFIG"

  if id "$LINUX_USER" >/dev/null 2>&1; then
    echo "Configuring kubeconfig for $LINUX_USER..."
    sudo -u "$LINUX_USER" env HOME="/home/$LINUX_USER" \
      aws eks update-kubeconfig \
        --region "$REGION" \
        --name "$CLUSTER_NAME"
  fi
else
  echo "EKS cluster '$CLUSTER_NAME' did not become ACTIVE in time; kubeconfig not set." >&2
fi

echo "==== [$(date -Is)] Management bootstrap done ===="

#!/usr/bin/env bash
set -euo pipefail

# =========================
# Script de Instalação do AWS EBS CSI Driver (IRSA)
# =========================
# Este script instala o EBS CSI Driver no cluster EKS usando IRSA
# para provisionamento de volumes EBS persistentes.
#
# Uso:
#   ./inst-ebs-csi-driver.sh [região]
#
# Exemplo:
#   ./inst-ebs-csi-driver.sh us-east-1

# =========================
# Configurações
# =========================
CLUSTER_NAME="eks-demo-cluster"
AWS_REGION="${1:-us-east-1}"

# Usar policy gerenciada da AWS (recomendado) ou customizada
USE_MANAGED_POLICY="${USE_MANAGED_POLICY:-true}"

POLICY_NAME="AmazonEBSCSIDriverPolicy"  # Nome para policy customizada (se não usar gerenciada)
ROLE_NAME="AmazonEKS_EBS_CSI_DriverRole"
NAMESPACE="kube-system"
SERVICE_ACCOUNT="ebs-csi-controller-sa"

# StorageClass padrão a ser criada
STORAGE_CLASS_NAME="${STORAGE_CLASS_NAME:-gp3}"
STORAGE_CLASS_TYPE="${STORAGE_CLASS_TYPE:-gp3}"  # gp3, gp2, io1, io2, sc1, st1

# =========================
# Diretórios
# =========================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
POLICY_DIR="$SCRIPT_DIR/iam-policies"
mkdir -p "$POLICY_DIR"

# =========================
# Cores
# =========================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log()  { echo -e "${GREEN}✓${NC} $*"; }
warn() { echo -e "${YELLOW}⚠${NC} $*"; }
err()  { echo -e "${RED}✗${NC} $*" >&2; }
info() { echo -e "${BLUE}ℹ${NC} $*"; }

echo -e "${GREEN}=== Instalação do AWS EBS CSI Driver (IRSA) ===${NC}"
echo "Cluster: $CLUSTER_NAME"
echo "Região:  $AWS_REGION"
echo ""

# =========================
# Pré-requisitos
# =========================
echo -e "${YELLOW}[1] Verificando pré-requisitos...${NC}"
for bin in aws kubectl helm; do
  command -v "$bin" >/dev/null 2>&1 || { err "Comando '$bin' não encontrado no PATH"; exit 1; }
done
if ! command -v eksctl >/dev/null 2>&1; then
  warn "eksctl não encontrado. Vou conseguir instalar o driver, mas NÃO vou conseguir criar OIDC automaticamente se faltar."
fi
if ! command -v jq >/dev/null 2>&1; then
  warn "jq não encontrado. Vou seguir sem validar JSON (recomendado instalar jq)."
fi
log "Pré-requisitos OK"
echo ""

# =========================
# Verificar conexão com cluster
# =========================
echo -e "${YELLOW}[2] Verificando conexão com o cluster...${NC}"
if ! kubectl cluster-info >/dev/null 2>&1; then
  err "Não foi possível conectar ao cluster via kubectl (verifique kubeconfig/context)."
  exit 1
fi
log "Conexão com o cluster OK"
echo ""

# =========================
# Account ID
# =========================
echo -e "${YELLOW}[3] Obtendo Account ID da AWS...${NC}"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text --region "$AWS_REGION")"
if [[ -z "$ACCOUNT_ID" || "$ACCOUNT_ID" == "None" ]]; then
  err "Não foi possível obter Account ID (aws sts get-caller-identity)."
  exit 1
fi
log "Account ID: $ACCOUNT_ID"
echo ""

# =========================
# OIDC Provider (IRSA)
# =========================
echo -e "${YELLOW}[4] Verificando OIDC Provider (IRSA)...${NC}"
OIDC_ISSUER="$(aws eks describe-cluster --name "$CLUSTER_NAME" --region "$AWS_REGION" \
  --query "cluster.identity.oidc.issuer" --output text)"
if [[ -z "$OIDC_ISSUER" || "$OIDC_ISSUER" == "None" ]]; then
  err "Cluster não retornou OIDC issuer. IRSA não poderá ser configurado."
  exit 1
fi

OIDC_ID="${OIDC_ISSUER#https://}"
OIDC_PROVIDER_ARN="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/${OIDC_ID}"

if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_PROVIDER_ARN" >/dev/null 2>&1; then
  log "OIDC Provider já existe: $OIDC_PROVIDER_ARN"
else
  warn "OIDC Provider não encontrado: $OIDC_PROVIDER_ARN"
  if command -v eksctl >/dev/null 2>&1; then
    echo "  Criando OIDC Provider com eksctl..."
    eksctl utils associate-iam-oidc-provider \
      --cluster "$CLUSTER_NAME" \
      --region "$AWS_REGION" \
      --approve

    # re-check
    if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$OIDC_PROVIDER_ARN" >/dev/null 2>&1; then
      log "OIDC Provider criado: $OIDC_PROVIDER_ARN"
    else
      err "Falha ao criar OIDC Provider mesmo após eksctl."
      exit 1
    fi
  else
    err "eksctl não instalado e OIDC Provider não existe. Instale eksctl e execute:"
    echo "  eksctl utils associate-iam-oidc-provider --cluster \"$CLUSTER_NAME\" --region \"$AWS_REGION\" --approve"
    exit 1
  fi
fi
echo ""

# =========================
# IAM Policy
# =========================
echo -e "${YELLOW}[5] Configurando IAM Policy...${NC}"
ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

if [[ "$USE_MANAGED_POLICY" == "true" ]]; then
  # Usar policy gerenciada da AWS (recomendado)
  MANAGED_POLICY_ARN="arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
  log "Usando policy gerenciada da AWS: $MANAGED_POLICY_ARN"
  POLICY_ARN="$MANAGED_POLICY_ARN"
else
  # Baixar e usar policy customizada
  POLICY_FILE="$POLICY_DIR/ebs-csi-driver-policy.json"
  POLICY_URL="https://raw.githubusercontent.com/kubernetes-sigs/aws-ebs-csi-driver/master/docs/example-iam-policy.json"
  
  echo "  Baixando IAM Policy do driver..."
  curl -fsSL -o "$POLICY_FILE" "$POLICY_URL" || {
    err "Não foi possível baixar a policy. Usando policy gerenciada da AWS..."
    USE_MANAGED_POLICY="true"
    MANAGED_POLICY_ARN="arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
    POLICY_ARN="$MANAGED_POLICY_ARN"
  }
  
  if [[ "$USE_MANAGED_POLICY" != "true" ]]; then
    POLICY_ARN="arn:aws:iam::${ACCOUNT_ID}:policy/${POLICY_NAME}"
    
    # Deletar policy existente se houver
    if aws iam get-policy --policy-arn "$POLICY_ARN" >/dev/null 2>&1; then
      log "Policy customizada existe, deletando..."
      POLICY_VERSIONS="$(aws iam list-policy-versions --policy-arn "$POLICY_ARN" --query 'Versions[?IsDefaultVersion==`false`].VersionId' --output text 2>/dev/null || true)"
      if [[ -n "$POLICY_VERSIONS" ]]; then
        for version in $POLICY_VERSIONS; do
          aws iam delete-policy-version --policy-arn "$POLICY_ARN" --version-id "$version" >/dev/null 2>&1 || true
        done
      fi
      aws iam delete-policy --policy-arn "$POLICY_ARN" >/dev/null 2>&1 || true
    fi
    
    # Criar nova policy
    aws iam create-policy \
      --policy-name "$POLICY_NAME" \
      --policy-document "file://$POLICY_FILE" >/dev/null
    log "Policy customizada criada: $POLICY_ARN"
  fi
fi
echo ""

# =========================
# Trust Policy (IRSA)
# =========================
echo -e "${YELLOW}[6] Criando Trust Policy (AssumeRoleWithWebIdentity)...${NC}"
TRUST_POLICY_FILE="$POLICY_DIR/ebs-csi-trust-policy.json"

cat > "$TRUST_POLICY_FILE" <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "${OIDC_PROVIDER_ARN}"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "${OIDC_ID}:sub": "system:serviceaccount:${NAMESPACE}:${SERVICE_ACCOUNT}",
          "${OIDC_ID}:aud": "sts.amazonaws.com"
        }
      }
    }
  ]
}
EOF

if command -v jq >/dev/null 2>&1; then
  jq empty "$TRUST_POLICY_FILE" || { err "Trust policy JSON inválido: $TRUST_POLICY_FILE"; exit 1; }
fi
log "Trust policy pronta: $TRUST_POLICY_FILE"
echo ""

# =========================
# Deletar e Recriar IAM Role
# =========================
echo -e "${YELLOW}[7] Deletando e Recriando IAM Role...${NC}"

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  log "IAM Role existe: $ROLE_ARN"
  echo "  Desanexando policies..."
  
  # Desanexar todas as policies anexadas
  ATTACHED_POLICIES="$(aws iam list-attached-role-policies --role-name "$ROLE_NAME" --query 'AttachedPolicies[].PolicyArn' --output text 2>/dev/null || true)"
  if [[ -n "$ATTACHED_POLICIES" ]]; then
    for policy_arn in $ATTACHED_POLICIES; do
      aws iam detach-role-policy --role-name "$ROLE_NAME" --policy-arn "$policy_arn" >/dev/null 2>&1 || true
    done
  fi
  
  # Deletar inline policies se houver
  INLINE_POLICIES="$(aws iam list-role-policies --role-name "$ROLE_NAME" --query 'PolicyNames' --output text 2>/dev/null || true)"
  if [[ -n "$INLINE_POLICIES" ]]; then
    for policy_name in $INLINE_POLICIES; do
      aws iam delete-role-policy --role-name "$ROLE_NAME" --policy-name "$policy_name" >/dev/null 2>&1 || true
    done
  fi
  
  echo "  Deletando role..."
  aws iam delete-role --role-name "$ROLE_NAME" >/dev/null 2>&1 || {
    err "Não foi possível deletar a role. Verifique se não há recursos dependentes."
    exit 1
  }
  log "Role deletada"
fi

# Criar nova role
aws iam create-role \
  --role-name "$ROLE_NAME" \
  --assume-role-policy-document "file://$TRUST_POLICY_FILE" >/dev/null
log "IAM Role criada: $ROLE_ARN"

# Anexar policy
echo "  Anexando policy ao role..."
if [[ "$USE_MANAGED_POLICY" == "true" ]]; then
  aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn "$POLICY_ARN" >/dev/null
else
  aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn "$POLICY_ARN" >/dev/null
fi
log "Policy anexada ao role"
echo ""

# =========================
# ServiceAccount com annotation IRSA
# =========================
echo -e "${YELLOW}[8] Criando/Atualizando ServiceAccount (IRSA)...${NC}"
SA_FILE="$SCRIPT_DIR/ebs-csi-driver-serviceaccount.yaml"

cat > "$SA_FILE" <<EOF
apiVersion: v1
kind: ServiceAccount
metadata:
  name: ${SERVICE_ACCOUNT}
  namespace: ${NAMESPACE}
  annotations:
    eks.amazonaws.com/role-arn: ${ROLE_ARN}
EOF

kubectl apply -f "$SA_FILE" >/dev/null
log "ServiceAccount aplicado: ${NAMESPACE}/${SERVICE_ACCOUNT}"

# Verificar annotation
SA_ROLE_ARN="$(kubectl get sa "$SERVICE_ACCOUNT" -n "$NAMESPACE" -o jsonpath='{.metadata.annotations.eks\.amazonaws\.com/role-arn}' 2>/dev/null || true)"
if [[ "$SA_ROLE_ARN" != "$ROLE_ARN" ]]; then
  warn "Annotation não bateu. Tentando corrigir..."
  kubectl annotate sa "$SERVICE_ACCOUNT" -n "$NAMESPACE" "eks.amazonaws.com/role-arn=$ROLE_ARN" --overwrite >/dev/null
fi
log "IRSA annotation OK"
echo ""

# =========================
# Instalar/Upgrade via Helm
# =========================
echo -e "${YELLOW}[9] Instalando/Atualizando AWS EBS CSI Driver via Helm...${NC}"
helm repo add aws-ebs-csi-driver https://kubernetes-sigs.github.io/aws-ebs-csi-driver >/dev/null 2>&1 || true
helm repo update >/dev/null

helm upgrade --install aws-ebs-csi-driver aws-ebs-csi-driver/aws-ebs-csi-driver \
  -n "$NAMESPACE" \
  --set controller.serviceAccount.create=false \
  --set controller.serviceAccount.name="$SERVICE_ACCOUNT" \
  --wait --timeout 5m

log "Driver instalado/atualizado"
echo ""

# =========================
# Verificações
# =========================
echo -e "${YELLOW}[10] Verificando pods e status...${NC}"
kubectl rollout status deployment/ebs-csi-controller -n "$NAMESPACE" --timeout=180s || true

PODS="$(kubectl get pods -n "$NAMESPACE" -l app=ebs-csi-controller -o name || true)"
if [[ -z "$PODS" ]]; then
  warn "Nenhum pod do controller encontrado. Veja:"
  echo "  kubectl get all -n $NAMESPACE | grep -i ebs-csi"
else
  log "Pods do controller encontrados"
  echo "  Status dos pods:"
  kubectl get pods -n "$NAMESPACE" -l app=ebs-csi-controller || true
  echo ""
  echo "  Últimos logs (se houver erro de IRSA aparecerá aqui):"
  kubectl logs -n "$NAMESPACE" -l app=ebs-csi-controller --tail=30 || true
fi

# Verificar DaemonSet (node driver)
DAEMONSET="$(kubectl get daemonset ebs-csi-node -n "$NAMESPACE" -o name 2>/dev/null || true)"
if [[ -n "$DAEMONSET" ]]; then
  echo ""
  log "DaemonSet do node driver encontrado"
  kubectl rollout status daemonset/ebs-csi-node -n "$NAMESPACE" --timeout=180s || true
  kubectl get daemonset ebs-csi-node -n "$NAMESPACE" || true
fi
echo ""

# =========================
# Criar StorageClass padrão
# =========================
echo -e "${YELLOW}[11] Criando/Verificando StorageClass padrão...${NC}"
SC_FILE="$SCRIPT_DIR/ebs-csi-storageclass.yaml"

cat > "$SC_FILE" <<EOF
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: ${STORAGE_CLASS_NAME}
provisioner: ebs.csi.aws.com
volumeBindingMode: WaitForFirstConsumer
parameters:
  type: ${STORAGE_CLASS_TYPE}
  encrypted: "true"
allowVolumeExpansion: true
reclaimPolicy: Delete
EOF

kubectl apply -f "$SC_FILE" >/dev/null
log "StorageClass '${STORAGE_CLASS_NAME}' aplicada"

# Verificar se existe storage class padrão
DEFAULT_SC="$(kubectl get storageclass -o jsonpath='{.items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")].metadata.name}' 2>/dev/null || true)"
if [[ -z "$DEFAULT_SC" ]]; then
  warn "Nenhuma StorageClass padrão encontrada. Marcando ${STORAGE_CLASS_NAME} como padrão..."
  kubectl patch storageclass "$STORAGE_CLASS_NAME" -p '{"metadata": {"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}' >/dev/null
  log "StorageClass '${STORAGE_CLASS_NAME}' marcada como padrão"
else
  info "StorageClass padrão já existe: $DEFAULT_SC"
fi
echo ""

echo -e "${GREEN}=== Concluído! ===${NC}"
echo "Cluster:        $CLUSTER_NAME"
echo "Região:         $AWS_REGION"
echo "OIDC Provider:  $OIDC_PROVIDER_ARN"
echo "IAM Policy:     $POLICY_ARN"
echo "IAM Role:       $ROLE_ARN"
echo "ServiceAccount: $NAMESPACE/$SERVICE_ACCOUNT"
echo "StorageClass:   $STORAGE_CLASS_NAME ($STORAGE_CLASS_TYPE)"
echo ""
echo "Comandos úteis:"
echo "  kubectl get pods -n $NAMESPACE -l app=ebs-csi-controller"
echo "  kubectl get daemonset ebs-csi-node -n $NAMESPACE"
echo "  kubectl get storageclass"
echo "  kubectl logs -n $NAMESPACE -l app=ebs-csi-controller --tail=100"
echo ""
echo "Para testar o provisionamento de volumes:"
echo "  kubectl apply -f - <<EOF"
echo "  apiVersion: v1"
echo "  kind: PersistentVolumeClaim"
echo "  metadata:"
echo "    name: test-pvc"
echo "  spec:"
echo "    accessModes:"
echo "      - ReadWriteOnce"
echo "    storageClassName: ${STORAGE_CLASS_NAME}"
echo "    resources:"
echo "      requests:"
echo "        storage: 1Gi"
echo "  EOF"


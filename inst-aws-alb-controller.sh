#!/usr/bin/env bash
set -euo pipefail

# =========================
# Configurações
# =========================
CLUSTER_NAME="eks-demo-cluster"
AWS_REGION="${1:-us-east-1}"

POLICY_NAME="AWSLoadBalancerControllerIAMPolicy"
ROLE_NAME="AmazonEKSLoadBalancerControllerRole"
NAMESPACE="kube-system"
SERVICE_ACCOUNT="aws-load-balancer-controller"

# Se quiser aplicar um ingress ao final, deixe o arquivo aqui:
INGRESS_FILE_NAME="monitoring-ingress-alb.yaml"   # nome do arquivo na raiz do projeto
INGRESS_NAME="monitoring-ingress"
INGRESS_NS="default"

# =========================
# Diretórios
# =========================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"
POLICY_DIR="$SCRIPT_DIR/iam-policies"
mkdir -p "$POLICY_DIR"

# =========================
# Cores
# =========================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log()  { echo -e "${GREEN}✓${NC} $*"; }
warn() { echo -e "${YELLOW}⚠${NC} $*"; }
err()  { echo -e "${RED}✗${NC} $*" >&2; }

echo -e "${GREEN}=== Instalação do AWS Load Balancer Controller (IRSA) ===${NC}"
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
  warn "eksctl não encontrado. Vou conseguir instalar o controller, mas NÃO vou conseguir criar OIDC automaticamente se faltar."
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
# VPC ID
# =========================
echo -e "${YELLOW}[4] Obtendo VPC ID do cluster...${NC}"
VPC_ID="$(aws eks describe-cluster --name "$CLUSTER_NAME" --region "$AWS_REGION" \
  --query "cluster.resourcesVpcConfig.vpcId" --output text)"
if [[ -z "$VPC_ID" || "$VPC_ID" == "None" ]]; then
  err "Não foi possível obter VPC ID do cluster."
  exit 1
fi
log "VPC ID: $VPC_ID"
echo ""

# =========================
# OIDC Provider (IRSA)
# =========================
echo -e "${YELLOW}[5] Verificando OIDC Provider (IRSA)...${NC}"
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
# IAM Policy do Controller
# =========================
echo -e "${YELLOW}[6] Verificando IAM Policy do controller...${NC}"
POLICY_FILE="$POLICY_DIR/iam-policy.json"

# Verificar se a policy local existe
if [[ -f "$POLICY_FILE" ]]; then
  log "Usando policy local: $POLICY_FILE"
else
  warn "Policy local não encontrada. Baixando do repositório oficial..."
  # Versão: use a "main" (mais atual) OU fixe uma tag. Mantive fixa para previsibilidade.
  POLICY_URL="https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v2.7.0/docs/install/iam_policy.json"
  curl -fsSL -o "$POLICY_FILE" "$POLICY_URL"
  log "Policy baixada em: $POLICY_FILE"
fi

# Adicionar permissões adicionais se não existirem
echo "  Verificando permissões adicionais necessárias..."

# Verificar e adicionar elasticloadbalancing:DescribeListenerAttributes
if command -v jq >/dev/null 2>&1; then
  if ! jq -e '[.Statement[] | select(.Action | type == "array") | .Action[]] | contains(["elasticloadbalancing:DescribeListenerAttributes"])' "$POLICY_FILE" >/dev/null 2>&1; then
    echo "  Adicionando permissão: elasticloadbalancing:DescribeListenerAttributes..."
    jq '(.Statement[] | select(.Action | type == "array" and (. | index("elasticloadbalancing:DescribeListeners") != null)) | .Action) += ["elasticloadbalancing:DescribeListenerAttributes"]' "$POLICY_FILE" > "$POLICY_FILE.tmp" && mv "$POLICY_FILE.tmp" "$POLICY_FILE"
    log "Permissão elasticloadbalancing:DescribeListenerAttributes adicionada"
  else
    log "Permissão elasticloadbalancing:DescribeListenerAttributes já existe"
  fi
  
  # Verificar e adicionar ec2:DescribeRouteTables
  if ! jq -e '[.Statement[] | select(.Action | type == "array") | .Action[]] | contains(["ec2:DescribeRouteTables"])' "$POLICY_FILE" >/dev/null 2>&1; then
    echo "  Adicionando permissão: ec2:DescribeRouteTables..."
    jq '(.Statement[] | select(.Action | type == "array" and (. | index("ec2:DescribeSubnets") != null)) | .Action) += ["ec2:DescribeRouteTables"]' "$POLICY_FILE" > "$POLICY_FILE.tmp" && mv "$POLICY_FILE.tmp" "$POLICY_FILE"
    log "Permissão ec2:DescribeRouteTables adicionada"
  else
    log "Permissão ec2:DescribeRouteTables já existe"
  fi
else
  # Fallback: usar sed/grep
  if ! grep -q "elasticloadbalancing:DescribeListenerAttributes" "$POLICY_FILE"; then
    echo "  Adicionando permissão: elasticloadbalancing:DescribeListenerAttributes..."
    if [[ "$(uname)" == "Darwin" ]]; then
      sed -i '' 's/"elasticloadbalancing:DescribeListenerCertificates",/"elasticloadbalancing:DescribeListenerCertificates",\n                "elasticloadbalancing:DescribeListenerAttributes",/' "$POLICY_FILE"
    else
      sed -i.bak 's/"elasticloadbalancing:DescribeListenerCertificates",/"elasticloadbalancing:DescribeListenerCertificates",\n                "elasticloadbalancing:DescribeListenerAttributes",/' "$POLICY_FILE"
      rm -f "$POLICY_FILE.bak"
    fi
    log "Permissão elasticloadbalancing:DescribeListenerAttributes adicionada"
  else
    log "Permissão elasticloadbalancing:DescribeListenerAttributes já existe"
  fi
  
  if ! grep -q "ec2:DescribeRouteTables" "$POLICY_FILE"; then
    echo "  Adicionando permissão: ec2:DescribeRouteTables..."
    if [[ "$(uname)" == "Darwin" ]]; then
      sed -i '' 's/"ec2:DescribeSubnets",/"ec2:DescribeSubnets",\n        "ec2:DescribeRouteTables",/' "$POLICY_FILE"
    else
      sed -i.bak 's/"ec2:DescribeSubnets",/"ec2:DescribeSubnets",\n        "ec2:DescribeRouteTables",/' "$POLICY_FILE"
      rm -f "$POLICY_FILE.bak"
    fi
    log "Permissão ec2:DescribeRouteTables adicionada"
  else
    log "Permissão ec2:DescribeRouteTables já existe"
  fi
fi
echo ""

# =========================
# Deletar e Recriar IAM Policy (AWS)
# =========================
echo -e "${YELLOW}[7] Deletando e Recriando IAM Policy no IAM...${NC}"
POLICY_ARN="arn:aws:iam::${ACCOUNT_ID}:policy/${POLICY_NAME}"

if aws iam get-policy --policy-arn "$POLICY_ARN" >/dev/null 2>&1; then
  log "IAM Policy existe: $POLICY_ARN"
  echo "  Deletando policy existente..."
  
  # Listar versões da policy e deletar todas (exceto a default que será deletada junto)
  POLICY_VERSIONS="$(aws iam list-policy-versions --policy-arn "$POLICY_ARN" --query 'Versions[?IsDefaultVersion==`false`].VersionId' --output text 2>/dev/null || true)"
  if [[ -n "$POLICY_VERSIONS" ]]; then
    for version in $POLICY_VERSIONS; do
      aws iam delete-policy-version --policy-arn "$POLICY_ARN" --version-id "$version" >/dev/null 2>&1 || true
    done
  fi
  
  # Deletar a policy (isso também deleta a versão default)
  aws iam delete-policy --policy-arn "$POLICY_ARN" >/dev/null 2>&1 || {
    warn "Não foi possível deletar a policy (pode estar anexada a uma role). Tentando desanexar primeiro..."
    # Tentar desanexar de roles
    ATTACHED_ROLES="$(aws iam list-entities-for-policy --policy-arn "$POLICY_ARN" --query 'PolicyRoles[].RoleName' --output text 2>/dev/null || true)"
    if [[ -n "$ATTACHED_ROLES" ]]; then
      for role in $ATTACHED_ROLES; do
        aws iam detach-role-policy --role-name "$role" --policy-arn "$POLICY_ARN" >/dev/null 2>&1 || true
      done
      # Tentar deletar novamente
      aws iam delete-policy --policy-arn "$POLICY_ARN" >/dev/null 2>&1 || warn "Ainda não foi possível deletar a policy. Continuando..."
    fi
  }
  log "Policy deletada"
fi

# Criar nova policy
aws iam create-policy \
  --policy-name "$POLICY_NAME" \
  --policy-document "file://$POLICY_FILE" >/dev/null
log "IAM Policy criada: $POLICY_ARN"

# Aguardar alguns segundos para propagação da policy
echo "  Aguardando propagação da policy (5 segundos)..."
sleep 5

# Verificar se a policy foi atualizada corretamente
echo "  Verificando se a policy contém as permissões necessárias..."
POLICY_VERSION="$(aws iam get-policy --policy-arn "$POLICY_ARN" --query 'Policy.DefaultVersionId' --output text 2>/dev/null || true)"
if [[ -n "$POLICY_VERSION" ]]; then
  POLICY_DOC="$(aws iam get-policy-version --policy-arn "$POLICY_ARN" --version-id "$POLICY_VERSION" --query 'PolicyVersion.Document' --output text 2>/dev/null || true)"
  if echo "$POLICY_DOC" | grep -q "ec2:DescribeRouteTables"; then
    log "Permissão ec2:DescribeRouteTables confirmada na policy AWS"
  else
    warn "Permissão ec2:DescribeRouteTables não encontrada na policy AWS"
  fi
fi
echo ""

# =========================
# Trust Policy (IRSA)
# =========================
echo -e "${YELLOW}[8] Criando Trust Policy (AssumeRoleWithWebIdentity)...${NC}"
TRUST_POLICY_FILE="$POLICY_DIR/trust-policy.json"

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
echo -e "${YELLOW}[9] Deletando e Recriando IAM Role...${NC}"
ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/${ROLE_NAME}"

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
aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn "$POLICY_ARN" >/dev/null
log "Policy anexada ao role"
echo ""

# =========================
# ServiceAccount com annotation IRSA
# =========================
echo -e "${YELLOW}[10] Criando/Atualizando ServiceAccount (IRSA)...${NC}"
SA_FILE="$SCRIPT_DIR/aws-load-balancer-controller-serviceaccount.yaml"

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
echo -e "${YELLOW}[11] Instalando/Atualizando AWS Load Balancer Controller via Helm...${NC}"
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update >/dev/null

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n "$NAMESPACE" \
  --set clusterName="$CLUSTER_NAME" \
  --set serviceAccount.create=false \
  --set serviceAccount.name="$SERVICE_ACCOUNT" \
  --set region="$AWS_REGION" \
  --set vpcId="$VPC_ID" \
  --wait --timeout 5m

log "Controller instalado/atualizado"

# Reiniciar pods para pegar novas credenciais IAM (se a policy foi atualizada)
if kubectl get deployment aws-load-balancer-controller -n "$NAMESPACE" >/dev/null 2>&1; then
  echo "  Reiniciando pods para aplicar novas credenciais IAM..."
  kubectl rollout restart deployment/aws-load-balancer-controller -n "$NAMESPACE" >/dev/null
  log "Pods reiniciados"
fi
echo ""

# =========================
# IngressClass (opcional, mas útil)
# =========================
echo -e "${YELLOW}[12] Criando/Verificando IngressClass 'alb'...${NC}"
cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: IngressClass
metadata:
  name: alb
spec:
  controller: ingress.k8s.aws/alb
EOF
log "IngressClass 'alb' OK"
echo ""

# =========================
# Verificações
# =========================
echo -e "${YELLOW}[13] Verificando pods e logs...${NC}"
kubectl rollout status deployment/aws-load-balancer-controller -n "$NAMESPACE" --timeout=180s || true

PODS="$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=aws-load-balancer-controller -o name || true)"
if [[ -z "$PODS" ]]; then
  warn "Nenhum pod do controller encontrado. Veja:"
  echo "  kubectl get all -n $NAMESPACE | grep -i load-balancer"
else
  log "Pods do controller encontrados"
  echo "  Últimos logs (se houver erro de IRSA aparecerá aqui):"
  kubectl logs -n "$NAMESPACE" -l app.kubernetes.io/name=aws-load-balancer-controller --tail=50 || true
fi
echo ""

# =========================
# (Opcional) Aplicar Ingress do projeto
# =========================
INGRESS_FILE="$PROJECT_ROOT/$INGRESS_FILE_NAME"
if [[ -f "$INGRESS_FILE" ]]; then
  echo -e "${YELLOW}[14] Aplicando Ingress do projeto: $INGRESS_FILE_NAME ...${NC}"
  
  # Criar namespaces necessários se não existirem
  echo "  Verificando namespaces necessários..."
  if grep -q "namespace: monitoring" "$INGRESS_FILE" 2>/dev/null; then
    if ! kubectl get namespace monitoring >/dev/null 2>&1; then
      echo "  Criando namespace 'monitoring'..."
      kubectl create namespace monitoring >/dev/null
      log "Namespace 'monitoring' criado"
    else
      log "Namespace 'monitoring' já existe"
    fi
  fi
  
  # Aplicar o arquivo de Ingress
  kubectl apply -f "$INGRESS_FILE" >/dev/null
  log "Ingress aplicado"

  echo "  Aguardando ALB aparecer no status..."
  ALB_HOSTNAME=""
  for i in {1..20}; do
    # Tentar encontrar qualquer Ingress com ALB provisionado
    ALB_HOSTNAME="$(kubectl get ingress -A -o jsonpath='{.items[?(@.status.loadBalancer.ingress[0].hostname)].status.loadBalancer.ingress[0].hostname}' 2>/dev/null | head -1 || true)"
    if [[ -n "$ALB_HOSTNAME" ]]; then
      log "ALB provisionado: $ALB_HOSTNAME"
      break
    fi
    sleep 6
  done

  if [[ -z "${ALB_HOSTNAME:-}" ]]; then
    warn "ALB ainda não apareceu no status. Verificando Ingress resources..."
    kubectl get ingress -A || true
    echo ""
    warn "Para ver eventos de um Ingress específico:"
    echo "  kubectl describe ingress <nome> -n <namespace>"
  fi
else
  warn "Arquivo de Ingress não encontrado ($INGRESS_FILE). Pulando aplicação do Ingress."
fi

echo ""
echo -e "${GREEN}=== Concluído! ===${NC}"
echo "Cluster:        $CLUSTER_NAME"
echo "Região:         $AWS_REGION"
echo "OIDC Provider:  $OIDC_PROVIDER_ARN"
echo "IAM Policy:     $POLICY_ARN"
echo "IAM Role:       $ROLE_ARN"
echo "ServiceAccount: $NAMESPACE/$SERVICE_ACCOUNT"
echo ""
echo "Comandos úteis:"
echo "  kubectl logs -n $NAMESPACE -l app.kubernetes.io/name=aws-load-balancer-controller --tail=100"
echo "  kubectl describe ingress -n $INGRESS_NS $INGRESS_NAME"
echo "  kubectl get ingress -A"
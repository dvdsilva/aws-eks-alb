#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="eks-demo-cluster"
AWS_REGION="${1:-us-east-1}"

CLUSTER_TAG_KEY="kubernetes.io/cluster/$CLUSTER_NAME"
PUB_TAG_KEY="kubernetes.io/role/elb"
PRIV_TAG_KEY="kubernetes.io/role/internal-elb"

ok=0
bad=0

echo "=== Verificando Tags das Subnets do EKS ==="
echo "Cluster: $CLUSTER_NAME"
echo "Região:  $AWS_REGION"
echo ""

SUBNET_IDS="$(aws eks describe-cluster \
  --name "$CLUSTER_NAME" \
  --region "$AWS_REGION" \
  --query 'cluster.resourcesVpcConfig.subnetIds' \
  --output text)"

if [[ -z "$SUBNET_IDS" || "$SUBNET_IDS" == "None" ]]; then
  echo "Erro: Não foi possível obter as subnets do cluster."
  exit 1
fi

for SUBNET_ID in $SUBNET_IDS; do
  echo "Subnet: $SUBNET_ID"

  MAP_PUBLIC_IP="$(aws ec2 describe-subnets \
    --subnet-ids "$SUBNET_ID" \
    --region "$AWS_REGION" \
    --query 'Subnets[0].MapPublicIpOnLaunch' \
    --output text)"

  if [[ "$MAP_PUBLIC_IP" == "True" ]]; then
    TYPE="PUBLICA"
    EXPECTED_ROLE_KEY="$PUB_TAG_KEY"
  else
    TYPE="PRIVADA"
    EXPECTED_ROLE_KEY="$PRIV_TAG_KEY"
  fi

  CLUSTER_TAG_VALUE="$(aws ec2 describe-tags \
    --filters "Name=resource-id,Values=$SUBNET_ID" "Name=key,Values=$CLUSTER_TAG_KEY" \
    --region "$AWS_REGION" \
    --query 'Tags[0].Value' \
    --output text 2>/dev/null || true)"

  ROLE_TAG_VALUE="$(aws ec2 describe-tags \
    --filters "Name=resource-id,Values=$SUBNET_ID" "Name=key,Values=$EXPECTED_ROLE_KEY" \
    --region "$AWS_REGION" \
    --query 'Tags[0].Value' \
    --output text 2>/dev/null || true)"

  # Normaliza "None"
  [[ "$CLUSTER_TAG_VALUE" == "None" ]] && CLUSTER_TAG_VALUE=""
  [[ "$ROLE_TAG_VALUE" == "None" ]] && ROLE_TAG_VALUE=""

  echo "  Tipo: $TYPE (MapPublicIpOnLaunch=$MAP_PUBLIC_IP)"
  echo "  Tag cluster: $CLUSTER_TAG_KEY=${CLUSTER_TAG_VALUE:-<ausente>}"
  echo "  Tag role:    $EXPECTED_ROLE_KEY=${ROLE_TAG_VALUE:-<ausente>}"

  # Validar
  subnet_ok=true

  if [[ -z "$CLUSTER_TAG_VALUE" || ( "$CLUSTER_TAG_VALUE" != "shared" && "$CLUSTER_TAG_VALUE" != "owned" ) ]]; then
    echo "  -> PROBLEMA: Tag do cluster ausente/errada (esperado shared ou owned)"
    subnet_ok=false
  fi

  if [[ "$ROLE_TAG_VALUE" != "1" ]]; then
    echo "  -> PROBLEMA: Tag role ausente/errada (esperado 1)"
    subnet_ok=false
  fi

  if [[ "$subnet_ok" == true ]]; then
    echo "  ✅ OK"
    ok=$((ok+1))
  else
    echo "  ❌ Ajuste necessário"
    bad=$((bad+1))
  fi

  echo ""
done

echo "=== Resumo ==="
echo "Subnets OK:      $ok"
echo "Subnets com erro:$bad"
echo ""
if [[ "$bad" -gt 0 ]]; then
  echo "Dica: rode seu script de apply tags para corrigir."
fi
#!/usr/bin/env bash
# Script para aplicar tags nas subnets do EKS para AWS Load Balancer Controller (ALB/NLB)
# ATENÇÃO: Modifica tags de subnets. Use com cuidado!

set -euo pipefail

CLUSTER_NAME="eks-demo-cluster"
AWS_REGION="${1:-us-east-1}"

echo "=== Aplicando Tags nas Subnets do Cluster EKS ==="
echo "Cluster: $CLUSTER_NAME"
echo "Região:  $AWS_REGION"
echo ""

read -r -p "Deseja continuar? (s/N): " REPLY
if [[ ! "$REPLY" =~ ^[Ss]$ ]]; then
  echo "Operação cancelada"
  exit 1
fi

# Obter subnets do cluster
SUBNET_IDS="$(aws eks describe-cluster \
  --name "$CLUSTER_NAME" \
  --region "$AWS_REGION" \
  --query 'cluster.resourcesVpcConfig.subnetIds' \
  --output text)"

if [[ -z "$SUBNET_IDS" || "$SUBNET_IDS" == "None" ]]; then
  echo "Erro: Não foi possível obter as subnets do cluster"
  exit 1
fi

CLUSTER_TAG_KEY="kubernetes.io/cluster/$CLUSTER_NAME"

for SUBNET_ID in $SUBNET_IDS; do
  echo "Processando subnet: $SUBNET_ID"

  # Detecta se subnet é pública (MapPublicIpOnLaunch = True) ou privada
  MAP_PUBLIC_IP="$(aws ec2 describe-subnets \
    --subnet-ids "$SUBNET_ID" \
    --region "$AWS_REGION" \
    --query 'Subnets[0].MapPublicIpOnLaunch' \
    --output text)"

  # 1) Tag do cluster (shared/owned)
  CLUSTER_TAG_VALUE="$(aws ec2 describe-tags \
    --filters "Name=resource-id,Values=$SUBNET_ID" "Name=key,Values=$CLUSTER_TAG_KEY" \
    --region "$AWS_REGION" \
    --query 'Tags[0].Value' \
    --output text 2>/dev/null || true)"

  if [[ -z "$CLUSTER_TAG_VALUE" || "$CLUSTER_TAG_VALUE" == "None" ]]; then
    echo "  Aplicando tag: $CLUSTER_TAG_KEY=shared"
    aws ec2 create-tags \
      --resources "$SUBNET_ID" \
      --tags "Key=$CLUSTER_TAG_KEY,Value=shared" \
      --region "$AWS_REGION" >/dev/null
    echo "  ✓ Tag do cluster aplicada"
  elif [[ "$CLUSTER_TAG_VALUE" != "shared" && "$CLUSTER_TAG_VALUE" != "owned" ]]; then
    echo "  Atualizando tag: $CLUSTER_TAG_KEY=$CLUSTER_TAG_VALUE -> shared"
    aws ec2 create-tags \
      --resources "$SUBNET_ID" \
      --tags "Key=$CLUSTER_TAG_KEY,Value=shared" \
      --region "$AWS_REGION" >/dev/null
    echo "  ✓ Tag do cluster atualizada"
  else
    echo "  ✓ Tag do cluster OK: $CLUSTER_TAG_KEY=$CLUSTER_TAG_VALUE"
  fi

  # 2) Tag de role da subnet (IMPORTANTE!)
  # Pública  -> kubernetes.io/role/elb=1
  # Privada -> kubernetes.io/role/internal-elb=1
  if [[ "$MAP_PUBLIC_IP" == "True" ]]; then
    ROLE_TAG_KEY="kubernetes.io/role/elb"
    echo "  Subnet pública detectada (MapPublicIpOnLaunch=True)"
  else
    ROLE_TAG_KEY="kubernetes.io/role/internal-elb"
    echo "  Subnet privada detectada (MapPublicIpOnLaunch!=True)"
  fi

  ROLE_TAG_VALUE="$(aws ec2 describe-tags \
    --filters "Name=resource-id,Values=$SUBNET_ID" "Name=key,Values=$ROLE_TAG_KEY" \
    --region "$AWS_REGION" \
    --query 'Tags[0].Value' \
    --output text 2>/dev/null || true)"

  if [[ -z "$ROLE_TAG_VALUE" || "$ROLE_TAG_VALUE" == "None" ]]; then
    echo "  Aplicando tag: $ROLE_TAG_KEY=1"
    aws ec2 create-tags \
      --resources "$SUBNET_ID" \
      --tags "Key=$ROLE_TAG_KEY,Value=1" \
      --region "$AWS_REGION" >/dev/null
    echo "  ✓ Tag aplicada"
  elif [[ "$ROLE_TAG_VALUE" != "1" ]]; then
    echo "  Atualizando tag: $ROLE_TAG_KEY=$ROLE_TAG_VALUE -> 1"
    aws ec2 create-tags \
      --resources "$SUBNET_ID" \
      --tags "Key=$ROLE_TAG_KEY,Value=1" \
      --region "$AWS_REGION" >/dev/null
    echo "  ✓ Tag atualizada"
  else
    echo "  ✓ Tag OK: $ROLE_TAG_KEY=1"
  fi

  echo ""
done

echo "=== Concluído ==="
echo "Tags aplicadas nas subnets do cluster:"
echo "  - $CLUSTER_TAG_KEY=shared"
echo "  - Subnet pública:  kubernetes.io/role/elb=1"
echo "  - Subnet privada: kubernetes.io/role/internal-elb=1"
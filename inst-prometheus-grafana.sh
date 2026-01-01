#!/usr/bin/env bash
set -euo pipefail

# =========================
# Script de Instalação do Prometheus e Grafana (Helm)
# =========================
# Este script instala o Prometheus e Grafana no cluster EKS usando Helm
# com volumes persistentes EBS GP3 para ambos.
#
# Uso:
#   ./inst-prometheus-grafana.sh [região]
#
# Exemplo:
#   ./inst-prometheus-grafana.sh us-east-1

# =========================
# Configurações
# =========================
CLUSTER_NAME="eks-demo-cluster"
AWS_REGION="${1:-us-east-1}"

NAMESPACE="monitoring"
RELEASE_NAME="kube-prometheus-stack"
HELM_REPO="prometheus-community"
CHART_NAME="kube-prometheus-stack"

# Configurações de volumes
STORAGE_CLASS="gp3"
PROMETHEUS_STORAGE_SIZE="50Gi"
GRAFANA_STORAGE_SIZE="10Gi"

# =========================
# Diretórios
# =========================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VALUES_FILE="$SCRIPT_DIR/prometheus-grafana-values.yaml"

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

echo -e "${GREEN}=== Instalação do Prometheus e Grafana (Helm) ===${NC}"
echo "Cluster: $CLUSTER_NAME"
echo "Região:  $AWS_REGION"
echo "Namespace: $NAMESPACE"
echo ""

# =========================
# Pré-requisitos
# =========================
echo -e "${YELLOW}[1] Verificando pré-requisitos...${NC}"
for bin in aws kubectl helm; do
  command -v "$bin" >/dev/null 2>&1 || { err "Comando '$bin' não encontrado no PATH"; exit 1; }
done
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
# Verificar StorageClass GP3
# =========================
echo -e "${YELLOW}[3] Verificando StorageClass GP3...${NC}"
if ! kubectl get storageclass "$STORAGE_CLASS" >/dev/null 2>&1; then
  err "StorageClass '$STORAGE_CLASS' não encontrada."
  err "Por favor, execute primeiro o script: ./inst-ebs-csi-driver.sh $AWS_REGION"
  exit 1
fi
log "StorageClass '$STORAGE_CLASS' encontrada"
echo ""

# =========================
# Criar namespace
# =========================
echo -e "${YELLOW}[4] Criando namespace '$NAMESPACE'...${NC}"
if kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  log "Namespace '$NAMESPACE' já existe"
else
  kubectl create namespace "$NAMESPACE" >/dev/null
  log "Namespace '$NAMESPACE' criado"
fi
echo ""

# =========================
# Adicionar repositório Helm
# =========================
echo -e "${YELLOW}[5] Adicionando repositório Helm do Prometheus...${NC}"
helm repo add "$HELM_REPO" https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update >/dev/null
log "Repositório Helm atualizado"
echo ""

# =========================
# Criar arquivo values.yaml
# =========================
echo -e "${YELLOW}[6] Criando arquivo de configuração values.yaml...${NC}"
cat > "$VALUES_FILE" <<EOF
# =========================
# Configurações do Prometheus
# =========================
prometheus:
  enabled: true
  prometheusSpec:
    # Configuração de storage persistente
    storageSpec:
      volumeClaimTemplate:
        spec:
          storageClassName: ${STORAGE_CLASS}
          accessModes:
            - ReadWriteOnce
          resources:
            requests:
              storage: ${PROMETHEUS_STORAGE_SIZE}
    # Recursos
    resources:
      requests:
        cpu: 500m
        memory: 2Gi
      limits:
        cpu: 2000m
        memory: 4Gi
    # Retenção de dados
    retention: 15d
    # Service Monitor
    serviceMonitorSelectorNilUsesHelmValues: false
    podMonitorSelectorNilUsesHelmValues: false
    ruleSelectorNilUsesHelmValues: false

# =========================
# Configurações do Grafana
# =========================
grafana:
  enabled: true
  # Admin credentials (altere em produção!)
  adminUser: admin
  adminPassword: admin123
  # Persistência
  persistence:
    enabled: true
    type: pvc
    storageClassName: ${STORAGE_CLASS}
    accessModes:
      - ReadWriteOnce
    size: ${GRAFANA_STORAGE_SIZE}
  # Service
  service:
    type: ClusterIP
    port: 80
  # Recursos
  resources:
    requests:
      cpu: 100m
      memory: 128Mi
    limits:
      cpu: 500m
      memory: 256Mi
  # Dashboard providers
  dashboardProviders:
    dashboardproviders.yaml:
      apiVersion: 1
      providers:
      - name: 'default'
        orgId: 1
        folder: ''
        type: file
        disableDeletion: false
        editable: true
        options:
          path: /var/lib/grafana/dashboards/default
  # Dashboards
  dashboards:
    default:
      kubernetes-cluster-monitoring:
        gnetId: 7249
        revision: 1
        datasource: Prometheus
      kubernetes-pods:
        gnetId: 6417
        revision: 1
        datasource: Prometheus

# =========================
# Configurações do Alertmanager
# =========================
alertmanager:
  enabled: true
  alertmanagerSpec:
    storage:
      volumeClaimTemplate:
        spec:
          storageClassName: ${STORAGE_CLASS}
          accessModes:
            - ReadWriteOnce
          resources:
            requests:
              storage: 5Gi
    resources:
      requests:
        cpu: 100m
        memory: 128Mi
      limits:
        cpu: 500m
        memory: 256Mi

# =========================
# Configurações do Node Exporter
# =========================
nodeExporter:
  enabled: true

# =========================
# Configurações do Kube State Metrics
# =========================
kubeStateMetrics:
  enabled: true

# =========================
# Configurações do Prometheus Operator
# =========================
prometheusOperator:
  enabled: true
  resources:
    requests:
      cpu: 100m
      memory: 128Mi
    limits:
      cpu: 500m
      memory: 256Mi
EOF

log "Arquivo values.yaml criado: $VALUES_FILE"
echo ""

# =========================
# Instalar/Upgrade via Helm
# =========================
echo -e "${YELLOW}[7] Instalando/Atualizando Prometheus e Grafana via Helm...${NC}"
helm upgrade --install "$RELEASE_NAME" "$HELM_REPO/$CHART_NAME" \
  -n "$NAMESPACE" \
  -f "$VALUES_FILE" \
  --wait --timeout 10m

log "Prometheus e Grafana instalados/atualizados"
echo ""

# =========================
# Verificações
# =========================
echo -e "${YELLOW}[8] Verificando pods e status...${NC}"

# Verificar Prometheus
PROMETHEUS_PODS="$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=prometheus -o name 2>/dev/null || true)"
if [[ -z "$PROMETHEUS_PODS" ]]; then
  warn "Nenhum pod do Prometheus encontrado"
else
  log "Pods do Prometheus encontrados"
  kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=prometheus || true
  echo ""
  
  # Descobrir o nome do StatefulSet dinamicamente
  PROMETHEUS_STS="$(kubectl get statefulset -n "$NAMESPACE" -l app.kubernetes.io/name=prometheus -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
  if [[ -n "$PROMETHEUS_STS" ]]; then
    echo "  Verificando status do StatefulSet: $PROMETHEUS_STS"
    kubectl rollout status statefulset/"$PROMETHEUS_STS" -n "$NAMESPACE" --timeout=180s || true
  else
    warn "StatefulSet do Prometheus não encontrado ainda (pode estar sendo criado)"
  fi
  
  # Verificar se há pods em Pending e mostrar eventos
  PENDING_PODS="$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=prometheus -o jsonpath='{.items[?(@.status.phase=="Pending")].metadata.name}' 2>/dev/null || true)"
  if [[ -n "$PENDING_PODS" ]]; then
    echo ""
    warn "Pods do Prometheus em status Pending detectados. Verificando eventos..."
    for pod in $PENDING_PODS; do
      echo "  Eventos do pod $pod:"
      kubectl describe pod "$pod" -n "$NAMESPACE" | grep -A 10 "Events:" || true
    done
  fi
fi
echo ""

# Verificar Grafana
GRAFANA_PODS="$(kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=grafana -o name 2>/dev/null || true)"
if [[ -z "$GRAFANA_PODS" ]]; then
  warn "Nenhum pod do Grafana encontrado"
else
  log "Pods do Grafana encontrados"
  kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=grafana || true
  echo ""
  kubectl rollout status deployment/"$RELEASE_NAME-grafana" -n "$NAMESPACE" --timeout=180s || true
fi
echo ""

# Verificar PVCs
echo -e "${YELLOW}[9] Verificando PersistentVolumeClaims...${NC}"
PVCs="$(kubectl get pvc -n "$NAMESPACE" -o name 2>/dev/null || true)"
if [[ -z "$PVCs" ]]; then
  warn "Nenhum PVC encontrado"
else
  log "PVCs encontrados:"
  kubectl get pvc -n "$NAMESPACE" || true
fi
echo ""

# Verificar Services
echo -e "${YELLOW}[10] Verificando Services...${NC}"
SERVICES="$(kubectl get svc -n "$NAMESPACE" -o name 2>/dev/null || true)"
if [[ -z "$SERVICES" ]]; then
  warn "Nenhum service encontrado"
else
  log "Services encontrados:"
  kubectl get svc -n "$NAMESPACE" || true
fi
echo ""

# =========================
# Informações de acesso
# =========================
echo -e "${GREEN}=== Concluído! ===${NC}"
echo "Cluster:        $CLUSTER_NAME"
echo "Região:         $AWS_REGION"
echo "Namespace:      $NAMESPACE"
echo "Release:        $RELEASE_NAME"
echo ""
echo "Serviços instalados:"
echo "  - Prometheus"
echo "  - Grafana"
echo "  - Alertmanager"
echo "  - Node Exporter"
echo "  - Kube State Metrics"
echo ""
echo "Volumes persistentes:"
echo "  - Prometheus: ${PROMETHEUS_STORAGE_SIZE} (StorageClass: ${STORAGE_CLASS})"
echo "  - Grafana: ${GRAFANA_STORAGE_SIZE} (StorageClass: ${STORAGE_CLASS})"
echo "  - Alertmanager: 5Gi (StorageClass: ${STORAGE_CLASS})"
echo ""
echo "Credenciais do Grafana:"
echo "  Usuário: admin"
echo "  Senha: admin123"
echo "  ⚠️  ALTERE A SENHA EM PRODUÇÃO!"
echo ""
echo "Comandos úteis:"
echo "  # Port-forward para Grafana"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE_NAME-grafana 3000:80"
echo "  # Acesse: http://localhost:3000"
echo ""
echo "  # Port-forward para Prometheus"
echo "  kubectl port-forward -n $NAMESPACE svc/$RELEASE_NAME-kube-prom-prometheus 9090:9090"
echo "  # Acesse: http://localhost:9090"
echo ""
echo "  # Verificar pods"
echo "  kubectl get pods -n $NAMESPACE"
echo ""
echo "  # Verificar PVCs"
echo "  kubectl get pvc -n $NAMESPACE"
echo ""
echo "  # Ver logs do Prometheus"
echo "  kubectl logs -n $NAMESPACE -l app.kubernetes.io/name=prometheus --tail=100"
echo ""
echo "  # Ver logs do Grafana"
echo "  kubectl logs -n $NAMESPACE -l app.kubernetes.io/name=grafana --tail=100"
echo ""
echo "  # Desinstalar (se necessário)"
echo "  helm uninstall $RELEASE_NAME -n $NAMESPACE"
echo ""

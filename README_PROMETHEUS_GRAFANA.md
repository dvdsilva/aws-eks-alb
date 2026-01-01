# Instalação do Prometheus e Grafana no AWS EKS

Este documento descreve como instalar o Prometheus e Grafana no cluster AWS EKS usando Helm, com volumes persistentes EBS GP3.

## Pré-requisitos

1. **AWS EKS Cluster** configurado e acessível via `kubectl`
2. **EBS CSI Driver** instalado (execute `./inst-ebs-csi-driver.sh` primeiro)
3. **StorageClass GP3** configurada
4. **Helm 3** instalado
5. **AWS CLI** configurado com credenciais apropriadas
6. **kubectl** configurado para o cluster EKS

## Instalação

### 1. Instalar o EBS CSI Driver (se ainda não instalado)

```bash
./inst-ebs-csi-driver.sh us-east-1
```

Este script cria a StorageClass `gp3` necessária para os volumes persistentes.

### 2. Instalar Prometheus e Grafana

```bash
./inst-prometheus-grafana.sh [região]
```

Exemplo:
```bash
./inst-prometheus-grafana.sh us-east-1
```

O script irá:
- Criar o namespace `monitoring`
- Adicionar o repositório Helm do Prometheus Community
- Instalar o `kube-prometheus-stack` com:
  - Prometheus com volume persistente de 50Gi (GP3)
  - Grafana com volume persistente de 10Gi (GP3)
  - Alertmanager com volume persistente de 5Gi (GP3)
  - Node Exporter
  - Kube State Metrics
  - Prometheus Operator

## Configurações

### Volumes Persistentes

- **Prometheus**: 50Gi usando StorageClass `gp3`
- **Grafana**: 10Gi usando StorageClass `gp3`
- **Alertmanager**: 5Gi usando StorageClass `gp3`

### Credenciais Padrão do Grafana

- **Usuário**: `admin`
- **Senha**: `admin123`

⚠️ **IMPORTANTE**: Altere a senha padrão em ambientes de produção!

Para alterar a senha, edite o arquivo `prometheus-grafana-values.yaml` ou use:

```bash
kubectl create secret generic grafana-admin-credentials \
  --from-literal=admin-user=seu-usuario \
  --from-literal=admin-password=sua-senha-segura \
  -n monitoring
```

## Acesso aos Serviços

### Port-Forward (Desenvolvimento/Teste)

**Grafana:**
```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80
```
Acesse: http://localhost:3000

**Prometheus:**
```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-kube-prom-prometheus 9090:9090
```
Acesse: http://localhost:9090

**Alertmanager:**
```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-kube-prom-alertmanager 9093:9093
```
Acesse: http://localhost:9093

### Ingress (Produção)

Para expor os serviços via Ingress/ALB, você pode criar um Ingress resource. Exemplo:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: monitoring-ingress
  namespace: monitoring
  annotations:
    kubernetes.io/ingress.class: alb
    alb.ingress.kubernetes.io/scheme: internet-facing
    alb.ingress.kubernetes.io/target-type: ip
spec:
  rules:
    - host: grafana.example.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: kube-prometheus-stack-grafana
                port:
                  number: 80
    - host: prometheus.example.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: kube-prometheus-stack-kube-prom-prometheus
                port:
                  number: 9090
```

## Dashboards do Grafana

O script instala automaticamente os seguintes dashboards:
- **Kubernetes Cluster Monitoring** (ID: 7249)
- **Kubernetes Pods** (ID: 6417)

Para adicionar mais dashboards, edite o arquivo `prometheus-grafana-values.yaml` na seção `grafana.dashboards`.

## Monitoramento de Aplicações

### ServiceMonitor

Para monitorar suas aplicações, crie um `ServiceMonitor` resource. Exemplo:

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: my-app-monitor
  namespace: default
spec:
  selector:
    matchLabels:
      app: my-app
  endpoints:
    - port: metrics
      interval: 30s
      path: /metrics
```

### PodMonitor

Para monitorar pods específicos:

```yaml
apiVersion: monitoring.coreos.com/v1
kind: PodMonitor
metadata:
  name: my-pod-monitor
  namespace: default
spec:
  selector:
    matchLabels:
      app: my-app
  podMetricsEndpoints:
    - port: metrics
      interval: 30s
      path: /metrics
```

## Comandos Úteis

### Verificar Status

```bash
# Ver pods
kubectl get pods -n monitoring

# Ver PVCs
kubectl get pvc -n monitoring

# Ver services
kubectl get svc -n monitoring

# Ver logs do Prometheus
kubectl logs -n monitoring -l app.kubernetes.io/name=prometheus --tail=100

# Ver logs do Grafana
kubectl logs -n monitoring -l app.kubernetes.io/name=grafana --tail=100
```

### Escalar Prometheus

```bash
# Verificar StatefulSet
kubectl get statefulset -n monitoring

# Escalar (se necessário)
kubectl scale statefulset kube-prometheus-stack-kube-prom-prometheus -n monitoring --replicas=2
```

### Expandir Volumes

Os volumes são configurados com `allowVolumeExpansion: true`. Para expandir:

```bash
# Editar PVC
kubectl edit pvc prometheus-kube-prometheus-stack-kube-prom-prometheus-db-prometheus-kube-prometheus-stack-kube-prom-prometheus-0 -n monitoring

# Alterar o campo spec.resources.requests.storage para o novo tamanho
```

## Desinstalação

Para remover o Prometheus e Grafana:

```bash
helm uninstall kube-prometheus-stack -n monitoring
```

⚠️ **ATENÇÃO**: Isso não deleta os PVCs por padrão. Para deletar os volumes também:

```bash
# Listar PVCs
kubectl get pvc -n monitoring

# Deletar PVCs (isso também deleta os volumes EBS)
kubectl delete pvc -n monitoring --all
```

## Troubleshooting

### Pods não iniciam

1. Verificar se o EBS CSI Driver está rodando:
   ```bash
   kubectl get pods -n kube-system -l app=ebs-csi-controller
   ```

2. Verificar eventos:
   ```bash
   kubectl describe pod <pod-name> -n monitoring
   ```

3. Verificar logs:
   ```bash
   kubectl logs <pod-name> -n monitoring
   ```

### PVCs não são provisionados

1. Verificar StorageClass:
   ```bash
   kubectl get storageclass gp3
   ```

2. Verificar eventos do PVC:
   ```bash
   kubectl describe pvc <pvc-name> -n monitoring
   ```

3. Verificar logs do EBS CSI Driver:
   ```bash
   kubectl logs -n kube-system -l app=ebs-csi-controller --tail=100
   ```

### Prometheus não coleta métricas

1. Verificar ServiceMonitors:
   ```bash
   kubectl get servicemonitor -A
   ```

2. Verificar targets no Prometheus:
   - Acesse Prometheus via port-forward
   - Vá em Status → Targets
   - Verifique se os targets estão "UP"

## Recursos Adicionais

- [Prometheus Operator Documentation](https://prometheus-operator.dev/)
- [Grafana Documentation](https://grafana.com/docs/)
- [kube-prometheus-stack Helm Chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack)
- [AWS EBS CSI Driver](https://github.com/kubernetes-sigs/aws-ebs-csi-driver)


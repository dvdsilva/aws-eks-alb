# AWS EKS Application Load Balancer - Projeto Completo

[![GitHub Actions](https://img.shields.io/badge/GitHub%20Actions-Deploy-blue)](.github/workflows/deploy.yml)
[![AWS EKS](https://img.shields.io/badge/AWS-EKS-orange)](https://aws.amazon.com/eks/)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-1.28+-blue)](https://kubernetes.io/)

Projeto completo de infraestrutura como código para deploy de aplicações containerizadas no AWS EKS (Elastic Kubernetes Service) com Application Load Balancer (ALB), monitoramento com Prometheus e Grafana, e CI/CD automatizado via GitHub Actions.

## 📋 Índice

- [Visão Geral](#visão-geral)
- [Arquitetura](#arquitetura)
- [Componentes](#componentes)
- [Pré-requisitos](#pré-requisitos)
- [Instalação](#instalação)
- [Uso](#uso)
- [CI/CD Pipeline](#cicd-pipeline)
- [Estrutura do Projeto](#estrutura-do-projeto)
- [Documentação Adicional](#documentação-adicional)
- [Troubleshooting](#troubleshooting)

## 🎯 Visão Geral

Este projeto implementa uma solução completa de deploy de aplicações em Kubernetes na AWS, incluindo:

- **Aplicação Flask** com métricas Prometheus integradas
- **AWS Load Balancer Controller** para gerenciamento automático de ALBs
- **EBS CSI Driver** para provisionamento de volumes persistentes GP3
- **Prometheus e Grafana** para monitoramento e observabilidade
- **GitHub Actions** para CI/CD automatizado
- **Scripts de instalação** automatizados com IRSA (IAM Roles for Service Accounts)

## 🏗️ Arquitetura

```
┌─────────────────────────────────────────────────────────────┐
│                    AWS EKS Cluster                           │
│                                                              │
│  ┌────────────────────────────────────────────────────┐    │
│  │         Application Load Balancer (ALB)             │    │
│  │  ┌──────────┐  ┌──────────┐  ┌──────────┐          │    │
│  │  │ Grafana  │  │Prometheus│  │   App    │          │    │
│  │  └──────────┘  └──────────┘  └──────────┘          │    │
│  └────────────────────────────────────────────────────┘    │
│                                                              │
│  ┌────────────────────────────────────────────────────┐    │
│  │              Kubernetes Namespaces                  │    │
│  │  • default (App)                                    │    │
│  │  • monitoring (Prometheus/Grafana)                  │    │
│  │  • kube-system (System Components)                 │    │
│  └────────────────────────────────────────────────────┘    │
│                                                              │
│  ┌────────────────────────────────────────────────────┐    │
│  │         Persistent Volumes (EBS GP3)                │    │
│  │  • Prometheus: 50Gi                                │    │
│  │  • Grafana: 10Gi                                    │    │
│  │  • Alertmanager: 5Gi                                │    │
│  └────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────┘
```

## 🔧 Componentes

### Aplicação
- **Flask Application**: Aplicação web Python que exibe informações do container
- **Métricas Prometheus**: Endpoint `/metrics` para coleta de métricas
- **Health Check**: Endpoint `/health` para verificação de saúde

### Infraestrutura
- **AWS Load Balancer Controller**: Gerencia ALBs automaticamente via Ingress
- **EBS CSI Driver**: Provisiona volumes EBS GP3 para pods
- **Prometheus**: Coleta e armazena métricas
- **Grafana**: Visualização de métricas e dashboards
- **Alertmanager**: Gerenciamento de alertas

### CI/CD
- **GitHub Actions**: Pipeline automatizado de build e deploy
- **AWS ECR**: Registry de imagens Docker
- **Deploy Automatizado**: Atualização automática da aplicação

## 📦 Pré-requisitos

### Ferramentas Locais
- [AWS CLI](https://aws.amazon.com/cli/) v2.x configurado
- [kubectl](https://kubernetes.io/docs/tasks/tools/) v1.28+
- [Helm](https://helm.sh/) v3.x
- [eksctl](https://eksctl.io/) (opcional, mas recomendado)
- [Docker](https://www.docker.com/) (para build local)

### AWS
- Conta AWS com permissões adequadas
- Cluster EKS criado e acessível
- Repositório ECR criado
- VPC e Subnets configuradas

### GitHub (para CI/CD)
- Repositório GitHub configurado
- Secrets configurados:
  - `AWS_ACCESS_KEY_ID`
  - `AWS_SECRET_ACCESS_KEY`

## 🚀 Instalação

### 1. Clone o Repositório

```bash
git clone <repository-url>
cd aws-eks-alb
```

### 2. Configure o Cluster EKS

Certifique-se de que o cluster está acessível:

```bash
aws eks update-kubeconfig --name eks-demo-cluster --region us-east-1
kubectl cluster-info
```

### 3. Instalação Manual (Passo a Passo)

#### 3.1. Aplicar Tags nas Subnets

```bash
chmod +x apply-subnet-tags.sh
./apply-subnet-tags.sh us-east-1
```

#### 3.2. Instalar AWS Load Balancer Controller

```bash
chmod +x inst-aws-alb-controller.sh
./inst-aws-alb-controller.sh us-east-1
```

#### 3.3. Instalar EBS CSI Driver

```bash
chmod +x inst-ebs-csi-driver.sh
./inst-ebs-csi-driver.sh us-east-1
```

#### 3.4. Instalar Prometheus e Grafana

```bash
chmod +x inst-prometheus-grafana.sh
./inst-prometheus-grafana.sh us-east-1
```

#### 3.5. Deploy da Aplicação

```bash
# Build da imagem (opcional, se não usar CI/CD)
docker build -t echo-flask:latest .
docker tag echo-flask:latest <account-id>.dkr.ecr.us-east-1.amazonaws.com/echo-flask:latest
docker push <account-id>.dkr.ecr.us-east-1.amazonaws.com/echo-flask:latest

# Atualizar deployment.yaml com a imagem ECR
# Aplicar manifestos
kubectl apply -f deployment.yaml
kubectl apply -f service.yaml
```

### 4. Instalação Automatizada (CI/CD)

Configure os secrets no GitHub e faça push para a branch `main` ou `master`. O pipeline GitHub Actions executará automaticamente todos os passos.

## 💻 Uso

### Acessar a Aplicação

Após o deploy, a aplicação estará disponível via ALB. Para obter o hostname:

```bash
kubectl get ingress -A
```

Ou use port-forward para acesso local:

```bash
kubectl port-forward -n default svc/hostip-svc 8080:80
# Acesse: http://localhost:8080
```

### Acessar Grafana

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80
# Acesse: http://localhost:3000
# Credenciais padrão: admin / admin123
```

### Acessar Prometheus

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090
# Acesse: http://localhost:9090
```

### Verificar Métricas da Aplicação

A aplicação expõe métricas Prometheus no endpoint `/metrics`:

```bash
curl http://<app-url>/metrics
```

## 🔄 CI/CD Pipeline

O pipeline GitHub Actions executa automaticamente:

1. **Build**: Constrói a imagem Docker
2. **Push**: Envia a imagem para AWS ECR
3. **Infraestrutura**: Aplica scripts de instalação
4. **Deploy**: Atualiza a aplicação no cluster

### Configuração do Pipeline

1. Configure os secrets no GitHub:
   - Settings → Secrets and variables → Actions
   - Adicione `AWS_ACCESS_KEY_ID` e `AWS_SECRET_ACCESS_KEY`

2. O pipeline é executado automaticamente em push para `main`/`master`

3. Para execução manual:
   - Actions → Deploy to AWS EKS → Run workflow

Veja mais detalhes em [.github/workflows/README.md](.github/workflows/README.md)

## 📁 Estrutura do Projeto

```
aws-eks-alb/
├── .github/
│   └── workflows/
│       ├── deploy.yml              # Pipeline GitHub Actions
│       └── README.md               # Documentação do pipeline
├── iam-policies/
│   ├── iam-policy.json             # IAM Policy do ALB Controller
│   ├── trust-policy.json           # Trust Policy (IRSA)
│   └── ebs-csi-trust-policy.json  # Trust Policy EBS CSI
├── app.py                          # Aplicação Flask
├── requirements.txt                # Dependências Python
├── Dockerfile                      # Imagem Docker
├── deployment.yaml                 # Deployment Kubernetes
├── service.yaml                    # Service Kubernetes
├── monitoring-ingress-alb.yaml     # Ingress para monitoramento
├── prometheus-grafana-values.yaml  # Values do Helm Chart
├── ebs-csi-storageclass.yaml       # StorageClass GP3
├── inst-aws-alb-controller.sh      # Script instalação ALB Controller
├── inst-ebs-csi-driver.sh          # Script instalação EBS CSI
├── inst-prometheus-grafana.sh      # Script instalação Prometheus/Grafana
├── apply-subnet-tags.sh            # Script aplicação de tags
├── a-verify-subnet-tags.sh         # Script verificação de tags
├── README_AWS_LB_CONTROLLER.md     # Doc ALB Controller
└── README_PROMETHEUS_GRAFANA.md    # Doc Prometheus/Grafana
```

## 📚 Documentação Adicional

- [AWS Load Balancer Controller](README_AWS_LB_CONTROLLER.md) - Guia completo de instalação e configuração
- [Prometheus e Grafana](README_PROMETHEUS_GRAFANA.md) - Instalação e uso do stack de monitoramento
- [GitHub Actions Pipeline](.github/workflows/README.md) - Documentação do pipeline CI/CD
- [Plano de Instalação](PLANO_INSTALACAO_AWS_LB_CONTROLLER.md) - Plano detalhado de instalação

## 🔍 Troubleshooting

### Problemas Comuns

#### 1. Pods em Pending

```bash
# Verificar eventos do pod
kubectl describe pod <pod-name> -n <namespace>

# Verificar PVCs
kubectl get pvc -n <namespace>

# Verificar StorageClass
kubectl get storageclass
```

#### 2. ALB não é criado

```bash
# Verificar logs do ALB Controller
kubectl logs -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller

# Verificar eventos do Ingress
kubectl describe ingress <ingress-name> -n <namespace>

# Verificar tags das subnets
./a-verify-subnet-tags.sh us-east-1
```

#### 3. Erros de IAM/IRSA

```bash
# Verificar ServiceAccount
kubectl describe sa <service-account> -n <namespace>

# Verificar annotation IRSA
kubectl get sa <service-account> -n <namespace> -o yaml | grep eks.amazonaws.com/role-arn
```

#### 4. Prometheus não coleta métricas

```bash
# Verificar ServiceMonitor
kubectl get servicemonitor -A

# Verificar targets no Prometheus
# Acesse Prometheus → Status → Targets
```

### Comandos Úteis

```bash
# Ver todos os recursos
kubectl get all -A

# Ver logs da aplicação
kubectl logs -n default -l app=hostip-app --tail=100

# Verificar status do deployment
kubectl rollout status deployment/hostip-app -n default

# Escalar aplicação
kubectl scale deployment hostip-app --replicas=5 -n default

# Verificar ingress
kubectl get ingress -A

# Verificar volumes persistentes
kubectl get pv
kubectl get pvc -A
```

## 🛠️ Desenvolvimento

### Build Local

```bash
# Criar ambiente virtual
python3 -m venv venv
source venv/bin/activate  # Linux/Mac
# ou
venv\Scripts\activate  # Windows

# Instalar dependências
pip install -r requirements.txt

# Executar localmente
python app.py
```

### Testar Localmente

```bash
# Health check
curl http://localhost:8080/health

# Métricas
curl http://localhost:8080/metrics

# Página principal
curl http://localhost:8080
```

## 🔐 Segurança

- ⚠️ **Altere as credenciais padrão do Grafana** em produção
- ⚠️ **Use HTTPS** para serviços expostos publicamente
- ⚠️ **Configure Network Policies** para restringir tráfego
- ⚠️ **Revise as IAM Policies** e use o princípio do menor privilégio
- ⚠️ **Habilite encriptação** nos volumes EBS

## 📝 Licença

Este projeto é fornecido como exemplo educacional. Ajuste conforme necessário para seu ambiente de produção.

## 👥 Contribuindo

1. Fork o projeto
2. Crie uma branch para sua feature (`git checkout -b feature/AmazingFeature`)
3. Commit suas mudanças (`git commit -m 'Add some AmazingFeature'`)
4. Push para a branch (`git push origin feature/AmazingFeature`)
5. Abra um Pull Request

## 📧 Contato

Para dúvidas ou sugestões, abra uma issue no repositório.

---

**Desenvolvido com ❤️ para demonstrar uma stack completa de Kubernetes na AWS**

# Plano de Instalação - AWS Load Balancer Controller no EKS

## Visão Geral

Este documento descreve o plano completo para instalar e configurar o AWS Load Balancer Controller no cluster EKS `eks-demo-cluster`. O AWS Load Balancer Controller é um controlador Kubernetes que gerencia automaticamente os Application Load Balancers (ALB) e Network Load Balancers (NLB) da AWS.

## Pré-requisitos

### 1. Verificações Iniciais

- [ ] Cluster EKS `eks-demo-cluster` criado e funcionando
- [ ] `kubectl` configurado e conectado ao cluster
- [ ] `aws-cli` instalado e configurado
- [ ] `helm` instalado (versão 3.x ou superior)
- [ ] Permissões de administrador no cluster EKS
- [ ] Acesso AWS com permissões para criar recursos ELB/ALB/NLB

### 2. Verificar Conexão com o Cluster

```bash
# Verificar contexto do kubectl
kubectl config current-context

# Verificar se está conectado ao cluster correto
kubectl cluster-info

# Verificar nodes do cluster
kubectl get nodes
```

### 3. Verificar Subnets do EKS

As subnets do EKS devem ter as seguintes tags:
- **Subnets públicas** (para ALB internet-facing):
  - `kubernetes.io/role/elb = 1`
  
- **Subnets privadas** (para ALB internal):
  - `kubernetes.io/role/internal-elb = 1`

```bash
# Listar subnets do cluster
aws eks describe-cluster --name eks-demo-cluster --query 'cluster.resourcesVpcConfig.subnetIds' --output table

# Verificar tags das subnets
aws ec2 describe-subnets --subnet-ids <subnet-id-1> <subnet-id-2> --query 'Subnets[*].[SubnetId,Tags]' --output table
```

## Passo 1: Criar IAM Policy para o AWS Load Balancer Controller

### 1.1 Baixar a IAM Policy Oficial

```bash
# Criar diretório para políticas IAM
mkdir -p release/iam-policies

# Baixar a política IAM oficial do AWS Load Balancer Controller
curl -o release/iam-policies/iam-policy.json \
  https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v2.7.0/docs/install/iam_policy.json
```

### 1.2 Criar a IAM Policy na AWS

```bash
# Definir variáveis
POLICY_NAME="AWSLoadBalancerControllerIAMPolicy"
CLUSTER_NAME="eks-demo-cluster"
AWS_REGION="us-east-1"  # Ajustar conforme sua região

# Criar a política IAM
aws iam create-policy \
    --policy-name $POLICY_NAME \
    --policy-document file://release/iam-policies/iam-policy.json \
    --region $AWS_REGION

# Anotar o ARN da política criada (será necessário no próximo passo)
# Exemplo de saída: arn:aws:iam::ACCOUNT_ID:policy/AWSLoadBalancerControllerIAMPolicy
```

**Nota:** Anote o ARN da política criada. Você precisará dele no próximo passo.

## Passo 2: Criar IAM Role e ServiceAccount

### 2.1 Criar IAM Role usando IRSA (IAM Roles for Service Accounts)

```bash
# Obter o OIDC Provider do cluster
export CLUSTER_NAME="eks-demo-cluster"
export AWS_REGION="us-east-1"  # Ajustar conforme sua região

# Obter o OIDC issuer URL
aws eks describe-cluster --name $CLUSTER_NAME --query "cluster.identity.oidc.issuer" --output text

# Extrair o OIDC ID (parte após o último /)
export OIDC_ID=$(aws eks describe-cluster --name $CLUSTER_NAME --query "cluster.identity.oidc.issuer" --output text | sed -e "s/^https:\/\///")

# Verificar se o OIDC provider já existe
aws iam list-open-id-connect-providers | grep $OIDC_ID

# Se não existir, criar o OIDC provider (geralmente já existe quando o cluster é criado)
# aws iam create-open-id-connect-provider \
#   --url https://$OIDC_ID \
#   --client-id-list sts.amazonaws.com \
#   --thumbprint-list <thumbprint>
```

### 2.2 Criar Trust Policy para o IAM Role

Criar arquivo `release/iam-policies/trust-policy.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::ACCOUNT_ID:oidc-provider/oidc.eks.REGION.amazonaws.com/id/OIDC_ID"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "oidc.eks.REGION.amazonaws.com/id/OIDC_ID:sub": "system:serviceaccount:kube-system:aws-load-balancer-controller",
          "oidc.eks.REGION.amazonaws.com/id/OIDC_ID:aud": "sts.amazonaws.com"
        }
      }
    }
  ]
}
```

**Substituir:**
- `ACCOUNT_ID`: Seu Account ID da AWS
- `REGION`: Sua região AWS (ex: us-east-1)
- `OIDC_ID`: O ID do OIDC provider obtido no passo anterior

### 2.3 Criar o IAM Role

```bash
# Definir variáveis
export ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
export OIDC_ID=$(aws eks describe-cluster --name $CLUSTER_NAME --query "cluster.identity.oidc.issuer" --output text | sed -e "s/^https:\/\///")
export ROLE_NAME="AmazonEKSLoadBalancerControllerRole"

# Criar o IAM Role
aws iam create-role \
  --role-name $ROLE_NAME \
  --assume-role-policy-document file://release/iam-policies/trust-policy.json

# Anexar a política ao role
aws iam attach-role-policy \
  --role-name $ROLE_NAME \
  --policy-arn arn:aws:iam::${ACCOUNT_ID}:policy/AWSLoadBalancerControllerIAMPolicy
```

## Passo 3: Instalar o AWS Load Balancer Controller via Helm

### 3.1 Adicionar o Repositório Helm

```bash
# Adicionar o repositório EKS
helm repo add eks https://aws.github.io/eks-charts

# Atualizar os repositórios
helm repo update
```

### 3.2 Instalar o AWS Load Balancer Controller

```bash
# Definir variáveis
export CLUSTER_NAME="eks-demo-cluster"
export AWS_REGION="us-east-1"  # Ajustar conforme sua região
export ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

# Instalar o controller
helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=$CLUSTER_NAME \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set region=$AWS_REGION \
  --set vpcId=$(aws eks describe-cluster --name $CLUSTER_NAME --query "cluster.resourcesVpcConfig.vpcId" --output text)
```

### 3.3 Criar o ServiceAccount com anotação do IAM Role

Antes de instalar via Helm, criar o ServiceAccount manualmente:

```bash
# Criar o ServiceAccount com anotação do IAM Role
kubectl create serviceaccount aws-load-balancer-controller -n kube-system

# Anotar o ServiceAccount com o ARN do IAM Role
kubectl annotate serviceaccount aws-load-balancer-controller \
  -n kube-system \
  eks.amazonaws.com/role-arn=arn:aws:iam::${ACCOUNT_ID}:role/AmazonEKSLoadBalancerControllerRole
```

**OU** usar o arquivo YAML fornecido em `release/aws-load-balancer-controller-serviceaccount.yaml`

## Passo 4: Verificar a Instalação

### 4.1 Verificar o Pod do Controller

```bash
# Verificar se o pod está rodando
kubectl get pods -n kube-system | grep aws-load-balancer-controller

# Verificar logs do controller
kubectl logs -n kube-system deployment/aws-load-balancer-controller
```

### 4.2 Verificar o ServiceAccount

```bash
# Verificar o ServiceAccount
kubectl describe serviceaccount aws-load-balancer-controller -n kube-system

# Verificar se a anotação do IAM Role está presente
kubectl get serviceaccount aws-load-balancer-controller -n kube-system -o yaml | grep eks.amazonaws.com/role-arn
```

## Passo 5: Configurar o IngressClass

### 5.1 Criar o IngressClass

O AWS Load Balancer Controller requer um IngressClass. Criar o arquivo `release/aws-load-balancer-controller-ingressclass.yaml`:

```yaml
apiVersion: networking.k8s.io/v1
kind: IngressClass
metadata:
  name: alb
spec:
  controller: ingress.k8s.aws/alb
```

Aplicar:

```bash
kubectl apply -f release/aws-load-balancer-controller-ingressclass.yaml
```

## Passo 6: Testar a Instalação

### 6.1 Aplicar o Ingress Existente

O arquivo `release/microservice-ingress-alb.yaml` já está configurado para usar o AWS Load Balancer Controller.

```bash
# Aplicar o Ingress (após ajustar o hostname se necessário)
kubectl apply -f release/microservice-ingress-alb.yaml

# Verificar o status do Ingress
kubectl describe ingress microservices-ingress

# Verificar se o ALB foi criado
kubectl get ingress microservices-ingress -o yaml
```

### 6.2 Verificar o ALB na AWS

```bash
# Listar ALBs criados
aws elbv2 describe-load-balancers --query 'LoadBalancers[?contains(LoadBalancerName, `k8s`)].{Name:LoadBalancerName,DNS:DNSName,State:State.Code}' --output table

# Obter o DNS do ALB do Ingress
kubectl get ingress microservices-ingress -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
```

## Passo 7: Configurações Adicionais (Opcional)

### 7.1 Configurar HTTPS/SSL

Para habilitar HTTPS:

1. Criar ou importar um certificado SSL no AWS Certificate Manager (ACM)
2. Obter o ARN do certificado
3. Editar `release/microservice-ingress-alb.yaml` e descomentar as linhas de HTTPS
4. Substituir o ARN do certificado

### 7.2 Configurar Subnets Específicas

Se necessário usar subnets específicas, adicionar anotação no Ingress:

```yaml
alb.ingress.kubernetes.io/subnets: subnet-12345,subnet-67890
```

### 7.3 Configurar Security Groups

O controller criará automaticamente um Security Group, mas você pode especificar um existente:

```yaml
alb.ingress.kubernetes.io/security-groups: sg-12345
```

## Troubleshooting

### Problema: Pod não inicia

```bash
# Verificar eventos
kubectl describe pod -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller

# Verificar logs
kubectl logs -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller
```

### Problema: Erro de permissões IAM

- Verificar se o IAM Role está anotado corretamente no ServiceAccount
- Verificar se a política IAM está anexada ao Role
- Verificar logs do controller para erros específicos

### Problema: ALB não é criado

- Verificar se as subnets têm as tags corretas
- Verificar se o IngressClass está criado
- Verificar logs do controller
- Verificar se o Ingress tem a anotação `ingressClassName: alb`

### Problema: Erro "failed to get VPC"

- Verificar se o VPC ID está correto na instalação do Helm
- Verificar permissões para descrever recursos VPC

## Comandos Úteis

```bash
# Atualizar o controller
helm upgrade aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=$CLUSTER_NAME \
  --set serviceAccount.name=aws-load-balancer-controller

# Desinstalar o controller
helm uninstall aws-load-balancer-controller -n kube-system

# Verificar versão instalada
helm list -n kube-system | grep aws-load-balancer-controller

# Verificar eventos do Ingress
kubectl get events --field-selector involvedObject.name=microservices-ingress --sort-by='.lastTimestamp'
```

## Referências

- [Documentação Oficial AWS Load Balancer Controller](https://kubernetes-sigs.github.io/aws-load-balancer-controller/)
- [Guia de Instalação](https://kubernetes-sigs.github.io/aws-load-balancer-controller/v2.7/guide/installation/)
- [Anotações do Ingress](https://kubernetes-sigs.github.io/aws-load-balancer-controller/v2.7/guide/ingress/annotations/)

## Checklist Final

- [ ] IAM Policy criada
- [ ] IAM Role criado e anexado à política
- [ ] OIDC Provider configurado
- [ ] ServiceAccount criado com anotação do IAM Role
- [ ] AWS Load Balancer Controller instalado via Helm
- [ ] Pod do controller rodando sem erros
- [ ] IngressClass criado
- [ ] Ingress aplicado e funcionando
- [ ] ALB criado na AWS
- [ ] DNS do ALB acessível
- [ ] Aplicação respondendo corretamente

---

**Data de Criação:** $(date)
**Cluster:** eks-demo-cluster
**Versão do Controller:** v2.7.0 (verificar versão mais recente)


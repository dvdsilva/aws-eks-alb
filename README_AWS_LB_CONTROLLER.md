# AWS Load Balancer Controller - Guia Rápido

## Visão Geral

Este diretório contém todos os arquivos necessários para instalar o AWS Load Balancer Controller no cluster EKS `eks-demo-cluster`.

## Arquivos Incluídos

- **PLANO_INSTALACAO_AWS_LB_CONTROLLER.md** - Documentação completa passo a passo
- **install-aws-lb-controller.sh** - Script automatizado de instalação
- **aws-load-balancer-controller-serviceaccount.yaml** - ServiceAccount com IAM Role
- **aws-load-balancer-controller-ingressclass.yaml** - IngressClass para ALB
- **microservice-ingress-alb.yaml** - Ingress já configurado para usar o controller
- **iam-policies/trust-policy.json** - Trust policy para IAM Role

## Instalação Rápida

### Opção 1: Script Automatizado (Recomendado)

```bash
# 1. Navegar para o diretório release
cd release

# 2. Executar o script (ajustar região se necessário)
./install-aws-lb-controller.sh us-east-1

# 3. Aplicar o Ingress
kubectl apply -f microservice-ingress-alb.yaml
```

### Opção 2: Instalação Manual

Seguir os passos detalhados em `PLANO_INSTALACAO_AWS_LB_CONTROLLER.md`

## Pré-requisitos

- Cluster EKS `eks-demo-cluster` funcionando
- `kubectl` configurado e conectado ao cluster
- `aws-cli` instalado e configurado
- `helm` instalado (versão 3.x+)
- Permissões AWS adequadas

## Verificação Pós-Instalação

```bash
# Verificar pod do controller
kubectl get pods -n kube-system | grep aws-load-balancer-controller

# Verificar logs
kubectl logs -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller

# Verificar Ingress
kubectl get ingress

# Obter DNS do ALB
kubectl get ingress microservices-ingress -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
```

## Configuração do Ingress

O arquivo `microservice-ingress-alb.yaml` já está configurado, mas você precisa:

1. **Ajustar o hostname** (linha 44):
   ```yaml
   - host: microservices.example.com  # ALTERAR para seu domínio
   ```

2. **Configurar HTTPS** (opcional):
   - Criar certificado no ACM
   - Descomentar linhas 38-40
   - Substituir o ARN do certificado

## Troubleshooting

Consulte a seção "Troubleshooting" em `PLANO_INSTALACAO_AWS_LB_CONTROLLER.md`

## Referências

- [Documentação Oficial](https://kubernetes-sigs.github.io/aws-load-balancer-controller/)
- [Anotações do Ingress](https://kubernetes-sigs.github.io/aws-load-balancer-controller/v2.7/guide/ingress/annotations/)


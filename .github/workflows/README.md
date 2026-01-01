# GitHub Actions Workflow - Deploy to AWS EKS

Este workflow automatiza o processo completo de build e deploy da aplicação para o cluster AWS EKS.

## Fluxo de Execução

O pipeline executa os seguintes passos na ordem:

1. **Build da Imagem Docker**
   - Constrói a imagem a partir do Dockerfile
   - Cria tags: `$GITHUB_SHA` e `latest`

2. **Push para AWS ECR**
   - Faz login no ECR
   - Faz push das imagens com ambas as tags

3. **Configuração do Ambiente**
   - Configura credenciais AWS
   - Configura kubectl para o cluster EKS
   - Instala dependências (kubectl, Helm)

4. **Aplicação de Scripts de Infraestrutura**
   - `apply-subnet-tags.sh` - Aplica tags nas subnets
   - `inst-aws-alb-controller.sh` - Instala AWS Load Balancer Controller
   - `inst-ebs-csi-driver.sh` - Instala EBS CSI Driver
   - `inst-prometheus-grafana.sh` - Instala Prometheus e Grafana

5. **Deploy da Aplicação**
   - Atualiza o deployment.yaml com a nova imagem
   - Aplica deployment.yaml e service.yaml
   - Verifica o status do deployment

## Pré-requisitos

### Secrets do GitHub

Configure os seguintes secrets no repositório GitHub:

1. **AWS_ACCESS_KEY_ID**: Chave de acesso AWS com permissões para:
   - ECR (push/pull de imagens)
   - EKS (update-kubeconfig, describe-cluster)
   - EC2 (tagging de subnets)
   - IAM (criação de roles e policies)

2. **AWS_SECRET_ACCESS_KEY**: Chave secreta correspondente

### Configuração do ECR

Certifique-se de que o repositório ECR existe:

```bash
aws ecr create-repository --repository-name echo-flask --region us-east-1
```

### Configuração do Cluster EKS

O cluster EKS deve estar criado e acessível. O workflow assume:
- Nome do cluster: `eks-demo-cluster`
- Região padrão: `us-east-1` (configurável via workflow_dispatch)

## Como Usar

### Execução Automática

O workflow é executado automaticamente quando há push para as branches:
- `main`
- `master`

### Execução Manual

1. Vá para a aba **Actions** no GitHub
2. Selecione o workflow **Deploy to AWS EKS**
3. Clique em **Run workflow**
4. Selecione a região AWS desejada
5. Clique em **Run workflow**

## Variáveis de Ambiente

O workflow usa as seguintes variáveis:

- `AWS_REGION`: Região AWS (padrão: us-east-1)
- `CLUSTER_NAME`: Nome do cluster EKS (eks-demo-cluster)
- `ECR_REPOSITORY`: Nome do repositório ECR (echo-flask)
- `IMAGE_TAG`: Tag da imagem (GITHUB_SHA)

## Personalização

Para alterar o nome do cluster ou repositório ECR, edite as variáveis no arquivo `.github/workflows/deploy.yml`:

```yaml
env:
  CLUSTER_NAME: seu-cluster-name
  ECR_REPOSITORY: seu-repositorio
```

## Troubleshooting

### Erro de autenticação AWS
- Verifique se os secrets `AWS_ACCESS_KEY_ID` e `AWS_SECRET_ACCESS_KEY` estão configurados corretamente
- Verifique se as credenciais têm as permissões necessárias

### Erro ao fazer push para ECR
- Verifique se o repositório ECR existe
- Verifique se a política IAM permite push/pull

### Erro ao conectar ao cluster
- Verifique se o cluster EKS existe e está acessível
- Verifique se o nome do cluster está correto
- Verifique se as credenciais AWS têm permissão para `eks:DescribeCluster`

### Scripts falhando
- Verifique os logs do workflow para identificar qual script falhou
- Alguns scripts podem precisar de ajustes para execução não-interativa

## Notas Importantes

- O workflow assume que o cluster EKS já está criado
- Os scripts de instalação são idempotentes (podem ser executados múltiplas vezes)
- A imagem é sempre atualizada no deployment, mesmo que seja a mesma versão
- O workflow não deleta recursos existentes, apenas atualiza ou cria novos


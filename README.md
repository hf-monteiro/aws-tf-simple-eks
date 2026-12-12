# AWS Simple EKS Environment

[![CI](https://github.com/hf-monteiro/aws-tf-simple-eks/actions/workflows/ci.yml/badge.svg)](https://github.com/hf-monteiro/aws-tf-simple-eks/actions/workflows/ci.yml)

Terraform lab for an EKS environment on AWS, built from the [`infra-modules`](https://github.com/hf-monteiro/infra-modules) modules at tag `v1.0.0`. Terraform creates the VPC, the EKS cluster with a managed node group and OIDC, IAM roles for service accounts, Aurora MySQL, ECR, EFS, S3 and VPC endpoints. The repository also holds Kubernetes manifests for ArgoCD, ExternalDNS, Karpenter and an EFS StorageClass; those assume the matching controllers are already installed in the cluster.

## Architecture

```mermaid
flowchart TD
    subgraph VPC["VPC 172.55.0.0/16 (public + private subnets across 3 AZs)"]
        subgraph Public["Public Subnets"]
            NAT["NAT Gateway"]
            EFS_MT["EFS Mount Targets\n(1a · 1b · 1c)"]
        end

        subgraph Private["Private Subnets"]
            subgraph EKS["EKS Cluster"]
                NODES["Managed Node Group\n(t3.2xlarge, 1–5 nodes)"]
                K8S["Manifests in this repo:\nArgoCD services + ingress\nExternalDNS · Karpenter\nEFS StorageClass"]
            end
            RDS["Aurora MySQL\n(one per mysql-dbs entry)"]
        end

        EP_S3["VPC Endpoint\nS3 (Gateway)"]
        EP_SM["VPC Endpoint\nSecrets Manager (Interface)"]
    end

    DEV["Developer / CI\n(your IP + listed CIDRs)"] -- "kubectl / public API endpoint" --> EKS
    EKS -- "pull images" --> ECR["ECR\nweb-service\nfrontend-api\nbackend-api"]
    EKS -- "read secrets (IRSA)" --> EP_SM --> SM["Secrets Manager"]
    EKS -- "object storage" --> EP_S3 --> S3["S3 website buckets\nexp-back-app · exp-front-app"]
    EKS -- "persistent volumes" --> EFS["EFS\nShared File System"]
    NODES -- "MySQL 3306" --> RDS
    EFS_MT --- EFS
```

## What Terraform creates

- **Network:** VPC from `exp-vpc` with EKS subnet tags, an S3 gateway endpoint on the private route table, and a Secrets Manager interface endpoint.
- **EKS:** cluster from `exp-eks` with a managed node group in the private subnets. The API endpoint is public and restricted to your current IP (looked up from `ifconfig.co` at plan time) plus placeholder CIDRs in `eks.tf`.
- **IAM:** `oid-role` and `sm-role` (Secrets Manager read access to `exp-infra-secrets`), and an `external-secrets` IRSA role (`terraform-aws-modules/iam` v6) for the `external-secrets:external-secrets` service account, limited to the `exp-infra-secrets` secret.
- **Data:** one Aurora MySQL cluster per entry in `mysql-dbs` (from `exp-rds-mysql`, with the master password managed by AWS), with a security group allowing MySQL from the EKS cluster security group.
- **Storage:** three ECR repositories, an EFS file system with mount targets in the three public subnets, and two S3 buckets from `exp-s3-website`, which are public-read website buckets.

Terraform does not install ArgoCD, External Secrets Operator, ExternalDNS, Karpenter, the AWS Load Balancer Controller or the EFS CSI driver. `ebs-csi-policy.json` and `argo/iam_policy.json` are reference policies and are not used by the Terraform code. `karpenter/provisioner.yml` uses the Karpenter v1 API (`NodePool` and `EC2NodeClass`); it expects a `KarpenterNodeRole-<cluster>` IAM role and subnets and security groups tagged `karpenter.sh/discovery: <cluster>`, which this Terraform does not create.

## Repository Structure

```
├── eks.tf              # EKS cluster module + IAM roles (oid-role, sm-role, external-secrets)
├── vpc.tf              # VPC module + S3 and Secrets Manager VPC endpoints
├── databases.tf        # DB subnet group, MySQL security group, Aurora MySQL module per service
├── ecr.tf              # ECR repositories (web-service, frontend-api, backend-api)
├── efs.tf              # EFS file system, file system policy, mount targets
├── s3.tf               # S3 website buckets (exp-back-app, exp-front-app)
├── data.tf             # Your IP, Secrets Manager secret, IAM policy documents
├── main.tf             # Partial S3 backend (configured at init)
├── provider.tf         # Terraform and provider versions, AWS provider
├── vars.tf             # Input variables
├── dev.tfvars          # Dev environment values
├── storageclass.yml    # Kubernetes StorageClass for EFS
├── ebs-csi-policy.json # EBS CSI driver IAM policy (reference)
├── add-ons/
│   └── external-dns.yml     # ExternalDNS service account, RBAC and deployment
├── argo/
│   ├── argoingress.yml      # ALB ingress for ArgoCD (UI + gRPC)
│   ├── argogrpc.yml         # ArgoCD gRPC service
│   ├── argoui.yml           # ArgoCD UI service
│   └── iam_policy.json      # IAM policy (reference)
└── karpenter/
    └── provisioner.yml      # Karpenter v1 NodePool + EC2NodeClass
```

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) 1.5 or later
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) configured
- [kubectl](https://kubernetes.io/docs/tasks/tools/) installed
- An S3 bucket for Terraform remote state
- A Secrets Manager secret named `exp-infra-secrets` holding a JSON key `<service>_rds_username` for each `mysql-dbs` entry (for example `exp_rds_username`)

## Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `env` | `dev` | Deployment environment |
| `cidr` | `172.55.0.0/16` | VPC CIDR block |
| `vpc-name` | `eks-cluster` | VPC name |
| `cluster-name` | `eks-cluster` | EKS cluster name |
| `k8s` | `true` | Adds the EKS subnet tags in the VPC module |
| `mysql-dbs` | none | Map of Aurora MySQL clusters: `service`, `engine-version`, `database-name`, `snapshot-mode`, optional `snapshot-id`, `instance-class` |

`dev.tfvars` sets `cluster-name`, `vpc-name` and one `mysql-dbs` entry.

## Usage

```shell
terraform init \
  -backend-config="bucket=<state-bucket>" \
  -backend-config="key=eks/terraform.tfstate" \
  -backend-config="region=us-east-1"
terraform plan -var-file=dev.tfvars
terraform apply -var-file=dev.tfvars
```

After the cluster is up, configure `kubectl`:

```shell
aws eks update-kubeconfig --name <cluster-name> --region us-east-1
```

Install the controllers the manifests depend on (EFS CSI driver, AWS Load Balancer Controller, ArgoCD in the `exp-argocd` namespace, Karpenter 1.x), then apply the manifests. The Karpenter file uses `${CLUSTER_NAME}`, so render it with `envsubst` first:

```shell
kubectl apply -f storageclass.yml
kubectl apply -f argo/
kubectl apply -f add-ons/
CLUSTER_NAME=<cluster-name> envsubst < karpenter/provisioner.yml | kubectl apply -f -
```

## License

Released under the [MIT License](LICENSE).

# Infrastructure as Code avec Terraform

> **Statut de la stack** : Configuration déclarée (provisioning non testé / accès VM non validés)  
> **Fichiers sources** : [`terraform/`](../terraform/)

---

## 1. Fournisseur et Architecture Cible

**Fichier source** : [`terraform/main.tf`](../terraform/main.tf) · [`terraform/variables.tf`](../terraform/variables.tf)

| Paramètre | Valeur |
|---|---|
| **Cloud Provider** | AWS (HashiCorp provider `~> 5.0`) |
| **Terraform version minimale** | `>= 1.6` |
| **Région** | `eu-west-3` (Paris) |
| **Zone de disponibilité** | `eu-west-3a` |
| **Clé SSH** | `kubequest-epitech-group-07` |

### Ressources déclarées

| Type de ressource | Nom logique | Description |
|---|---|---|
| `aws_vpc` | `main` | VPC principal `kubequest-vpc` |
| `aws_internet_gateway` | `main` | Gateway Internet `kubequest-igw` |
| `aws_subnet` | `public` | Sous-réseau public `kubequest-subnet-public` |
| `aws_subnet` | `private` | Sous-réseau privé `kubequest-subnet-private` |
| `aws_route_table` | `public` | Route table publique avec route `0.0.0.0/0 → IGW` |
| `aws_route_table_association` | `public` | Association subnet public ↔ route table |
| `aws_eip` | `ingress` | Elastic IP statique attachée à `vm_ingress` |
| `aws_instance` | `vm_ingress` | Instance gateway (bastion SSH + reverse proxy) |
| `aws_instance` | `kube_master` | Instance master Kubernetes |
| `aws_instance` | `kube_worker` | Instance worker Kubernetes |
| `aws_instance` | `vm_monitoring` | Instance dédiée à l'observabilité |
| `aws_security_group` | `vm_ingress` | SG gateway |
| `aws_security_group` | `k8s_master` | SG master K8s |
| `aws_security_group` | `k8s_worker` | SG worker K8s |
| `aws_security_group` | `monitoring` | SG monitoring |

---

## 2. Inventaire des Ressources Déclarées

### Instances EC2

**Fichier source** : [`terraform/instances.tf`](../terraform/instances.tf)

| Nom (tag) | Ressource Terraform | Type instance | Stockage root | Subnet | SG associé | Rôle |
|---|---|---|---|---|---|---|
| `vm-ingress` | `aws_instance.vm_ingress` | `t3.small` | 20 GB gp3 | Public (`10.1.1.0/24`) | `vm_ingress` | Bastion SSH / point d'entrée public — EIP statique |
| `kube-1` | `aws_instance.kube_master` | `t3.medium` | 30 GB gp3 | Privé (`10.1.21.0/24`) | `k8s_master` | Master Kubernetes (Control Plane) |
| `kube-2` | `aws_instance.kube_worker` | `t3.medium` | 30 GB gp3 | Privé (`10.1.21.0/24`) | `k8s_worker` | Worker Kubernetes |
| `vm-monitoring` | `aws_instance.vm_monitoring` | `t3.small` | 20 GB gp3 | Privé (`10.1.21.0/24`) | `monitoring` | Observabilité (Prometheus, Grafana, Loki) |

> Toutes les instances utilisent l'AMI `al2023-ami-*-x86_64` (Amazon Linux 2023, filtrée dynamiquement via `data "aws_ami"`).

### Réseau

**Fichier source** : [`terraform/vpc.tf`](../terraform/vpc.tf) · [`terraform/variables.tf`](../terraform/variables.tf)

| Ressource | Nom | CIDR / Valeur |
|---|---|---|
| VPC | `kubequest-vpc` | `10.1.0.0/16` |
| Subnet public | `kubequest-subnet-public` | `10.1.1.0/24` — `map_public_ip_on_launch: true` |
| Subnet privé | `kubequest-subnet-private` | `10.1.21.0/24` |
| Internet Gateway | `kubequest-igw` | Attachée au VPC |
| Route table publique | `kubequest-rt-public` | `0.0.0.0/0 → kubequest-igw` |
| Elastic IP | `kubequest-eip-ingress` | IP publique statique → `vm_ingress` |

### Security Groups

**Fichier source** : [`terraform/security.tf`](../terraform/security.tf)

#### `kubequest-sg-ingress` (vm-ingress)

| Direction | Port | Protocole | Source | Description |
|---|---|---|---|---|
| Ingress | 22 | TCP | `0.0.0.0/0` | SSH public |
| Ingress | 80 | TCP | `0.0.0.0/0` | HTTP public |
| Ingress | 443 | TCP | `0.0.0.0/0` | HTTPS public |
| Egress | Tout | Tout | `0.0.0.0/0` | — |

#### `kubequest-sg-k8s-master` (kube-1)

| Direction | Port | Protocole | Source | Description |
|---|---|---|---|---|
| Ingress | 22 | TCP | SG `vm_ingress` | SSH via bastion |
| Ingress | 6443 | TCP | `10.1.0.0/16` (VPC) | Kubernetes API server |
| Ingress | 2379–2380 | TCP | `10.1.21.0/24` | etcd |
| Ingress | 10250–10255 | TCP | `10.1.21.0/24` | kubelet + metrics |
| Ingress | 30000–32767 | TCP | `0.0.0.0/0` | NodePort services |
| Ingress | 4789 | UDP | `10.1.21.0/24` | Calico VXLAN |
| Egress | Tout | Tout | `0.0.0.0/0` | — |

#### `kubequest-sg-k8s-worker` (kube-2)

| Direction | Port | Protocole | Source | Description |
|---|---|---|---|---|
| Ingress | 22 | TCP | SG `vm_ingress` | SSH via bastion |
| Ingress | 10250–10255 | TCP | `10.1.21.0/24` | kubelet + metrics |
| Ingress | 30000–32767 | TCP | `0.0.0.0/0` | NodePort services |
| Ingress | 4789 | UDP | `10.1.21.0/24` | Calico VXLAN |
| Egress | Tout | Tout | `0.0.0.0/0` | — |

#### `kubequest-sg-monitoring` (vm-monitoring)

| Direction | Port | Protocole | Source | Description |
|---|---|---|---|---|
| Ingress | 22 | TCP | SG `vm_ingress` | SSH via bastion |
| Ingress | 3000 | TCP | `10.1.0.0/16` (VPC) | Grafana |
| Ingress | 9090 | TCP | `10.1.0.0/16` (VPC) | Prometheus |
| Ingress | 3100 | TCP | `10.1.0.0/16` (VPC) | Loki |
| Egress | Tout | Tout | `0.0.0.0/0` | — |

### Outputs déclarés

**Fichier source** : [`terraform/outputs.tf`](../terraform/outputs.tf)

| Output | Description |
|---|---|
| `vm_ingress_public_ip` | IP publique (EIP) de `vm-ingress` |
| `kube_master_private_ip` | IP privée de `kube-1` |
| `kube_worker_private_ip` | IP privée de `kube-2` |
| `vm_monitoring_private_ip` | IP privée de `vm-monitoring` |
| `ansible_inventory` | Inventaire Ansible généré dynamiquement à partir des IPs Terraform |

---

## 3. Schéma Réseau et Topologie

```mermaid
graph TB
    INTERNET(("Internet"))

    subgraph AWS["AWS — eu-west-3 (Paris) / eu-west-3a"]

        subgraph VPC["VPC kubequest-vpc — 10.1.0.0/16"]

            IGW["Internet Gateway\nkubequest-igw"]

            subgraph PUB["Subnet public — 10.1.1.0/24"]
                VM_INGRESS["vm-ingress\nt3.small / 20GB gp3\nEIP statique\nSG: sg-ingress\n:22 :80 :443"]
            end

            subgraph PRIV["Subnet privé — 10.1.21.0/24"]
                KUBE1["kube-1 (master)\nt3.medium / 30GB gp3\nSG: sg-k8s-master\n:6443 :2379-80 :10250-55\n:30000-32767 :4789/udp"]
                KUBE2["kube-2 (worker)\nt3.medium / 30GB gp3\nSG: sg-k8s-worker\n:10250-55\n:30000-32767 :4789/udp"]
                MON["vm-monitoring\nt3.small / 20GB gp3\nSG: sg-monitoring\n:3000 :9090 :3100"]
            end

        end

    end

    INTERNET -->|"HTTP :80\nHTTPS :443\nSSH :22"| VM_INGRESS
    INTERNET -->|"EIP"| VM_INGRESS
    VM_INGRESS -->|"ProxyJump SSH"| KUBE1
    VM_INGRESS -->|"ProxyJump SSH"| KUBE2
    VM_INGRESS -->|"ProxyJump SSH"| MON

    IGW <--> PUB

    KUBE1 <-->|"Calico VXLAN\nUDP 4789"| KUBE2
    KUBE1 <-->|"Calico VXLAN\nUDP 4789"| MON
    KUBE1 -->|"K8s API :6443\netcd :2379-80\nkubelet :10250-55"| KUBE2
    KUBE1 -->|"K8s API :6443\nkubelet :10250-55"| MON

    MON -->|"Scrape métriques\nVPC interne"| KUBE1
    MON -->|"Scrape métriques\nVPC interne"| KUBE2

    style VM_INGRESS fill:#e76f51,color:#fff
    style KUBE1 fill:#2a9d8f,color:#fff
    style KUBE2 fill:#2a9d8f,color:#fff
    style MON fill:#457b9d,color:#fff
    style PUB fill:#fff3e0
    style PRIV fill:#e8f4f8
```

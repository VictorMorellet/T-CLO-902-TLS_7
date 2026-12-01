# Automatisation avec Ansible

> **Rôle** : Provisioning des nœuds et initialisation du cluster K8s  
> **Fichiers sources** : [`ansible/deploy-k8s.yml`](../ansible/deploy-k8s.yml) · [`ansible/inventory.ini`](../ansible/inventory.ini)

---

## 1. Structure et Inventaire

**Fichier source** : [`ansible/inventory.ini`](../ansible/inventory.ini)

```ini
[gateway]
gateway-instance ansible_host=GATEWAY_IP_PLACEHOLDER

[master]
master-node ansible_host=10.0.7.74

[workers]
worker-node-1    ansible_host=10.0.7.77
monitoring-node  ansible_host=10.0.7.120

[all:vars]
ansible_user=ec2-user
ansible_ssh_common_args='-o ProxyJump=ec2-user@GATEWAY_IP_PLACEHOLDER -o StrictHostKeyChecking=no'
```

### Groupes de nœuds

| Groupe Ansible | Alias | IP | Rôle dans le cluster |
|---|---|---|---|
| `[gateway]` | `gateway-instance` | Dynamique (EIP AWS) | Bastion SSH — point d'entrée pour ProxyJump |
| `[master]` | `master-node` | `10.0.7.74` | Nœud master Kubernetes (Control Plane) |
| `[workers]` | `worker-node-1` | `10.0.7.77` | Nœud worker Kubernetes |
| `[workers]` | `monitoring-node` | `10.0.7.120` | Nœud worker dédié à l'observabilité (`role=monitoring`) |

> Tous les nœuds (`master` + `workers`) sont joints via ProxyJump sur le bastion gateway. La clé SSH utilisée est `ec2-user` avec `StrictHostKeyChecking=no`.

---

## 2. Playbooks et Tâches Exécutées

Le playbook `deploy-k8s.yml` est structuré en **4 phases** qui s'exécutent séquentiellement.

---

### Phase 1 — Préparation des nœuds

**Cibles** : `master` + `workers` (tous les nœuds K8s)

| # | Tâche | Action |
|---|---|---|
| 1 | Désactiver le swap | `swapoff -a` |
| 2 | Retirer le swap du fstab | `replace` dans `/etc/fstab` |
| 3 | Charger les modules réseau | `modprobe overlay`, `modprobe br_netfilter` |
| 4 | Configurer le routage réseau | `sysctl` : `bridge-nf-call-iptables=1`, `ip_forward=1` |
| 5 | Installer Containerd | `dnf install containerd` |
| 6 | Générer la config Containerd | `containerd config default > /etc/containerd/config.toml` |
| 6.1 | Forcer SystemdCgroup | Remplace `SystemdCgroup = false` → `true` dans `config.toml` |
| 6.2 | Activer et redémarrer Containerd | `systemctl enable --now containerd` |
| 7 | Ajouter le dépôt Kubernetes | Repo `https://pkgs.k8s.io/core:/stable:/v1.29/rpm/` |
| 7.1 | Installer les paquets K8s | `kubelet`, `kubeadm`, `kubectl` v1.29 |
| 7.2 | Activer Kubelet | `systemctl enable kubelet` |
| 8L | Installer les dépendances Longhorn | `iscsi-initiator-utils`, `nfs-utils`, `cryptsetup`, `util-linux` |
| 8L.1 | Activer le service iSCSI | `systemctl enable --now iscsid` |

---

### Phase 2 — Configuration du Master

**Cibles** : `master` uniquement (`10.0.7.74`)

| # | Tâche | Action |
|---|---|---|
| 8 | Initialiser le cluster K8s | `kubeadm init --pod-network-cidr=192.168.0.0/16` |
| 9 | Préparer le dossier kubeconfig | `mkdir /home/ec2-user/.kube` |
| 9.1 | Copier le kubeconfig | `cp /etc/kubernetes/admin.conf ~/.kube/config` |
| 10 | Attendre l'API K8s | `pause: 45s` |
| 10.1 | Installer Helm | Script officiel `get-helm-3` |
| 10.2 | Installer k9s | Binaire depuis GitHub releases (Linux amd64) |
| 11 | Installer Tigera Operator | `kubectl apply` — Calico v3.28.0 |
| 11.1 | Préparer la config Calico | VXLAN, BGP désactivé, MTU 1440, CIDR `192.168.0.0/16` |
| 11.2 | Appliquer la config Calico | `kubectl apply -f calico-custom.yaml` |
| 12 | Générer le token de join | `kubeadm token create --print-join-command` |
| 12.1 | Stocker le token en mémoire | `set_fact: join_command` |
| 13 | Créer le namespace ArgoCD | `kubectl create namespace argocd` (idempotent) |
| 13.0 | Untaint le master | `kubectl taint nodes --all node-role.kubernetes.io/control-plane-` |
| 13.1 | Ajouter le repo Helm ArgoCD | `helm repo add argo https://argoproj.github.io/argo-helm` |
| 13.2 | Copier values ArgoCD | Depuis `kube-config/infrastructure/argocd/values.yaml` |
| 13.3 | Installer ArgoCD | `helm upgrade --install argocd argo/argo-cd` |
| 13.4 | Configurer l'accès au dépôt Git | Secret `epitech-repo-auth` avec token GitHub |
| 13.5 | Ajouter le repo Helm Traefik | `helm repo add traefik https://traefik.github.io/charts` |
| 13.6 | Copier values Traefik | Depuis `kube-config/infrastructure/traefik/values.yaml` |
| 13.7 | Installer Traefik | `helm upgrade --install traefik traefik/traefik` |
| 13.8 | Attendre l'API ArgoCD | `pause: 15s` |
| 13.9 | Copier le manifest ArgoCD | `master-app.yaml` vers le home ec2-user |
| 14 | Déployer les applications GitOps | `kubectl apply -f master-app.yaml` |

---

### Phase 3 — Ajout des Workers

**Cibles** : `workers` (`10.0.7.77`, `10.0.7.120`)

| # | Tâche | Action |
|---|---|---|
| 15 | Joindre le cluster | `kubeadm join` avec le token généré en Phase 2 (idempotent via `creates: /etc/kubernetes/kubelet.conf`) |

---

### Phase 4 — Finalisation du cluster

**Cibles** : `master` (`10.0.7.74`)

| # | Tâche | Action |
|---|---|---|
| 16 | Attendre que les nœuds soient prêts | `kubectl wait --for=condition=Ready node --all --timeout=120s` |
| 17 | Labelliser le nœud monitoring | Résolution dynamique du nœud avec IP `10.0.7.120` → `kubectl label node … role=monitoring` |
| 18 | Récupérer le mot de passe ArgoCD | `kubectl get secret argocd-initial-admin-secret … | base64 -d` |
| 19 | Afficher le mot de passe ArgoCD | `debug: msg` |

---

## 3. Schéma du Workflow Ansible

```mermaid
flowchart TD
    CC["Nœud de contrôle\n(GitHub Actions Runner)"]

    CC -->|"SSH via ProxyJump\n(gateway EIP)"| GW

    subgraph GW["Bastion Gateway\n(EIP public)"]
        PROXY["ProxyJump SSH"]
    end

    PROXY -->|"Phase 1\nmaster + workers"| PREP

    subgraph PREP["Préparation — tous les nœuds K8s"]
        P1["① Désactivation swap\n② Modules overlay/br_netfilter\n③ Sysctl ip_forward\n④ Containerd + SystemdCgroup\n⑤ kubelet / kubeadm / kubectl v1.29\n⑥ iSCSI + NFS + cryptsetup (Longhorn)"]
    end

    PREP -->|"Phase 2\nmaster uniquement"| MASTER

    subgraph MASTER["Master — 10.0.7.74"]
        M1["kubeadm init\n(pod-network-cidr=192.168.0.0/16)"]
        M2["Helm + k9s"]
        M3["Calico v3.28\n(VXLAN, MTU 1440)"]
        M4["Token join Workers"]
        M5["ArgoCD\n(helm install)"]
        M6["Traefik\n(helm install)"]
        M7["kubectl apply master-app.yaml\n→ GitOps déclenché"]
        M1 --> M2 --> M3 --> M4 --> M5 --> M6 --> M7
    end

    MASTER -->|"Phase 3\nworkers uniquement"| WORKERS

    subgraph WORKERS["Workers — 10.0.7.77 · 10.0.7.120"]
        W1["kubeadm join\n(token Phase 2)"]
    end

    WORKERS -->|"Phase 4\nmaster uniquement"| FINAL

    subgraph FINAL["Finalisation — Master"]
        F1["kubectl wait nodes Ready"]
        F2["Label role=monitoring\nsur 10.0.7.120"]
        F3["Récupération + affichage\nmot de passe ArgoCD"]
        F1 --> F2 --> F3
    end

    MASTER -.->|"ArgoCD sync\n(post-deploy)"| ARGO

    subgraph ARGO["ArgoCD GitOps (automatique)"]
        A1["Longhorn 1.7.2"]
        A2["kube-prometheus-stack"]
        A3["loki-stack"]
        A4["opentelemetry-collector"]
        A5["Traefik (ingress)"]
        A6["App kubequest"]
    end
```

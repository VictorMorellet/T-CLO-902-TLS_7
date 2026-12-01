# Stockage et Partage Disque avec Longhorn

> **Cluster** : T-CLO-902-TLS_7 · **Longhorn version** : 1.7.2 · **Date** : 2026-05-28

---

## 1. Architecture Générale de Longhorn

### Vue d'ensemble

Longhorn est un système de stockage en blocs distribué, natif Kubernetes. Il transforme les disques locaux des nœuds en volumes persistants répliqués, accessibles via l'interface CSI standard.

Dans ce cluster, Longhorn est déployé via ArgoCD (GitOps) en tant qu'application Helm dans le namespace `longhorn-system`. Les deux nœuds workers Kubernetes (`10.0.7.77` et `10.0.7.120`) participent au plan de données — le master `10.0.7.74` n'héberge pas de stockage Longhorn. L'UI Longhorn est exposée via Traefik à l'adresse `longhorn.kubequesttls7.duckdns.org`.

### Composants principaux

| Composant | Rôle | Où tourne |
|---|---|---|
| **Longhorn Manager** | Orchestrateur principal, expose l'API Longhorn, surveille les volumes | DaemonSet sur chaque nœud |
| **CSI Plugin** | Interface entre Kubernetes et Longhorn (provisionner, attacher, monter) | DaemonSet + Deployment |
| **Instance Manager** | Processus qui héberge les engines et réplicas de volumes | Pod isolé par volume/nœud |
| **Longhorn Engine** | Processus qui gère la cohérence d'un volume, orchestre les écritures répliquées | 1 par volume actif |
| **Replica** | Copie physique des données d'un volume sur un nœud donné | 1 par nœud participant |
| **Longhorn UI** | Dashboard web de gestion des volumes, snapshots, backups — exposé via Ingress Traefik à `longhorn.kubequesttls7.duckdns.org` | Deployment dans `longhorn-system` |

### Schéma 1 — Architecture des composants

```mermaid
graph TB
    subgraph "Kubernetes Control Plane"
        KAPI["kube-apiserver"]
        CSI_Driver["CSI Driver\n(longhorn-csi-plugin)"]
        CSI_Provisioner["CSI Provisioner\n(external-provisioner)"]
    end

    subgraph "longhorn-system namespace"
        LH_Manager["Longhorn Manager\n(DaemonSet)"]
        LH_UI["Longhorn UI\n(Deployment)"]
    end

    subgraph "Node: kube-1 — 10.0.7.74 (Master) — 30 GB gp3"
        IM_M["Instance Manager\n(engine + replica)"]
        Engine_M["Longhorn Engine\n(volume frontend)"]
        Replica_M["Replica A\n/var/lib/longhorn"]
        Disk_M[("AWS EBS gp3\n30 GB")]
    end

    subgraph "Node: kube-2 — 10.0.7.77 (Worker) — 30 GB gp3"
        IM_W["Instance Manager\n(replica only)"]
        Replica_W["Replica B\n/var/lib/longhorn"]
        Disk_W[("AWS EBS gp3\n30 GB")]
    end

    subgraph "Application namespace (kubequest-app)"
        Pod["Pod applicatif\n(ex: MySQL DB)"]
    end

    KAPI -->|"Watch/Notify"| LH_Manager
    KAPI -->|"CSI calls"| CSI_Driver
    CSI_Driver -->|"Volume ops"| LH_Manager
    CSI_Provisioner -->|"CreateVolume"| LH_Manager

    LH_Manager -->|"Spawn/Monitor"| IM_M
    LH_Manager -->|"Spawn/Monitor"| IM_W

    IM_M --> Engine_M
    IM_M --> Replica_M
    IM_W --> Replica_W

    Engine_M -->|"iSCSI / tgt"| Pod
    Engine_M -->|"Sync réplication TCP"| Replica_W

    Replica_M --> Disk_M
    Replica_W --> Disk_W
```

---

## 2. Configuration Actuelle

### Déploiement — ArgoCD Application

**Fichier source** : [`kube-config/application/longhorn.yaml`](../kube-config/application/longhorn.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: longhorn
  namespace: argocd
spec:
  source:
    repoURL: https://charts.longhorn.io
    chart: longhorn
    targetRevision: 1.7.2
    helm:
      values: |
        defaultSettings:
          defaultReplicaCount: 2
        persistence:
          defaultClassIsDefault: true
        preUpgradeChecker:
          jobEnabled: false
        ingress:
          enabled: true
          ingressClassName: traefik
          host: longhorn.kubequesttls7.duckdns.org
  destination:
    namespace: longhorn-system
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

### Paramètres de configuration

| Paramètre | Valeur configurée | Source |
|---|---|---|
| **Version Helm** | `1.7.2` | `longhorn.yaml` |
| **Réplicas par défaut** | `2` | `defaultSettings.defaultReplicaCount` |
| **StorageClass par défaut** | Oui (`longhorn`) | `persistence.defaultClassIsDefault: true` |
| **Namespace** | `longhorn-system` | Créé automatiquement par ArgoCD |
| **Chemin de stockage sur nœud** | `/var/lib/longhorn` | Valeur par défaut Longhorn 1.7.x |
| **Protocole de transport** | iSCSI (via `iscsid`) | Ansible `deploy-k8s.yml` |
| **Pre-upgrade checker** | Désactivé (`false`) | `preUpgradeChecker.jobEnabled` |
| **Ingress UI** | `longhorn.kubequesttls7.duckdns.org` via Traefik | `ingress.enabled: true` |
| **Auto-healing** | Activé | `syncPolicy.automated.selfHeal: true` |
| **Pruning ArgoCD** | Activé | `syncPolicy.automated.prune: true` |

### Dépendances nœud installées par Ansible

**Fichier source** : [`ansible/deploy-k8s.yml`](../ansible/deploy-k8s.yml)

```yaml
- name: Installer les dependances Longhorn (iSCSI, NFS, cryptsetup)
  dnf:
    name:
      - iscsi-initiator-utils   # Initiateur iSCSI (transport Longhorn)
      - nfs-utils               # Support NFS (backups distants)
      - cryptsetup              # Chiffrement LUKS des volumes
      - util-linux              # Utilitaires disque
    state: present

- name: Activer et demarrer le service iSCSI
  systemd:
    name: iscsid
    enabled: yes
    state: started
```

Ces dépendances sont installées sur **tous les nœuds Kubernetes** (master + worker) avant le déploiement du cluster.

### StorageClass créée par Longhorn

Longhorn crée automatiquement la StorageClass suivante à l'installation (valeurs par défaut Helm 1.7.2, aucune surcharge dans le dépôt) :

```yaml
# StorageClass générée automatiquement par le chart Helm Longhorn
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: longhorn
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: driver.longhorn.io
allowVolumeExpansion: true
reclaimPolicy: Delete
volumeBindingMode: Immediate
parameters:
  numberOfReplicas: "2"          # Configuré dans longhorn.yaml
  staleReplicaTimeout: "2880"    # 48h avant suppression d'un réplica obsolète (défaut)
  fromBackup: ""
  fsType: "ext4"
```

> **Note** : Aucune StorageClass personnalisée n'est définie dans le dépôt. Tous les PVCs sans annotation utiliseront `longhorn` par défaut.

### Infrastructure AWS sous-jacente

**Fichier source** : [`terraform/instances.tf`](../terraform/instances.tf)

| Nœud | Rôle K8s | Instance AWS | Disque root | Disponible pour Longhorn | Label |
|---|---|---|---|---|---|
| `kube-1` (`10.0.7.74`) | master | `t3.medium` | 30 GB gp3 | ~20 GB (après OS + K8s) | — |
| `kube-2` (`10.0.7.77`) | worker | `t3.medium` | 30 GB gp3 | ~20 GB (après OS + K8s) | — |
| `kube-monitoring` (`10.0.7.120`) | worker dédié | `t3.medium` | 20 GB gp3 | ~10 GB (après OS + monitoring stack) | `role=monitoring` |

> Longhorn utilise `/var/lib/longhorn` sur le **disque root** de `kube-2` (30 GB gp3) et `kube-monitoring` (20 GB gp3), partagé avec l'OS, containerd et les images. Le nœud master `kube-1` (`10.0.7.74`) ne participe pas au stockage Longhorn. Aucun EBS dédié n'est défini dans le Terraform.

---

## 3. Cycle de Vie d'un Volume (Le Flux de Données)

### Provisionnement dynamique (CSI)

Lorsqu'un Pod réclame un PersistentVolume via un PVC, voici la séquence complète :

```mermaid
sequenceDiagram
    actor Dev as Développeur / ArgoCD
    participant KAPI as kube-apiserver
    participant CSI_P as CSI Provisioner
    participant LH_M as Longhorn Manager
    participant IM_1 as Instance Manager<br/>(kube-1)
    participant IM_2 as Instance Manager<br/>(kube-2)
    participant Kubelet as kubelet (nœud du Pod)
    participant Pod as Pod Client

    Dev->>KAPI: Crée PVC (StorageClass: longhorn)
    KAPI->>CSI_P: Appel CreateVolume (CSI gRPC)
    CSI_P->>LH_M: POST /v1/volumes (API Longhorn)
    LH_M->>IM_1: Crée Replica A sur kube-2 (/var/lib/longhorn)
    LH_M->>IM_2: Crée Replica B sur kube-monitoring (/var/lib/longhorn)
    LH_M-->>CSI_P: VolumeID retourné
    CSI_P-->>KAPI: PV créé et lié au PVC

    Note over KAPI,Pod: Le Pod est schedulé sur un nœud

    KAPI->>CSI_P: Appel ControllerPublishVolume
    CSI_P->>LH_M: Attache le volume au nœud cible
    LH_M->>IM_1: Démarre le Longhorn Engine sur kube-2
    IM_1->>IM_1: Engine se connecte à Replica A (local)
    IM_1->>IM_2: Engine se connecte à Replica B (TCP)

    KAPI->>Kubelet: Appel NodePublishVolume (CSI)
    Kubelet->>IM_1: Monte le volume via iSCSI/tgt
    IM_1-->>Kubelet: Device block exposé (ex: /dev/longhorn/vol-xxx)
    Kubelet->>Pod: Mount dans le conteneur (/var/lib/mysql)

    Pod->>IM_1: Écritures I/O (lecture/écriture)
```

### Flux d'écriture répliquée

Lorsqu'un Pod écrit des données :

1. **Le Pod** écrit sur le point de montage (ex: `/var/lib/mysql`)
2. **Le kubelet** transmet via iSCSI au **Longhorn Engine** (Instance Manager sur le nœud local)
3. **Le Engine** écrit **simultanément** sur les 2 réplicas :
   - **Replica A** — local sur le même nœud (écriture disque directe)
   - **Replica B** — distant sur l'autre nœud worker (via TCP dans le réseau Calico VXLAN, MTU 1440)
4. L'écriture est **acquittée** au Pod uniquement quand **les 2 réplicas confirment** la persistance

```mermaid
flowchart LR
    Pod["Pod\n(ex: MySQL)"] -->|"write()\niSCSI"| Engine

    subgraph "kube-1 — 10.0.7.74"
        Engine["Longhorn Engine\n(Instance Manager)"]
        RepA["Replica A\n/var/lib/longhorn/\nvolume-xxx"]
    end

    subgraph "kube-2 — 10.0.7.77"
        RepB["Replica B\n/var/lib/longhorn/\nvolume-xxx"]
    end

    Engine -->|"Write synchrone\n(local)"| RepA
    Engine -->|"Write synchrone\nTCP / Calico VXLAN"| RepB

    RepA -->|"ACK"| Engine
    RepB -->|"ACK"| Engine
    Engine -->|"ACK final"| Pod

    style Engine fill:#f4a261
    style RepA fill:#2a9d8f,color:#fff
    style RepB fill:#2a9d8f,color:#fff
```

### Suppression d'un volume

1. Le Pod est supprimé → kubelet appelle `NodeUnpublishVolume`
2. Le CSI appelle `ControllerUnpublishVolume` → le Engine est arrêté
3. Si la `reclaimPolicy` est `Delete` (défaut) → Longhorn Manager supprime le volume et ses réplicas
4. Si `Retain` → les données restent jusqu'à suppression manuelle

---

## 4. Haute Disponibilité et Backups

### Stratégie de réplication

| Paramètre | Valeur | Impact |
|---|---|---|
| **Nombre de réplicas** | `2` | Tolère la perte d'**1 nœud** sans perte de données |
| **Nœuds disponibles** | 2 (kube-2 + kube-monitoring) | Chaque nœud worker porte exactement 1 réplica |
| **Seuil de quorum** | 1 réplica minimum | En dessous, le volume passe en `degraded` |
| **Réplica timeout** | 2880 min (48h, défaut) | Délai avant qu'un réplica offline soit déclaré obsolète |

### Comportement en cas de panne nœud

```mermaid
stateDiagram-v2
    [*] --> Healthy : 2 réplicas actifs\n(kube-2 + kube-monitoring)
    Healthy --> Degraded : Perte d'1 nœud\n(1 réplica offline)
    Degraded --> Rebuilding : Nœud perdu revient en ligne\nLonghorn re-synchronise
    Rebuilding --> Healthy : Synchronisation complète
    Degraded --> Faulted : Perte du dernier nœud\n(0 réplica actif)
    Faulted --> [*] : Volume inaccessible
```

### Backups et Snapshots

- **Backups** : Aucun système de backup distant n'est configuré dans le chart Helm.
- **Snapshots** : Supportés manuellement via l'UI (`longhorn.kubequesttls7.duckdns.org`).

---

## 5. Monitoring et Alerting

### Stack de monitoring déployée

La stack d'observabilité est déployée via **trois applications ArgoCD distinctes** (refactorisé depuis Kustomize). Les fichiers de values sont dans [`kube-config/monitoring/`](../kube-config/monitoring/). Tous les composants sont épinglés sur le nœud `10.0.7.120` via le `nodeSelector: role: monitoring`.

| Composant | Version | ArgoCD App source | Rôle |
|---|---|---|---|
| `kube-prometheus-stack` | 82.16.1 | [`prometheus.yaml`](../kube-config/application/prometheus.yaml) | Prometheus + Grafana + AlertManager + node-exporter |
| `loki-stack` | 2.10.3 | [`loki.yaml`](../kube-config/application/loki.yaml) | Agrégation de logs (Loki + Promtail) |
| `opentelemetry-collector` | 0.147.1 | [`opentelemetry.yaml`](../kube-config/application/opentelemetry.yaml) | Collecte de traces distribuées (mode `deployment`) |

### Intégration Longhorn ↔ Prometheus

L'intégration des métriques Longhorn dans Prometheus n'est pas encore implémentée.

### Accès Grafana

**Fichier source** : [`kube-config/monitoring/prometheus-values.yaml`](../kube-config/monitoring/prometheus-values.yaml)

Grafana est accessible à **`grafana.kubequesttls7.duckdns.org`** via Traefik (ou NodePort `30000`), sur le nœud dédié `10.0.7.120`.


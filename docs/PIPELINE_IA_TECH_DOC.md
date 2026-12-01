# Pipeline de Déploiement des Applications IA

> **Cluster** : T-CLO-902-TLS_7 · **Projets IA** : TaxiDriver + FrozenLake · **Branche source IA** : `KubeDev` · **Branche source CLO** : `dev` · **Date** : 2026-06-18

---

## 1. Vue d'ensemble

### Objectif

Déployer automatiquement deux applications de Reinforcement Learning (TaxiDriver et FrozenLake) dans le cluster Kubernetes à partir des sources Python du dépôt `T-AIA-902-TLS_7`. Le pipeline est **100% GitOps** : un push de code déclenche un build d'image Docker, qui déclenche à son tour un redéploiement automatique du cluster sans aucune action manuelle.

### Acteurs impliqués

| Acteur | Rôle | Localisation |
|---|---|---|
| **T-AIA-902-TLS_7** (GitHub) | Code source Python des deux apps IA | github.com/EpitechMscProPromo2026 |
| **GitHub Actions Runner** | VM éphémère qui build et push les images Docker | Cloud GitHub (Ubuntu ARM64) |
| **ghcr.io** | Registre Docker hébergeant les images buildées | github.com/MartialGeraud/packages |
| **T-CLO-902-TLS_7** (GitHub) | Manifests Kubernetes + Helm charts | github.com/EpitechMscProPromo2026 |
| **ArgoCD** | Synchroniseur GitOps qui déploie depuis T-CLO-902 vers le cluster | Cluster K8s, namespace `argocd` |
| **ArgoCD Image Updater** | Polleur ghcr.io qui met à jour automatiquement les tags d'image dans les Applications ArgoCD | Cluster K8s, namespace `argocd` |
| **Kubernetes Cluster** | Exécute les pods : Job d'entraînement + Streamlit UI | AWS EC2 t3.medium (3 nœuds) |

### Schéma 1 — Architecture globale du pipeline

```mermaid
graph TB
    subgraph "Développeur"
        Dev["Push code Python sur KubeDev"]
    end

    subgraph "GitHub T-AIA-902-TLS_7"
        Repo_IA["Repo IA<br/>(branche KubeDev)"]
        GHA["GitHub Actions Workflow<br/>(.github/workflows/*.yml)"]
        Runner["Runner ubuntu-24.04-arm<br/>(VM éphémère, native ARM64)"]
    end

    subgraph "GitHub Container Registry"
        GHCR["ghcr.io/martialgeraud<br/>taxi-driver:sha-xxxx + latest<br/>frozenlake:sha-xxxx + latest<br/>(images publiques)"]
    end

    subgraph "GitHub T-CLO-902-TLS_7"
        Repo_CLO["Repo CLO<br/>(branche dev)<br/>Helm charts + ArgoCD Applications"]
    end

    subgraph "Cluster Kubernetes"
        ArgoCD["ArgoCD<br/>(GitOps)"]
        ImgUp["ArgoCD Image Updater<br/>(polling ghcr.io)"]
        subgraph "Namespace ia-apps"
            Job["Job training<br/>(PostSync hook)"]
            Deploy["Deployment Streamlit<br/>(toujours actif)"]
            PVC["PVC Longhorn 5Gi<br/>(données + Q-tables)"]
        end
        Traefik["Traefik Ingress<br/>(taxi/frozenlake .duckdns.org)"]
    end

    Dev --> Repo_IA
    Repo_IA -->|"trigger push"| GHA
    GHA -->|"démarre"| Runner
    Runner -->|"docker build & push"| GHCR

    GHCR -.->|"polling 5 min"| ImgUp
    ImgUp -->|"patch Application<br/>nouveau tag"| ArgoCD
    Repo_CLO -.->|"sync manifests"| ArgoCD

    ArgoCD -->|"déploie"| Job
    ArgoCD -->|"déploie"| Deploy
    ArgoCD -->|"déploie"| PVC

    Job -->|"écrit"| PVC
    Deploy -->|"lit"| PVC
    Deploy -->|"exposé via"| Traefik
```

---

## 2. Phase 1 — GitHub Actions (Build & Push images)

### Localisation

Les workflows GitHub Actions vivent dans le dépôt **T-AIA-902-TLS_7** sous `.github/workflows/`.

```
T-AIA-902-TLS_7/
├── .github/workflows/
│   ├── taxi-driver.yml      ← build TaxiDriver
│   └── frozenlake.yml       ← build FrozenLake
├── TaxiDriver/
│   ├── Dockerfile
│   ├── train.py
│   ├── app.py (Streamlit)
│   └── requirements.txt
└── frozenlake/
    ├── Dockerfile
    ├── train.py
    ├── app.py (Streamlit)
    └── requirements.txt
```

### Déclencheurs

Chaque workflow se déclenche dans **deux cas** :

| Déclencheur | Comportement |
|---|---|
| `push` sur `KubeDev` avec changement dans `TaxiDriver/**` | Workflow TaxiDriver lancé automatiquement |
| `push` sur `KubeDev` avec changement dans `frozenlake/**` | Workflow FrozenLake lancé automatiquement |
| `workflow_dispatch` (bouton manuel GitHub UI) | Force le rebuild même sans modification |

Le filtre `paths` garantit qu'on **ne rebuilde que ce qui a changé** — modifier `TaxiDriver/train.py` ne déclenche pas le build FrozenLake et inversement.

### Le runner 

Le cluster tourne sur des instances AWS **t3.medium ARM64 (Graviton)**. Si on builde l'image en `amd64`, elle plantera à l'exécution avec `exec format error`. Deux options pour build une image ARM64 :

| Approche | Avantage | Inconvénient |
|---|---|---|
| Runner `ubuntu-latest` (amd64) + QEMU pour émuler ARM64 | Aucun setup | Très lent (5-10 min), crash avec `pygame` lors de la compilation native C |
| **Runner `ubuntu-24.04-arm` (natif ARM64)** | Build rapide, wheels Python ARM64 précompilés, zéro émulation | Aucun |

Le projet utilise **`runs-on: ubuntu-24.04-arm`**, qui est un runner natif fourni par GitHub Actions (gratuit pour les repos publics et inclus dans certains plans).

### Anatomie d'un workflow

**Fichier source** : [`.github/workflows/taxi-driver.yml`](../.github/workflows/taxi-driver.yml) (dépôt T-AIA-902)

```yaml
name: Build & Push TaxiDriver

on:
  push:
    branches: [KubeDev]
    paths: ['TaxiDriver/**']
  workflow_dispatch:

env:
  IMAGE: ghcr.io/martialgeraud/taxi-driver

jobs:
  build:
    runs-on: ubuntu-24.04-arm
    permissions:
      contents: read
      packages: write
    steps:
      - name: Checkout
        uses: actions/checkout@v4

      - name: Login to GitHub Container Registry
        uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: MartialGeraud
          password: ${{ secrets.CR_PAT }}

      - name: Extract image metadata
        id: meta
        uses: docker/metadata-action@v5
        with:
          images: ${{ env.IMAGE }}
          tags: |
            type=sha,prefix=sha-,format=short
            type=raw,value=latest

      - name: Build and push TaxiDriver image
        uses: docker/build-push-action@v6
        with:
          context: ./TaxiDriver
          file: ./TaxiDriver/Dockerfile
          push: true
          platforms: linux/arm64
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
```

### Tags produits par chaque build

Chaque build pousse l'image avec **deux tags simultanés** :

| Tag | Exemple | Rôle |
|---|---|---|
| `sha-<court>` | `sha-bcecd85` | Tag immuable pour traçabilité (correspond au commit Git) |
| `latest` | `latest` | Pointer mouvant utilisé par ArgoCD Image Updater |

Le tag `latest` est essentiel — sans lui, le premier déploiement échoue car le chart Helm démarre par défaut avec `tag: latest` (`ErrImagePull` sinon).

### Authentification ghcr.io

L'écriture sur ghcr.io nécessite un token. Configuration :

| Secret GitHub | Type | Usage |
|---|---|---|
| `CR_PAT` | Personal Access Token classique avec scope `write:packages` | Login à ghcr.io depuis le workflow (créé sur le compte perso `MartialGeraud` car l'utilisateur n'est pas admin de l'org Epitech) |

Le token est stocké dans `Settings → Secrets and variables → Actions` du dépôt T-AIA-902-TLS_7.

> **Pourquoi pas le `GITHUB_TOKEN` automatique ?** Le token automatique de GitHub Actions ne peut pousser que sur le compte/org propriétaire du repo. Le repo appartient à l'org `EpitechMscProPromo2026` (où l'utilisateur n'a pas les droits admin pour rendre publics les packages), donc on push sur `ghcr.io/martialgeraud` (compte perso) avec un PAT perso.

### Visibilité des images

Les deux packages sont **publics** :

```
ghcr.io/martialgeraud/taxi-driver
ghcr.io/martialgeraud/frozenlake
```

C'est essentiel pour qu'ArgoCD Image Updater puisse lire les tags sans avoir besoin de credentials. Configurer la visibilité : `github.com/MartialGeraud → Packages → <nom> → Package settings → Change visibility → Public`.

---

## 3. Phase 2 — ArgoCD Image Updater (Détection des nouvelles images)

### Le problème qu'il résout

Sans Image Updater, ArgoCD ne saurait jamais qu'une nouvelle image existe sur ghcr.io. Il regarde uniquement le repo Git T-CLO-902 — si le `tag:` dans `values.yaml` ne change pas, ArgoCD ne fait rien, même si une nouvelle image a été poussée.

**Image Updater résout ce problème** en pollant ghcr.io toutes les 5 minutes (intervalle configurable via `--interval`) et en **patchant directement l'objet `Application` ArgoCD** dans le cluster avec le nouveau tag détecté.

### Schéma 2 — Découverte d'image et propagation

```mermaid
sequenceDiagram
    participant CI as GitHub Actions
    participant GHCR as ghcr.io
    participant IU as ArgoCD Image Updater
    participant ArgoCD as ArgoCD Server
    participant K8s as Kubernetes API

    Note over CI,GHCR: Phase 1 — Build
    CI->>GHCR: push taxi-driver:sha-bcecd85
    CI->>GHCR: push taxi-driver:latest

    Note over IU,GHCR: Phase 2 — Polling (toutes les 5 min)
    loop Chaque 5 minutes
        IU->>GHCR: GET /v2/martialgeraud/taxi-driver/tags/list
        GHCR-->>IU: ["sha-aaa", "sha-bbb", "sha-bcecd85", "latest"]
    end

    Note over IU,ArgoCD: Phase 3 — Mise à jour
    IU->>IU: Compare avec tag actuel<br/>(stratégie: newest-build)
    IU->>ArgoCD: PATCH Application taxi-driver<br/>image.tag = sha-bcecd85

    Note over ArgoCD,K8s: Phase 4 — Sync automatique
    ArgoCD->>ArgoCD: État désiré ≠ état réel
    ArgoCD->>K8s: kubectl apply (Deployment + Job)
    K8s->>GHCR: docker pull taxi-driver:sha-bcecd85
    K8s-->>ArgoCD: pods running
```

### Déploiement de l'Image Updater

**Fichier source** : [`kube-config/application/argocd-image-updater.yaml`](../kube-config/application/argocd-image-updater.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: argocd-image-updater
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://argoproj.github.io/argo-helm
    chart: argocd-image-updater
    targetRevision: 0.11.0
    helm:
      values: |
        config:
          logLevel: info
        image:
          tag: v0.15.1
  destination:
    server: https://kubernetes.default.svc
    namespace: argocd
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

C'est une Application ArgoCD comme les autres : ArgoCD déploie Image Updater dans son propre namespace `argocd`.

### Configuration par annotations

Image Updater ne configure rien globalement — il **lit les annotations** sur chaque Application ArgoCD pour savoir quelles images surveiller. Exemple sur `taxi-driver` :

**Fichier source** : [`kube-config/application/taxi-driver.yaml`](../kube-config/application/taxi-driver.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: taxi-driver
  namespace: argocd
  annotations:
    argocd-image-updater.argoproj.io/image-list: taxi=ghcr.io/martialgeraud/taxi-driver
    argocd-image-updater.argoproj.io/taxi.update-strategy: newest-build
    argocd-image-updater.argoproj.io/taxi.helm.image-name: image.repository
    argocd-image-updater.argoproj.io/taxi.helm.image-tag: image.tag
spec:
  source:
    repoURL: https://github.com/EpitechMscProPromo2026/T-CLO-902-TLS_7
    targetRevision: dev
    path: kube-config/charts/taxi-driver
  destination:
    namespace: ia-apps
```

| Annotation | Rôle |
|---|---|
| `image-list: taxi=ghcr.io/martialgeraud/taxi-driver` | Définit un alias `taxi` qui pointe sur l'image à surveiller |
| `taxi.update-strategy: newest-build` | Choisit le tag avec la date de build la plus récente |
| `taxi.helm.image-name: image.repository` | Indique où écrire le nom de l'image dans les values Helm |
| `taxi.helm.image-tag: image.tag` | Indique où écrire le tag dans les values Helm |

> **Stratégie `newest-build`** : Image Updater interroge l'API du registre pour obtenir la date de chaque tag, et choisit le plus récent. Idéal pour les tags `sha-xxx` puisqu'ils n'ont pas d'ordre lexicographique.

---

## 4. Phase 3 — Helm Charts et Applications ArgoCD

### Structure dans T-CLO-902

```
T-CLO-902-TLS_7/
└── kube-config/
    ├── application/
    │   ├── argocd-image-updater.yaml   ← installe Image Updater
    │   ├── taxi-driver.yaml             ← App ArgoCD TaxiDriver
    │   └── frozenlake.yaml              ← App ArgoCD FrozenLake
    └── charts/
        ├── taxi-driver/
        │   ├── Chart.yaml
        │   ├── values.yaml
        │   └── templates/
        │       ├── pvc.yaml
        │       ├── job.yaml
        │       ├── deployment.yaml
        │       ├── service.yaml
        │       └── ingress.yaml
        └── frozenlake/
            └── (structure identique)
```

### Chart Helm — vue d'ensemble

Chaque chart définit 5 ressources Kubernetes :

| Ressource | Type | Rôle |
|---|---|---|
| `<release>-data` | PersistentVolumeClaim | Stocke les Q-tables et PNG d'entraînement (Longhorn, 5Gi, RWO) |
| `<release>-train` | Job (PostSync hook) | Lance `python train.py` une fois après chaque sync |
| `<release>-app` | Deployment | Streamlit UI toujours actif (1 réplica) |
| `<release>-app` | Service | Expose Streamlit sur le port 8501 (ClusterIP) |
| `<release>-app` | Ingress | Route Traefik vers Streamlit (`taxi`/`frozenlake.kubequesttls7.duckdns.org`) |

### values.yaml — paramètres par défaut

**Fichier source** : [`kube-config/charts/taxi-driver/values.yaml`](../kube-config/charts/taxi-driver/values.yaml)

```yaml
image:
  repository: ghcr.io/martialgeraud/taxi-driver
  tag: latest

storage:
  size: 5Gi
  storageClass: longhorn

streamlit:
  port: 8501

ingress:
  host: taxi.kubequesttls7.duckdns.org
  className: traefik

maxRuns: "5"
```

> Note : `tag: latest` est la valeur de bootstrap. Dès qu'Image Updater détecte un tag SHA, il patche l'Application en mémoire avec ce nouveau tag — le commit Git n'est pas modifié, c'est juste l'état désiré côté ArgoCD qui change.

### Le Job d'entraînement — PostSync Hook

**Fichier source** : [`kube-config/charts/taxi-driver/templates/job.yaml`](../kube-config/charts/taxi-driver/templates/job.yaml)

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: {{ .Release.Name }}-train
  annotations:
    argocd.argoproj.io/hook: PostSync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
spec:
  ttlSecondsAfterFinished: 3600
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: train
          image: {{ .Values.image.repository }}:{{ .Values.image.tag }}
          command: ["python", "train.py"]
          env:
            - name: DATA_DIR
              value: /data
            - name: MAX_RUNS
              value: {{ .Values.maxRuns | quote }}
          volumeMounts:
            - name: data
              mountPath: /data
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: {{ .Release.Name }}-data
      backoffLimit: 1
```

**Annotations critiques** :

| Annotation | Comportement |
|---|---|
| `argocd.argoproj.io/hook: PostSync` | Le Job ne tourne pas avec les autres ressources — il est lancé **après** que le Deployment soit en état `Healthy` |
| `argocd.argoproj.io/hook-delete-policy: BeforeHookCreation` | Le Job précédent (Completed) est supprimé juste avant la création du nouveau, évitant les conflits de nom |

**Ressources** :

| Champ | Valeur | Raison |
|---|---|---|
| `cpu.requests` | 500m | Entraînement gourmand mais pas critique |
| `cpu.limits` | 2000m | Permet d'aller vite si CPU dispo |
| `memory.requests` | 512Mi | Q-tables + matplotlib en mémoire |
| `memory.limits` | 2Gi | Marge pour les épisodes longs |
| `backoffLimit: 1` | Une seule tentative | Si l'entraînement plante, on ne relance pas (gaspillage CPU) |
| `ttlSecondsAfterFinished: 3600` | 1h | Le pod est conservé 1h après completion pour debugging logs |

### Le Deployment Streamlit

**Fichier source** : [`kube-config/charts/taxi-driver/templates/deployment.yaml`](../kube-config/charts/taxi-driver/templates/deployment.yaml)

Un seul réplica, monte le **même PVC** que le Job. La commande par défaut du Dockerfile lance Streamlit :

```dockerfile
CMD ["python", "-m", "streamlit", "run", "app.py",
     "--server.port=8501",
     "--server.address=0.0.0.0",
     "--server.headless=true"]
```

> **Pourquoi `python -m streamlit` et pas `streamlit` directement ?** Sur ARM64, le shebang du script `/usr/local/bin/streamlit` peut générer un `exec format error` selon la configuration de pip. `python -m streamlit` court-circuite ce problème en lançant le module directement.

### Le PVC Longhorn — RWO et co-localisation

```yaml
spec:
  accessModes:
    - ReadWriteOnce
```

**Choix RWO vs RWX** :

| Mode | Description | Pourquoi pas choisi |
|---|---|---|
| `ReadWriteMany` (RWX) | Monté sur plusieurs nœuds simultanément | Nécessite Longhorn share-manager (NFS interne) non activé dans le cluster |
| **`ReadWriteOnce` (RWO)** | Un seul nœud à la fois | Le Job et le Deployment tournent séquentiellement (Job termine avant que Streamlit démarre), donc partage temporel suffit |

Le seul piège : si le Job tourne sur le nœud A et le Deployment veut démarrer sur le nœud B, le pod Deployment restera en `Pending`. En pratique, Kubernetes regroupe ces deux pods sur le même nœud automatiquement car ils référencent le même PVC en RWO.

### Schéma 3 — Cycle complet d'un déploiement

```mermaid
sequenceDiagram
    actor Dev as Développeur
    participant Git_IA as T-AIA-902 (KubeDev)
    participant GHA as GitHub Actions
    participant GHCR as ghcr.io
    participant IU as Image Updater
    participant ArgoCD as ArgoCD
    participant K8s as Cluster K8s
    participant LH as Longhorn

    Dev->>Git_IA: git push (modif app.py)
    Git_IA->>GHA: webhook push
    GHA->>GHA: docker build (ARM64)
    GHA->>GHCR: docker push :sha-xxx + :latest

    Note over IU,GHCR: ≤ 5 min plus tard
    IU->>GHCR: list tags
    GHCR-->>IU: nouveau sha détecté
    IU->>ArgoCD: PATCH App taxi-driver

    ArgoCD->>K8s: sync (rendu Helm + apply)
    K8s->>LH: createVolume (PVC si nouveau)
    LH-->>K8s: volume attaché RWO
    K8s->>K8s: démarre Deployment Streamlit
    K8s-->>ArgoCD: Deployment Healthy

    Note over K8s: PostSync hook se déclenche
    K8s->>K8s: démarre Job train
    K8s->>GHCR: docker pull :sha-xxx
    K8s->>K8s: python train.py
    Note over K8s: Sauve PNG + Q-tables sur PVC
    K8s-->>ArgoCD: Job Completed

    Dev->>K8s: ouvre taxi.kubequesttls7.duckdns.org
    K8s-->>Dev: Streamlit affiche les nouvelles métriques
```

---

## 5. Streamlit — Interface utilisateur

### Pourquoi Streamlit

Les scripts d'entraînement originaux utilisaient `matplotlib.pyplot.show()` (fenêtres GUI bloquantes) — impossible dans un container sans serveur X. La solution Streamlit :

- Run **headless** en container (web server pur)
- Affiche les PNG sauvegardés par le Job
- Permet une **démo live interactive** en chargeant les Q-tables et en jouant des épisodes via `render_mode="rgb_array"` (frames numpy affichables avec `st.image()`)

### Structure de l'app

```
TaxiDriver/app.py
├── Sidebar
│   └── Sélecteur d'algorithme (Q-Learning / SARSA / Monte Carlo)
├── Section Métriques
│   ├── Sélecteur de run (5 derniers conservés)
│   └── Affichage PNG correspondant
└── Section Démo live
    ├── Sliders (nb épisodes, vitesse FPS)
    ├── Bouton "Lancer la démo"
    └── Frame slot (mis à jour en boucle avec st.image)
```

### Persistance partagée — Job ↔ Streamlit

| Acteur | Action | Chemin sur PVC |
|---|---|---|
| Job training | Écrit | `/data/runs/YYYYMMDD_HHMMSS/algo_metriques.png` |
| Job training | Écrit | `/data/qtables/qtable_algo.npy` |
| Streamlit | Lit | Les mêmes chemins |

Le mécanisme `MAX_RUNS=5` du `train.py` supprime les runs les plus anciens — l'historique reste lisible mais ne grossit pas indéfiniment.

---

## 6. Routage HTTPS — Gateway Nginx + Traefik

### Schéma 4 — Du navigateur au pod Streamlit

```mermaid
graph LR
    Browser["Navigateur<br/>taxi.kubequesttls7<br/>.duckdns.org"]
    DuckDNS["DuckDNS<br/>(résolution DNS)"]
    GW["Gateway Nginx<br/>(VM publique AWS)"]
    Traefik["Traefik Ingress<br/>(NodePort 30500<br/>sur master 10.0.7.74)"]
    Svc["Service taxi-driver-app<br/>(ClusterIP:8501)"]
    Pod["Pod Streamlit<br/>(container :8501)"]

    Browser -->|"HTTPS :443"| DuckDNS
    DuckDNS -->|"A record"| GW
    GW -->|"proxy_pass HTTP :30500"| Traefik
    Traefik -->|"Host: taxi...<br/>→ service"| Svc
    Svc --> Pod
```

### Configuration Nginx

**Fichier source** : [`.github/workflows/setup-gateway.yml`](../.github/workflows/setup-gateway.yml)

Les sous-domaines `taxi` et `frozenlake` ont été ajoutés au `server_name` et au certificat Let's Encrypt :

```nginx
server {
    listen 80;
    server_name kubequesttls7.duckdns.org
                argocd.kubequesttls7.duckdns.org
                grafana.kubequesttls7.duckdns.org
                longhorn.kubequesttls7.duckdns.org
                keycloak.kubequesttls7.duckdns.org
                taxi.kubequesttls7.duckdns.org           # ← ajouté
                frozenlake.kubequesttls7.duckdns.org;    # ← ajouté

    location / {
        proxy_pass http://10.0.7.74:30500;
        proxy_set_header Host $host;
        ...
    }
}
```

```bash
sudo certbot --nginx -d ... -d taxi.kubequesttls7.duckdns.org \
                          -d frozenlake.kubequesttls7.duckdns.org ...
```

Le workflow `setup-gateway.yml` doit être lancé manuellement (`workflow_dispatch`) après l'ajout d'un nouveau sous-domaine pour reconfigurer Nginx et étendre le certificat SSL.

---

## 7. Bilan — Ce que fait réellement chaque acteur

| Acteur | Travail effectué | Fréquence |
|---|---|---|
| Développeur | `git push` du code Python | À la demande |
| GitHub Actions | Build image ARM64 + push ghcr.io | À chaque push (~3 min) |
| Image Updater | Polling ghcr.io + patch ArgoCD | Toutes les 5 min |
| ArgoCD | Sync manifests + redéploiement | Quand un Application change |
| Helm hook PostSync | Lancement du Job training | Après chaque sync réussi |
| Longhorn | Attache PVC RWO | Au démarrage du premier pod |
| Streamlit | Sert l'UI web | Toujours actif |
| Nginx Gateway | Reverse proxy HTTPS | Toujours actif |

### Avantages de cette architecture

- **Aucune intervention manuelle** entre `git push` et URL disponible
- **Image immuable** taguée par SHA → rollback trivial (changer le tag dans l'Application)
- **Pipeline découplé** : panne ghcr.io ≠ panne cluster ≠ panne build
- **Isolation des erreurs** : un échec de build n'affecte pas l'app en production (l'ancienne image continue de tourner)
- **Historique des runs** conservé sur le PVC → comparaison facile entre versions
- **GitOps strict** : tout l'état du cluster est dérivable du repo T-CLO-902

### Limites connues

- **Pas de tests automatisés** dans le workflow CI — un commit cassé sera détecté seulement après déploiement
- **Pas de canary/blue-green** — le nouveau Deployment remplace directement l'ancien
- **PVC RWO** : si scaling à >1 réplica nécessaire, il faudra basculer en RWX (activer share-manager Longhorn)
- **Streamlit single-replica** : pas de haute disponibilité côté UI (mais l'entraînement est terminé donc redémarrage = quelques secondes)

---

## 8. Troubleshooting Avancé : PodAffinity et Deadlocks

### 8.1 La contrainte du disque RWO
Comme mentionné dans la section 4, le stockage Longhorn est configuré en `ReadWriteOnce` (RWO). Cela signifie que le volume virtuel ne peut être attaché qu'à **un seul nœud physique** à la fois.
Or, l'application Web (Streamlit) et le Job d'entraînement (Train) doivent tous deux lire et écrire sur ce même volume.

- Si le Job démarre sur le `Nœud A` et que l'App tourne sur le `Nœud B`, Kubernetes refusera d'attacher le disque au Job (Multi-Attach Error).
- **La solution implémentée** : Une règle `podAffinity` stricte a été ajoutée dans le `job.yaml` pour obliger le Job d'entraînement à se planifier **exclusivement** sur le même nœud que le pod de l'application Web.

### 8.2 Le Deadlock des "0 réplicas"
Cette solution d'affinité crée une contrainte forte : le Job d'entraînement **dépend** de l'existence de l'application Web pour savoir sur quel nœud s'installer.

Si un développeur réduit manuellement les réplicas de l'application Web à 0 (ex: via `kubectl scale deployment taxi-driver-app --replicas=0`) pendant que le pipeline GitOps tourne, la chaîne suivante se produit (le **Deadlock**) :
1. ArgoCD supprime le Pod Web (réplicas = 0).
2. ArgoCD lance le Job d'entraînement (via le hook `PostSync`).
3. Le Job d'entraînement cherche un nœud abritant le Pod Web (Règle de `podAffinity`).
4. Puisqu'il n'y a plus de Pod Web, aucun nœud n'est valide. Le Job reste bloqué indéfiniment à l'état `Pending`.
5. ArgoCD, qui attend la fin du hook `PostSync` pour finaliser la synchronisation, reste bloqué et passe en mode "OutOfSync".
6. Le mécanisme de *Self-Heal* d'ArgoCD se bloque et ne peut plus appliquer les nouveaux correctifs (comme remettre les réplicas à 1).

**Comment s'en sortir ?**
- Ne jamais descendre les réplicas de l'App à 0 si l'affinité est requise.
- En cas de blocage : il faut supprimer manuellement le Job en attente (`kubectl delete job <nom>`) pour débloquer ArgoCD, remettre `replicas: 1` dans Git, et laisser la synchronisation reprendre son cycle naturel.

---

## 9. Références fichiers

### Dépôt T-AIA-902-TLS_7 (code IA)

- `.github/workflows/taxi-driver.yml` — Workflow CI TaxiDriver
- `.github/workflows/frozenlake.yml` — Workflow CI FrozenLake
- `TaxiDriver/Dockerfile`, `TaxiDriver/train.py`, `TaxiDriver/app.py`
- `frozenlake/Dockerfile`, `frozenlake/train.py`, `frozenlake/app.py`

### Dépôt T-CLO-902-TLS_7 (infra)

- [`kube-config/application/argocd-image-updater.yaml`](../kube-config/application/argocd-image-updater.yaml)
- [`kube-config/application/taxi-driver.yaml`](../kube-config/application/taxi-driver.yaml)
- [`kube-config/application/frozenlake.yaml`](../kube-config/application/frozenlake.yaml)
- [`kube-config/charts/taxi-driver/`](../kube-config/charts/taxi-driver/)
- [`kube-config/charts/frozenlake/`](../kube-config/charts/frozenlake/)
- [`.github/workflows/setup-gateway.yml`](../.github/workflows/setup-gateway.yml)

# ArgoCD & GitOps — Système de déploiement du cluster

> **Cluster** : T-CLO-902-TLS_7 · **ArgoCD version** : (Helm chart par défaut) · **Branche source surveillée** : `dev` · **URL UI** : `argocd.kubequesttls7.duckdns.org` · **Date** : 2026-06-19

---

## 1. Introduction — Qu'est-ce que GitOps ?

### Le principe fondamental

**GitOps** est une méthodologie de gestion d'infrastructure où **l'état désiré du système est entièrement décrit dans un dépôt Git**. Une fois un système GitOps en place :

1. Le repo Git est la **source de vérité unique** (single source of truth)
2. Toute modification du cluster passe par un commit Git
3. Un **agent de synchronisation** dans le cluster lit en permanence le repo et applique les changements
4. L'écart entre l'état désiré (Git) et l'état réel (cluster) est continuellement réconcilié

### Conséquences pratiques

| Aspect | Sans GitOps | Avec GitOps |
|---|---|---|
| Source de vérité | Cluster (ce qui tourne) | Git (ce qui doit tourner) |
| Déploiement | `kubectl apply` manuel | `git push` |
| Rollback | Reconstruire la commande précédente | `git revert` + push |
| Auditabilité | Logs `kubectl` épars | Historique Git complet |
| Reproductibilité | Difficile (état du cluster non-déterministe) | Triviale (cluster recréable depuis Git) |
| Collaboration | Risque d'écraser le travail des autres | Pull requests, code review |
| Sécurité | Accès `kubectl` à donner | Lecture du repo Git suffit |

### Qu'est-ce qu'ArgoCD

**ArgoCD** est l'implémentation GitOps la plus populaire pour Kubernetes. C'est un opérateur qui tourne dans le cluster (namespace `argocd`) et qui :

- **Surveille** un ou plusieurs dépôts Git
- **Compare** ce que dit Git avec ce qui tourne dans le cluster
- **Synchronise** : applique les changements quand l'état désiré change
- **Auto-répare** : ramène le cluster à l'état Git si quelqu'un modifie une ressource à la main
- **Visualise** : interface web pour voir l'arbre des ressources et leurs santés

---

## 2. Architecture GitOps dans ce projet

### Schéma 1 — Boucle GitOps complète

```mermaid
flowchart TB
    Dev(["Développeur"])

    subgraph Git["GitHub T-CLO-902-TLS_7"]
        Repo["Dépôt<br/>(branche dev)"]
    end

    subgraph Cluster["Cluster Kubernetes"]
        subgraph ArgoNS["Namespace argocd"]
            ArgoCD["ArgoCD<br/>(Controller + Server + Repo Server)"]
            Master["Application 'kubequest-app-stack'<br/>(App of Apps)"]
        end
        subgraph Apps["Applications enfants"]
            App1["kubequest-app"]
            App2["longhorn"]
            App3["prometheus"]
            App4["taxi-driver"]
            AppN["..."]
        end
        Resources[("Ressources K8s<br/>Pods · Services · Ingress<br/>PVC · ConfigMaps · Secrets")]
    end

    Dev -->|"git push"| Repo
    Repo -.->|"polling 3 min<br/>(ou webhook)"| ArgoCD
    ArgoCD --> Master
    Master -->|"crée/maintient"| App1
    Master -->|"crée/maintient"| App2
    Master -->|"crée/maintient"| App3
    Master -->|"crée/maintient"| App4
    Master -->|"crée/maintient"| AppN

    App1 -->|"deploy"| Resources
    App2 -->|"deploy"| Resources
    App3 -->|"deploy"| Resources
    App4 -->|"deploy"| Resources
    AppN -->|"deploy"| Resources

    Resources -.->|"si dérive"| ArgoCD

    style ArgoCD fill:#e76f51,color:#fff
    style Master fill:#f4a261
    style Resources fill:#2a9d8f,color:#fff
```

### Le cycle de réconciliation

```mermaid
sequenceDiagram
    participant Git as GitHub repo
    participant Argo as ArgoCD Controller
    participant K8s as Kubernetes API
    participant Real as État réel du cluster

    loop Toutes les 3 minutes
        Argo->>Git: git fetch dev
        Git-->>Argo: manifests à jour
        Argo->>Argo: rendu Helm + interpolation
        Argo->>K8s: récupère l'état réel (kubectl get)
        K8s->>Real: lecture
        Real-->>K8s: ressources actuelles
        K8s-->>Argo: état réel
        Argo->>Argo: compare désiré vs réel

        alt Différence détectée
            Argo->>K8s: kubectl apply (différentiel)
            K8s->>Real: applique
            Argo->>Argo: marque Synced
        else État cohérent
            Argo->>Argo: marque Synced
        end
    end
```

---

## 3. Installation et configuration d'ArgoCD

### Méthode d'installation

ArgoCD est lui-même installé via Helm. Les valeurs Helm sont gardées dans le repo :

**Fichier source** : [`kube-config/infrastructure/argocd/values.yaml`](../kube-config/infrastructure/argocd/values.yaml)

```yaml
configs:
  params:
    server.insecure: "true"
  cm:
    url: https://argocd.kubequesttls7.duckdns.org
    oidc.tls.insecure.skip.verify: "true"
    oidc.config: |
      name: Keycloak
      issuer: https://keycloak.kubequesttls7.duckdns.org/realms/kubernetes
      clientID: argocd
      clientSecret: argocd-client-secret
      requestedScopes: ["openid", "profile", "email"]
  rbac:
    policy.default: role:readonly
    policy.csv: |
      g, admin, role:admin
    scopes: "[groups]"
server:
  extraArgs:
    - --insecure
  service:
    type: NodePort
    nodePort: 31500
  ingress:
    enabled: true
    ingressClassName: traefik
    hostname: argocd.kubequesttls7.duckdns.org
    path: /
    pathType: Prefix
```

### Décodage de la configuration

| Bloc | Effet |
|---|---|
| `server.insecure: "true"` + `extraArgs: [--insecure]` | ArgoCD ne gère pas le TLS lui-même — il laisse Traefik et la gateway Nginx faire le HTTPS en amont |
| `service.type: NodePort` + `nodePort: 31500` | Expose le server ArgoCD sur le port 31500 de chaque nœud (alternative d'accès si Traefik tombe) |
| `ingress.enabled: true` | Génère un Ingress Traefik routant `argocd.kubequesttls7.duckdns.org` vers le service ArgoCD |
| `configs.cm.url` | URL canonique utilisée par ArgoCD pour les liens dans les notifs et le callback OIDC |

### Single Sign-On via Keycloak (OIDC)

ArgoCD intègre nativement OpenID Connect. La config pointe sur un realm Keycloak `kubernetes` :

```
Flow d'authentification :
1. Utilisateur → argocd.kubequesttls7.duckdns.org
2. ArgoCD redirige → keycloak.kubequesttls7.duckdns.org/realms/kubernetes
3. Utilisateur s'authentifie sur Keycloak (login/password)
4. Keycloak renvoie un token JWT avec ses groupes
5. ArgoCD lit le claim "groups" → applique le RBAC
```

| Groupe Keycloak | Rôle ArgoCD | Permissions |
|---|---|---|
| `admin` | `role:admin` | Tout — create, sync, delete sur les Applications |
| (autres / défaut) | `role:readonly` | Lecture seule de l'UI |

> **Sécurité actuelle** : le `clientSecret: argocd-client-secret` est en clair dans le repo Git. À sécuriser avec Sealed Secrets ou External Secrets Operator en environnement de production.

### Accès à l'UI

| Méthode | URL | Authentification |
|---|---|---|
| Via Traefik (recommandé) | https://argocd.kubequesttls7.duckdns.org | SSO Keycloak |
| Via NodePort (debug) | http://<IP-nœud>:31500 | SSO Keycloak ou admin local |

L'utilisateur `admin` initial est créé par le chart Helm avec un mot de passe aléatoire stocké dans un secret Kubernetes. Pour le récupérer :

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d
```

---

## 4. Le pattern App of Apps

### Le problème qu'il résout

Sans pattern particulier, chaque Application ArgoCD doit être créée manuellement (`kubectl apply -f mon-app.yaml`). Avec 16 applications dans ce projet, ce serait pénible et non-GitOps.

Le **App of Apps** est un pattern où **une seule Application "racine"** déploie toutes les autres. La racine pointe sur un dossier contenant des manifests d'Applications, et ArgoCD les crée toutes automatiquement.

### Schéma 2 — Arbre App of Apps du projet

```mermaid
graph TB
    Master["📦 kubequest-app-stack<br/>(App of Apps racine)<br/><br/>watch: kube-config/application/"]

    A1["alertmanager-discord"]
    A2["argocd-image-updater"]
    A3["grafana-dashboards"]
    A4["frozenlake"]
    A5["keda"]
    A6["keycloak"]
    A7["keycloak-rbac<br/>(raw RBAC)"]
    A8["kubequest-app"]
    A9["loki"]
    A10["longhorn-backup"]
    A11["longhorn"]
    A12["opentelemetry"]
    A13["prometheus"]
    A14["reloader"]
    A15["taxi-driver"]
    A16["tempo"]

    Master --> A1
    Master --> A2
    Master --> A3
    Master --> A4
    Master --> A5
    Master --> A6
    Master --> A7
    Master --> A8
    Master --> A9
    Master --> A10
    Master --> A11
    Master --> A12
    Master --> A13
    Master --> A14
    Master --> A15
    Master --> A16

    style Master fill:#e76f51,color:#fff
    style A7 fill:#f4a261
```

### Définition de la racine

**Fichier source** : [`kube-config/infrastructure/argocd/master-app.yaml`](../kube-config/infrastructure/argocd/master-app.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: kubequest-app-stack
  namespace: argocd
spec:
  project: default
  source:
    repoURL: https://github.com/EpitechMscProPromo2026/T-CLO-902-TLS_7.git
    targetRevision: dev
    path: kube-config/application
  destination:
    server: https://kubernetes.default.svc
    namespace: kubequest-app
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
```

### Comment ça fonctionne concrètement

1. **Bootstrap initial** : un opérateur lance manuellement `kubectl apply -f master-app.yaml` une seule fois
2. ArgoCD crée la racine `kubequest-app-stack`
3. La racine pointe sur `kube-config/application/` → ArgoCD applique **tous les YAML de ce dossier**
4. Ces YAML sont eux-mêmes des `kind: Application` → ArgoCD les enregistre et démarre leur sync
5. Chaque sous-Application déploie ses propres ressources Kubernetes

### Conséquence pratique

**Pour ajouter une nouvelle app au cluster** : ajouter un fichier YAML dans `kube-config/application/`, faire un `git push` sur `dev`. ArgoCD :
- Détecte le nouveau fichier dans la racine
- Crée l'Application correspondante
- Synchronise automatiquement

**Aucune action manuelle dans le cluster.**

### Particularité : fichiers non-Application

Le dossier `kube-config/application/` contient majoritairement des `kind: Application`, mais aussi des **ressources Kubernetes brutes** :

**Exemple — fichier source** : [`kube-config/application/keycloak-rbac.yaml`](../kube-config/application/keycloak-rbac.yaml)

```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: oidc-admin-binding
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
  - kind: Group
    name: oidc:admin
    apiGroup: rbac.authorization.k8s.io
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: oidc-developer-binding
# ...
```

C'est un fichier de **ClusterRoleBindings** pour mapper les groupes OIDC Keycloak vers les rôles Kubernetes. L'App of Apps les applique aussi tels quels (le dossier path est traité comme un kustomize/raw manifests par défaut).

---

## 5. Anatomie d'une Application ArgoCD

### Structure de base

Une `Application` ArgoCD est une ressource Custom Resource (CRD) avec 3 sections clés :

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: <nom-app>
  namespace: argocd               # Toujours dans le namespace argocd
spec:
  project: default

  source:                          # ← OÙ est défini l'état désiré
    repoURL: <git ou helm repo>
    targetRevision: <branche/tag>
    path: <chemin>
    helm: { ... }                  # options Helm (values, parameters)

  destination:                     # ← OÙ déployer dans le cluster
    server: https://kubernetes.default.svc
    namespace: <namespace-cible>

  syncPolicy:                      # ← COMMENT synchroniser
    automated: { ... }
    syncOptions: [ ... ]
```

### Exemple commenté — Application Keycloak

**Fichier source** : [`kube-config/application/keycloak.yaml`](../kube-config/application/keycloak.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: keycloak                              # nom de l'app dans ArgoCD UI
  namespace: argocd                            # toujours argocd
spec:
  project: default
  source:
    repoURL: https://github.com/EpitechMscProPromo2026/T-CLO-902-TLS_7.git
    targetRevision: dev                        # branche à suivre
    path: kube-config/infrastructure/keycloak  # dossier contenant les YAML
  destination:
    server: https://kubernetes.default.svc     # le cluster local
    namespace: keycloak                        # tout sera déployé dans ce ns
  syncPolicy:
    automated:
      prune: true                              # supprime les ressources retirées du Git
      selfHeal: true                           # restaure si modif manuelle
    syncOptions:
      - CreateNamespace=true                   # crée le namespace s'il n'existe pas
```

Le contenu de `kube-config/infrastructure/keycloak/` (4 fichiers : ingress, keycloak Deployment, postgres, realm-configmap) est appliqué en bloc dans le namespace `keycloak`.

---

## 6. Sync Policies — Le comportement de synchronisation

### Les trois options d'`automated`

```yaml
syncPolicy:
  automated:
    prune: true
    selfHeal: true
    allowEmpty: false
```

| Option | Activé partout dans ce projet ? | Comportement |
|---|---|---|
| `prune: true` | Oui | Si une ressource est **retirée du Git**, ArgoCD la **supprime** du cluster. Sans `prune`, elle resterait orpheline |
| `selfHeal: true` | Oui | Si quelqu'un modifie une ressource à la main (`kubectl edit`), ArgoCD la **remet à l'état Git**. Empêche la dérive manuelle |
| `allowEmpty: false` | Défaut | Refuse de tout supprimer si le dossier source est vide (filet de sécurité contre une mauvaise manip Git) |

### Les SyncOptions courants

```yaml
syncOptions:
  - CreateNamespace=true
  - ServerSideApply=true
  - Replace=false
  - PrunePropagationPolicy=foreground
```

| Option | Usage dans ce projet |
|---|---|
| `CreateNamespace=true` | Utilisé dans **toutes** les Applications — crée automatiquement le namespace destination |
| `ServerSideApply=true` | Utilisé uniquement par **prometheus** — résout les conflits sur les gros CRDs (PrometheusRule, ServiceMonitor) en demandant à l'API K8s de fusionner intelligemment |
| `Replace=false` | Défaut — applique en mode `kubectl apply` (merge). En `true` remplacerait complètement (`kubectl replace`) |

### Le rôle de l'auto-sync vs sync manuel

| Mode | Comportement |
|---|---|
| `automated` activé (notre cas) | Dès qu'un commit change un manifest, ArgoCD le déploie sous 3 min |
| `automated` désactivé | ArgoCD montre `OutOfSync` dans l'UI mais ne déploie pas — il faut cliquer **Sync** manuellement |

L'auto-sync est activé partout dans ce projet pour une vraie expérience GitOps. Seule exception possible : en cas d'incident où on voudrait geler les déploiements, on peut temporairement désactiver l'auto-sync sur une app spécifique via l'UI.

---

## 7. Patterns avancés utilisés dans le projet

### Pattern 1 — Multi-source Application

ArgoCD permet de combiner **plusieurs sources** dans une seule Application : typiquement un chart Helm externe + des values dans notre repo.

**Fichier source** : [`kube-config/application/prometheus.yaml`](../kube-config/application/prometheus.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: prometheus
  namespace: argocd
spec:
  project: default
  sources:                                              # ← "sources" au pluriel
    - repoURL: https://prometheus-community.github.io/helm-charts
      chart: kube-prometheus-stack                       # chart Helm public
      targetRevision: 82.16.1
      helm:
        valueFiles:
          - $values/kube-config/monitoring/prometheus-values.yaml
                                                         # ↑ référence "$values"
    - repoURL: https://github.com/EpitechMscProPromo2026/T-CLO-902-TLS_7.git
      targetRevision: dev
      ref: values                                        # ← alias "values"
  destination:
    server: https://kubernetes.default.svc
    namespace: monitoring
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    syncOptions:
      - CreateNamespace=true
      - ServerSideApply=true
```

### Décodage du pattern

| Élément | Rôle |
|---|---|
| Première source (Helm) | Chart externe `kube-prometheus-stack` v82.16.1 |
| Deuxième source (Git) avec `ref: values` | Alias `$values` pointant vers le repo CLO |
| `valueFiles: ["$values/kube-config/monitoring/prometheus-values.yaml"]` | Utilise le fichier de values du repo CLO pour configurer le chart |

**Avantage** : le chart Helm reste géré upstream (mises à jour de version faciles), mais la **configuration spécifique au projet** vit dans Git (versionnée, review).

**Apps qui utilisent ce pattern** : `prometheus`, `loki`, `opentelemetry`, `tempo`, `keda`, `longhorn`, `argocd-image-updater`, `alertmanager-discord`, `reloader`.

---

### Pattern 2 — Helm Hooks (PostSync, PreSync, Sync)

Les hooks permettent d'**exécuter une action à un moment précis** du cycle de sync ArgoCD.

**Hooks disponibles** :

| Hook | Quand | Cas d'usage typique |
|---|---|---|
| `PreSync` | Avant le déploiement principal | Migration de schéma DB, backup préventif |
| `Sync` | Pendant le déploiement (avec poids = ordre) | Ressources avec ordre strict |
| `PostSync` | Après que tout soit `Healthy` | Migration applicative, training, validation |
| `SyncFail` | Si la sync échoue | Notification, rollback |

### Hook PostSync — exemple dans le projet

**Fichier source** : [`kube-config/charts/kubequest-app/templates/migration-job.yaml`](../kube-config/charts/kubequest-app/templates/migration-job.yaml)

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: {{ include "kubequest-app.fullname" . }}-migration
  annotations:
    argocd.argoproj.io/hook: PostSync
    argocd.argoproj.io/hook-delete-policy: BeforeHookCreation
spec:
  template:
    spec:
      containers:
        - name: migrate
          image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
          command: ["php", "artisan", "migrate", "--force"]
      restartPolicy: Never
  backoffLimit: 1
```

**Comportement** :
1. ArgoCD déploie d'abord le Deployment de l'app PHP + le MySQL
2. Attend que les Pods soient `Ready`
3. **Puis** lance le Job de migration de la base
4. Le Job migre les tables Laravel via `php artisan migrate`
5. Le hook est conservé après completion pour debugging

### Hook Delete Policies

| Policy | Comportement |
|---|---|
| `BeforeHookCreation` (utilisé) | L'ancien Job (Completed) est supprimé juste avant que le nouveau soit créé — évite les conflits de nom |
| `HookSucceeded` | Le Job est supprimé immédiatement après succès — ne garde pas l'historique |
| `HookFailed` | Le Job est supprimé seulement si la dernière exec a réussi |

### Autres hooks PostSync dans le projet

| Chart | Hook PostSync | Action |
|---|---|---|
| `kubequest-app` | `migration-job` | Migration Laravel `php artisan migrate` |
| `taxi-driver` | `taxi-driver-train` | Entraînement RL Q-Learning + SARSA + Monte Carlo |
| `frozenlake` | `frozenlake-train` | Entraînement RL FrozenLake + CliffWalking |

---

### Pattern 3 — Raw resources dans le folder Application

Comme vu plus haut avec `keycloak-rbac.yaml`, le dossier `kube-config/application/` peut contenir **des manifests qui ne sont pas des Applications**.

L'App of Apps les applique tels quels au cluster. Utile pour des ressources globales (ClusterRoleBindings, PriorityClasses…) qui n'ont pas leur place dans un chart spécifique.

> **Limite** : ces ressources ne sont **pas regroupées dans une Application enfant**, donc dans l'UI ArgoCD elles apparaissent sous l'arbre de la racine `kubequest-app-stack` directement. Pas de granularité de sync individuelle.

---

### Pattern 4 — Inline Helm values dans une Application

Pour des charts simples, plutôt que de créer un fichier `values.yaml` séparé, on peut **inlining les values directement** dans l'Application :

**Fichier source** : [`kube-config/application/argocd-image-updater.yaml`](../kube-config/application/argocd-image-updater.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: argocd-image-updater
  namespace: argocd
spec:
  source:
    repoURL: https://argoproj.github.io/argo-helm
    chart: argocd-image-updater
    targetRevision: 0.11.0
    helm:
      values: |                          # ← values inline
        config:
          logLevel: info
        image:
          tag: v0.15.1
        extraArgs:
          - --interval
          - 5m
  # ...
```

**Quand préférer inline** : config courte (< 20 lignes), peu susceptible de changer souvent.

**Quand préférer un fichier values séparé** : config longue, lecture/édition facilitée, valeurs partagées entre plusieurs apps.

---

### Pattern 5 — Annotations Image Updater

ArgoCD Image Updater (cf. [PIPELINE_IA_TECH_DOC.md](PIPELINE_IA_TECH_DOC.md)) ajoute une couche par-dessus ArgoCD pour gérer les **mises à jour automatiques de tags d'image**.

Exemple sur `taxi-driver` :

```yaml
metadata:
  annotations:
    argocd-image-updater.argoproj.io/image-list: taxi=ghcr.io/martialgeraud/taxi-driver
    argocd-image-updater.argoproj.io/taxi.update-strategy: newest-build
    argocd-image-updater.argoproj.io/taxi.helm.image-name: image.repository
    argocd-image-updater.argoproj.io/taxi.helm.image-tag: image.tag
```

Image Updater **modifie l'Application en mémoire** (le tag d'image), ce qui déclenche un sync ArgoCD comme s'il y avait eu un commit Git.

---

## 8. Inventaire complet des Applications

Le cluster gère **16 Applications** réparties par catégorie :

### Infrastructure de plateforme

| Application | Source chart | Rôle |
|---|---|---|
| `keycloak` | Manifests locaux | SSO OIDC pour ArgoCD, Grafana, K8s API |
| `keycloak-rbac` | (RBAC brut) | Mapping groupes OIDC → rôles K8s |
| `longhorn` | Helm `charts.longhorn.io` | Stockage block distribué (PVCs) |
| `longhorn-backup` | Manifests locaux | Secret AWS + RecurringJob backup S3 |
| `reloader` | Helm Stakater | Redémarre automatiquement les Pods si un ConfigMap/Secret change |
| `keda` | Helm KEDA | Autoscaling event-driven (au-delà du HPA standard) |

### Observabilité

| Application | Source chart | Rôle |
|---|---|---|
| `prometheus` | Helm `kube-prometheus-stack` 82.16.1 | Metrics + AlertManager + Grafana + node-exporter |
| `grafana-dashboards` | Manifests locaux | Dashboards Grafana versionnés (ConfigMaps) |
| `loki` | Helm `loki-stack` 2.10.3 | Agrégation de logs |
| `opentelemetry` | Helm OTel | Collecte de traces distribuées |
| `tempo` | Helm Tempo | Backend de stockage des traces |
| `alertmanager-discord` | Helm + manifests | Routage des alertes Prometheus vers Discord |

### Applications métier

| Application | Source chart | Rôle |
|---|---|---|
| `kubequest-app` | Local Helm chart | Application PHP/Laravel + MySQL |
| `taxi-driver` | Local Helm chart | RL TaxiDriver (Streamlit + Job train) |
| `frozenlake` | Local Helm chart | RL FrozenLake (Streamlit + Job train) |

### Tooling GitOps

| Application | Source chart | Rôle |
|---|---|---|
| `argocd-image-updater` | Helm Argo | Détection auto des nouvelles images |

---

## 9. Structure complète du dépôt

```
T-CLO-902-TLS_7/
└── kube-config/
    ├── application/                         ← surveillé par l'App of Apps
    │   ├── alertmanager-discord.yaml
    │   ├── argocd-image-updater.yaml
    │   ├── dashboards.yaml
    │   ├── frozenlake.yaml
    │   ├── keda.yaml
    │   ├── keycloak.yaml
    │   ├── keycloak-rbac.yaml               ← raw ClusterRoleBindings
    │   ├── kubequest-app.yaml
    │   ├── loki.yaml
    │   ├── longhorn-backup.yaml
    │   ├── longhorn.yaml
    │   ├── opentelemetry.yaml
    │   ├── prometheus.yaml
    │   ├── reloader.yaml
    │   ├── taxi-driver.yaml
    │   └── tempo.yaml
    │
    ├── charts/                              ← Charts Helm locaux
    │   ├── kubequest-app/
    │   │   ├── Chart.yaml
    │   │   ├── values.yaml
    │   │   └── templates/
    │   │       ├── _helpers.tpl
    │   │       ├── configmap.yaml
    │   │       ├── database.yaml            (MySQL)
    │   │       ├── deployment.yaml
    │   │       ├── ingress.yaml
    │   │       ├── migration-job.yaml       (PostSync hook)
    │   │       └── scaledobject.yaml        (KEDA)
    │   ├── taxi-driver/
    │   └── frozenlake/
    │
    ├── infrastructure/                       ← Charts d'infra
    │   ├── argocd/
    │   │   ├── master-app.yaml              ← LA racine App of Apps
    │   │   └── values.yaml                  (Helm values ArgoCD)
    │   ├── keycloak/
    │   │   ├── ingress.yaml
    │   │   ├── keycloak.yaml
    │   │   ├── postgres.yaml
    │   │   └── realm-configmap.yaml
    │   └── traefik/
    │       └── values.yaml
    │
    ├── monitoring/                          ← Values + manifests monitoring
    │   ├── prometheus-values.yaml
    │   ├── loki-values.yaml
    │   ├── otel-values.yaml
    │   ├── tempo-values.yaml
    │   ├── alertmanager/
    │   │   ├── alertmanager-discord.yaml
    │   │   └── prometheus-rules.yaml
    │   └── dashboards/
    │       ├── longhorn-dashboard.yaml
    │       └── opentelemetry-dashboard.yaml
    │
    └── longhorn-backup/                     ← Backups Longhorn
        ├── secret.yaml                       (credentials AWS)
        └── recurring-backup.yaml             (RecurringJob)
```

---

## 10. Bootstrap initial — Comment tout démarre

### Premier déploiement

```mermaid
flowchart TB
    Step1["1. Cluster K8s vide"]
    Step2["2. Install ArgoCD via Helm<br/>(manuel ou Ansible)<br/>kubectl apply argocd/values.yaml"]
    Step3["3. Apply de la racine<br/>kubectl apply master-app.yaml"]
    Step4["4. ArgoCD crée la racine<br/>'kubequest-app-stack'"]
    Step5["5. Racine sync kube-config/application/<br/>→ crée les 15 sous-Apps"]
    Step6["6. Chaque sous-App sync<br/>son propre dossier/chart"]
    Step7["7. Cluster complet déployé"]

    Step1 --> Step2 --> Step3 --> Step4 --> Step5 --> Step6 --> Step7

    style Step3 fill:#e76f51,color:#fff
    style Step7 fill:#2a9d8f,color:#fff
```

**Seules les étapes 2 et 3 sont manuelles** (deux `kubectl apply`). Le reste est cascade automatique d'ArgoCD.

### Recréer le cluster from scratch

Si le cluster est détruit, voici les seules étapes pour le reconstruire à l'identique :

1. **Terraform** : recrée les VMs AWS (master + 2 workers)
2. **Ansible** : installe kubeadm + Calico + Longhorn dependencies
3. **Helm install ArgoCD** : `helm install argocd argo/argo-cd -f kube-config/infrastructure/argocd/values.yaml`
4. **Apply de la racine** : `kubectl apply -f kube-config/infrastructure/argocd/master-app.yaml`
5. **Attendre** : ArgoCD déploie automatiquement les 16 applications

L'état final est **bit-for-bit identique** à l'ancien cluster (modulo les données Longhorn — voir [S3_BUCKET_TECH_DOC.md](S3_BUCKET_TECH_DOC.md) pour la restauration).

---

## 11. Health et Status — Comprendre l'UI

### Les deux statuts orthogonaux

ArgoCD distingue **deux dimensions indépendantes** pour chaque Application :

| Sync Status | Health Status |
|---|---|
| `Synced` : état Git = état cluster | `Healthy` : tout fonctionne |
| `OutOfSync` : différence détectée | `Progressing` : déploiement en cours |
| `Unknown` : impossible de comparer | `Degraded` : pods en CrashLoop ou similar |
| | `Missing` : ressource attendue absente |
| | `Suspended` : CronJob suspendu, etc. |

### Exemples d'interprétation

| Combinaison | Signification |
|---|---|
| `Synced + Healthy` | Tout va bien, configuration cible appliquée et fonctionnelle |
| `Synced + Degraded` | ArgoCD a déployé ce que Git demande, mais l'app plante (bug applicatif) |
| `OutOfSync + Healthy` | Git a changé mais ArgoCD n'a pas encore synchronisé (ou auto-sync désactivé) |
| `OutOfSync + Degraded` | Probable cause : la modification Git introduit un bug |

---

## 12. Opérations courantes

### Forcer un re-sync immédiat

L'auto-sync tourne toutes les 3 minutes. Pour ne pas attendre :

**Via UI** : sélectionner l'app → bouton **Sync** → cocher options selon besoin → **Synchronize**

**Options utiles** :
| Option | Cas d'usage |
|---|---|
| `Force` | Force le redéploiement même si rien n'a changé (utile pour relancer un Job PostSync) |
| `Replace` | `kubectl replace` au lieu de `apply` (résout les conflits de strategic merge) |
| `Apply only` | Skip les hooks (PreSync/PostSync) |
| `Prune` | Force la suppression des ressources orphelines |

### Rollback rapide

Solution la plus propre : **`git revert`** du commit fautif → push → ArgoCD redéploie l'état précédent automatiquement.

Solution rapide en cas d'urgence : sélectionner l'app dans l'UI → onglet **History and Rollback** → choisir une révision précédente → **Rollback**. Attention : crée une dérive Git/cluster (l'état cluster est en arrière par rapport au Git).

### Désactiver temporairement l'auto-sync sur une app

UI → app → **App Details** → **Disable Auto-sync**. Utile pour figer une app pendant un debug long, ou pendant un incident.

### Visualiser l'arbre des ressources

Cliquer sur une Application dans la liste affiche son arbre — Deployments, Pods, Services, Ingress, et toutes leurs liaisons. Couleurs :
- Vert : Healthy
- Jaune : Progressing
- Orange : Degraded
- Rouge : Error

---

## 13. Sécurité et bonnes pratiques

### Ce qui est en place

- **SSO OIDC** via Keycloak — pas de comptes locaux à gérer
- **RBAC** scoped : par défaut readonly, admin réservé au groupe `admin` Keycloak
- **Auto-sync + selfHeal** : empêche la dérive manuelle non-tracée
- **Prune activé** : pas de ressources orphelines qui restent après suppression Git

### Ce qui pourrait être amélioré

| Amélioration | Bénéfice | Effort |
|---|---|---|
| **Sealed Secrets** ou **External Secrets Operator** | Les secrets (Keycloak client, AWS, mots de passe DB) sont actuellement en clair dans Git | Moyen |
| **ArgoCD Projects** | Séparer les permissions par équipe (default actuellement utilisé partout) | Faible |
| **Sync Waves** | Ordonner les déploiements (ex: Postgres avant Keycloak avant ArgoCD-OIDC) | Faible |
| **Notifications ArgoCD** | Alertes Slack/Discord sur échec de sync | Faible |
| **ArgoCD HA** | Plusieurs replicas pour le server/controller (single point of failure actuellement) | Moyen |

---

## 14. Récapitulatif — Pourquoi cette architecture est efficace

### Points forts

- **Toute l'infra est dans Git** : reproductible, auditable, versionné
- **Aucun `kubectl apply` après le bootstrap** : push → cluster
- **App of Apps** : ajouter une app = ajouter un fichier YAML
- **SSO Keycloak** : authentification centralisée, pas de comptes éparpillés
- **Multi-source apps** : on bénéficie des charts upstream avec nos values locales
- **Hooks PostSync** : automatisations propres (migration DB, training RL)
- **Image Updater** : pipeline IA → cluster sans intervention

### Points de vigilance

- **Secrets en clair** dans Git — dette technique à payer (Sealed Secrets)
- **Single ArgoCD instance** — pas de HA, point d'indisponibilité critique
- **Pas de Sync Waves** — l'ordre de déploiement n'est pas strictement contrôlé (généralement OK car les apps sont indépendantes)

---

## 15. Références fichiers

### Configuration ArgoCD

- [`kube-config/infrastructure/argocd/values.yaml`](../kube-config/infrastructure/argocd/values.yaml) — Helm values
- [`kube-config/infrastructure/argocd/master-app.yaml`](../kube-config/infrastructure/argocd/master-app.yaml) — Racine App of Apps

### Applications

Tous les fichiers de [`kube-config/application/`](../kube-config/application/)

### Documentation complémentaire

- [`PIPELINE_IA_TECH_DOC.md`](PIPELINE_IA_TECH_DOC.md) — Détails sur Image Updater + GitHub Actions
- [`S3_BUCKET_TECH_DOC.md`](S3_BUCKET_TECH_DOC.md) — Backups Longhorn + Terraform backend
- [`LONGHORN_TECH_DOC.md`](LONGHORN_TECH_DOC.md) — Stockage distribué

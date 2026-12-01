# Stockage Externe S3 — Backups Longhorn & État Terraform

> **Cluster** : T-CLO-902-TLS_7 · **Compte AWS** : compte personnel (séparé du cluster) · **Région S3** : `eu-north-1` (Stockholm) · **Date** : 2026-06-18

---

## 1. Pourquoi un bucket S3 ?

### Le problème de durabilité

Les données du cluster vivent sur des **PersistentVolumes Longhorn**, eux-mêmes posés sur les **disques EBS root** des nœuds AWS. Si le cluster est détruit, **toutes les données sont perdues** : Q-tables d'entraînement, base PostgreSQL Keycloak, MySQL de kubequest-app, etc.

Longhorn supporte nativement une stratégie de **backup vers stockage externe** (`backupTarget`) — typiquement S3 ou NFS. Une fois configuré, on peut :

- **Sauvegarder** un volume entier à un instant T (snapshot + transfert vers S3)
- **Restaurer** un volume depuis un backup, même sur un cluster recréé from scratch
- **Planifier des backups automatiques** via les `RecurringJob` Longhorn (CronJob spécifique Longhorn)

### Cas d'usage retenus

Deux buckets distincts dans le compte AWS perso :

| Bucket | Usage | Criticité |
|---|---|---|
| `kubequest-tls7-backups-mg` | Backups Longhorn de tous les PVCs du cluster | **Haute** — perte = perte de données utilisateur |
| `kubequest-tls7-tfstate-mg` | Backend remote pour le state Terraform du cluster | Moyenne (Terraform actuellement non-exécutable côté école, mais préparé pour l'avenir) |

> Le suffixe `-mg` correspond aux initiales de l'utilisateur, ajouté pour garantir l'unicité globale du nom (S3 impose des noms uniques au monde).

### Schéma 1 — Architecture du stockage externe

```mermaid
graph TB
    subgraph "Compte AWS Cluster (école)"
        EC2_M["Master kube-1<br/>EBS 30GB"]
        EC2_W["Worker kube-2<br/>EBS 30GB"]
        EC2_Mon["Worker kube-monitoring<br/>EBS 20GB"]
        subgraph "Longhorn"
            Vol1[("PVC keycloak<br/>8GB")]
            Vol2[("PVC frozenlake<br/>5GB")]
            Vol3[("PVC taxi-driver<br/>5GB")]
            Vol4[("PVC mysql<br/>...")]
        end
    end

    subgraph "Compte AWS Perso (MartialGeraud)"
        subgraph "Région eu-north-1 (Stockholm)"
            S3_B["Bucket<br/>kubequest-tls7-backups-mg<br/>(versioning + privé)"]
            S3_T["Bucket<br/>kubequest-tls7-tfstate-mg<br/>(versioning + privé)"]
        end
        IAM["IAM User<br/>kubequest-s3-user<br/>(AmazonS3FullAccess)"]
    end

    EC2_W -.-> Vol1
    EC2_Mon -.-> Vol1
    EC2_W -.-> Vol2
    EC2_W -.-> Vol3
    EC2_Mon -.-> Vol4

    Vol1 -->|"backup quotidien 18h"| S3_B
    Vol2 -->|"backup quotidien 18h"| S3_B
    Vol3 -->|"backup quotidien 18h"| S3_B
    Vol4 -->|"backup quotidien 18h"| S3_B

    EC2_M -.->|"futur :<br/>terraform.tfstate"| S3_T

    IAM -.->|"credentials utilisés par"| S3_B
    IAM -.->|"credentials utilisés par"| S3_T
```

---

## 2. Choix du compte AWS

### Pourquoi un compte AWS séparé ?

Le cluster Kubernetes tourne sur le **compte AWS de l'école Epitech** (instances EC2, VPC, EBS gérés via Terraform partagé). L'utilisateur **n'a pas les droits admin** sur ce compte — impossible d'y créer un bucket S3 directement, et impossible de gérer un IAM user dédié.

Solution : un **compte AWS perso** sur lequel l'utilisateur a tous les droits. Le free tier AWS est largement suffisant pour notre usage (5 GB stockage S3 gratuit, 20k requêtes GET/mois).

### Cross-account ?

Le cluster tourne sur le compte école et écrit dans des buckets sur le compte perso. Cette communication cross-account fonctionne sans configuration spéciale car :

- L'accès S3 est uniquement basé sur des **credentials IAM** (Access Key + Secret)
- Le cluster utilise ces credentials via un **Secret Kubernetes**, indépendamment de l'identité du compte AWS hôte
- Aucune ressource AWS n'a besoin d'être partagée entre les deux comptes

---

## 3. Configuration AWS — IAM User et buckets

### IAM User dédié

**Procédure dans AWS Console** :

1. `IAM → Users → Create user`
2. Nom : `kubequest-s3-user`
3. Type d'accès : **Accès programmatique uniquement** (pas de console)
4. Politique attachée directement : **`AmazonS3FullAccess`** (managed AWS)
5. Création + génération d'une paire **Access Key ID / Secret Access Key**

> **Sécurité** : le Secret Access Key n'est affiché qu'**une seule fois** à la création. Il doit être copié immédiatement et stocké dans un gestionnaire de mots de passe local. AWS ne pourra plus jamais l'afficher.

### Politique AmazonS3FullAccess

Cette policy AWS managée donne :

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "s3:*",
      "Resource": "*"
    }
  ]
}
```

> **Note de sécurité** : pour un environnement de production, on restreindrait à `s3:*` uniquement sur les ARNs des deux buckets concernés (principe du moindre privilège). Pour notre cas pédagogique, `AmazonS3FullAccess` simplifie sans risque significatif (le compte ne contient rien d'autre).

### Création des deux buckets

**Procédure manuelle dans AWS Console S3** :

1. `S3 → Create bucket`
2. **Bucket 1** :
   - Nom : `kubequest-tls7-backups-mg`
   - Région : Europe (Stockholm) `eu-north-1`
   - Versioning : activé (recommandé pour les backups)
   - Public access : bloqué
3. **Bucket 2** : mêmes paramètres avec nom `kubequest-tls7-tfstate-mg`

> **Pourquoi `eu-north-1` ?** C'est la région attribuée par défaut au compte perso de l'utilisateur (Stockholm). Le choix de région impacte :
> - La **latence** : Stockholm depuis Paris ≈ 30 ms, acceptable pour des backups asynchrones
> - Le **coût** : prix S3 standards similaires en Europe
> - La **conformité** : RGPD respecté (données EU restent en EU)

### Pourquoi le mode manuel plutôt que Terraform ?

Un dossier Terraform avait été initialement préparé (`terraform-s3/`) pour créer les buckets de façon reproductible. Il a été abandonné au profit du mode manuel pour deux raisons :

| Critère | Manuel | Terraform |
|---|---|---|
| Setup time | 1 min | 15+ min (install Terraform local, credentials, init/apply) |
| Reproductibilité | Faible | Élevée |
| Adapté à du **one-shot** | ✓ | Overkill |
| Cohérence GitOps | × | ✓ |

Pour deux buckets immuables qu'on ne supprimera jamais, **le manuel est plus pragmatique**. Si on devait gérer 20+ buckets ou les détruire/recréer régulièrement, Terraform serait justifié.

---

## 4. Backend Terraform S3 (préparation future)

### Le principe du backend remote

Par défaut, Terraform stocke son `terraform.tfstate` (description JSON de toutes les ressources gérées) en local sur le PC de l'utilisateur. Conséquences problématiques :

- **Perte en cas de crash disque** → impossible de retrouver l'état réel
- **Travail en équipe impossible** sans gestion manuelle du fichier
- **Concurrent modifications** non détectées (deux développeurs peuvent écraser leur travail mutuel)

Un **backend S3 distant** résout ces 3 problèmes :

```mermaid
graph LR
    Dev1["Développeur 1<br/>terraform apply"]
    Dev2["Développeur 2<br/>terraform apply"]
    S3["S3 bucket<br/>terraform.tfstate"]
    AWS["AWS Cluster<br/>(ressources EC2)"]

    Dev1 -->|"lit/écrit state"| S3
    Dev2 -->|"lit/écrit state"| S3
    Dev1 -->|"applique"| AWS
    Dev2 -->|"applique"| AWS

    style S3 fill:#f4a261
```

### Configuration dans le Terraform du cluster

**Fichier source** : [`terraform/main.tf`](../terraform/main.tf)

```hcl
terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket = "kubequest-tls7-tfstate-mg"
    key    = "cluster.tfstate"
    region = "eu-north-1"
  }
}
```

| Champ | Rôle |
|---|---|
| `bucket` | Bucket S3 (compte perso) qui héberge le state |
| `key` | Chemin du fichier dans le bucket (`cluster.tfstate`) |
| `region` | Région du bucket |

### Statut actuel

L'utilisateur **n'a pas les droits** pour exécuter `terraform init` / `terraform apply` sur le cluster école (ressources EC2 gérées par d'autres). Le backend est configuré mais **non utilisé en pratique pour l'instant**.

Quand l'utilisateur aura ces droits ou recréera un cluster séparé, le backend sera activé via :

```bash
terraform init  # Terraform détecte le backend S3 et migre le state local vers S3
```

---

## 5. Backup Longhorn → S3

### Architecture cible

Longhorn supporte nativement les backups vers S3. La configuration consiste en deux paramètres globaux :

| Paramètre Longhorn | Valeur |
|---|---|
| `backupTarget` | `s3://kubequest-tls7-backups-mg@eu-north-1/` |
| `backupTargetCredentialSecret` | `aws-backup-credentials` (Secret K8s) |

Une fois configurés, **chaque snapshot Longhorn peut être uploadé vers S3**, et chaque backup S3 peut être **téléchargé pour restaurer un volume**.

### Schéma 2 — Flux d'un backup Longhorn

```mermaid
sequenceDiagram
    participant CronJob as RecurringJob<br/>(cron 16h UTC)
    participant LH_M as Longhorn Manager
    participant Engine as Longhorn Engine
    participant Volume as PVC source
    participant LH_S as backup-store-server<br/>(pod éphémère)
    participant S3 as AWS S3 Bucket<br/>kubequest-tls7-backups-mg

    CronJob->>LH_M: Déclenche backup pour groupe "default"
    LH_M->>Engine: Snapshot volume (point-in-time)
    Engine->>Volume: Crée snapshot immuable
    Engine-->>LH_M: SnapshotID

    LH_M->>LH_S: Lance pod backup-store-server
    LH_S->>S3: Charge credentials (Secret K8s)
    LH_S->>Engine: Lit les blocs modifiés depuis dernier backup
    LH_S->>S3: Upload incrémental<br/>(backupstore/volumes/X/backups/Y/)
    LH_S-->>LH_M: Backup terminé
    LH_M->>LH_M: Mémorise le BackupID

    Note over LH_M,LH_S: Pour les backups suivants,<br/>seuls les blocs modifiés<br/>sont uploadés (incrémental)
```

> **Backup incrémental** : seuls les blocs **modifiés** depuis le dernier backup sont uploadés. Un volume de 5 Gi avec 50 Mo de modifications uploadera ~50 Mo, pas 5 Gi.

### Configuration Longhorn — backupTarget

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
          backupTarget: s3://kubequest-tls7-backups-mg@eu-north-1/
          backupTargetCredentialSecret: aws-backup-credentials
        # ...
```

**Format de l'URL S3** : `s3://<bucket>@<region>/[<préfixe>]`

- `bucket` : nom du bucket
- `region` : code de région AWS (essentiel pour Longhorn pour signer correctement les requêtes)
- `préfixe` : optionnel, sous-dossier (ici aucun → racine du bucket)

### Le Secret K8s — credentials AWS

**Fichier source** : [`kube-config/longhorn-backup/secret.yaml`](../kube-config/longhorn-backup/secret.yaml)

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: aws-backup-credentials
  namespace: longhorn-system
type: Opaque
stringData:
  AWS_ACCESS_KEY_ID: AKIA...
  AWS_SECRET_ACCESS_KEY: ...
```

**Champs spécifiques attendus par Longhorn** :

| Clé | Valeur | Optionnel |
|---|---|---|
| `AWS_ACCESS_KEY_ID` | Access Key ID du IAM user | Non |
| `AWS_SECRET_ACCESS_KEY` | Secret Access Key | Non |
| `AWS_ENDPOINTS` | URL custom (Minio, Ceph S3…) | Oui — non utilisé ici (S3 AWS natif) |

> **Sécurité** : les credentials sont **en clair** dans le manifest pour l'instant. Ce n'est pas une bonne pratique. À moyen terme, il faudrait utiliser **Sealed Secrets** ou **External Secrets Operator** pour stocker les credentials chiffrés dans Git. C'est tracké comme dette technique du projet.

### Application ArgoCD dédiée — longhorn-backup

Le Secret et le RecurringJob sont regroupés dans un dossier `longhorn-backup/` géré par une Application ArgoCD séparée :

**Fichier source** : [`kube-config/application/longhorn-backup.yaml`](../kube-config/application/longhorn-backup.yaml)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: longhorn-backup
  namespace: argocd
spec:
  source:
    repoURL: https://github.com/EpitechMscProPromo2026/T-CLO-902-TLS_7
    targetRevision: dev
    path: kube-config/longhorn-backup
  destination:
    server: https://kubernetes.default.svc
    namespace: longhorn-system
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
```

**Structure du dossier `longhorn-backup/`** :

```
kube-config/longhorn-backup/
├── secret.yaml              ← credentials AWS (aws-backup-credentials)
└── recurring-backup.yaml    ← RecurringJob CRD Longhorn
```

> **Pourquoi pas dans `kube-config/application/longhorn-backup-secret.yaml` directement ?**
> Le mécanisme App of Apps de ce cluster s'attend à ce que chaque fichier dans `application/` soit une `kind: Application` ArgoCD. Un `kind: Secret` brut n'y a pas sa place — il serait ignoré ou créerait une erreur de sync. Le wrapper via une Application dédiée résout proprement le problème.

---

## 6. RecurringJob — Backup quotidien à 18h

### Le CRD Longhorn

Longhorn fournit un CustomResourceDefinition `RecurringJob` qui agit comme un **CronJob Kubernetes spécifique aux opérations volume** (backup, snapshot, filesystem-trim).

**Fichier source** : [`kube-config/longhorn-backup/recurring-backup.yaml`](../kube-config/longhorn-backup/recurring-backup.yaml)

```yaml
apiVersion: longhorn.io/v1beta2
kind: RecurringJob
metadata:
  name: daily-backup-18h
  namespace: longhorn-system
spec:
  # 16h UTC = 18h Paris (CEST UTC+2)
  cron: "0 16 * * *"
  task: backup
  groups:
    - default
  retain: 7
  concurrency: 2
```

### Décomposition des paramètres

| Paramètre | Valeur | Effet |
|---|---|---|
| `cron` | `"0 16 * * *"` | Tous les jours à 16h00 UTC (18h00 heure de Paris été) |
| `task` | `backup` | Type d'opération (alternatives : `snapshot`, `filesystem-trim`) |
| `groups` | `[default]` | S'applique aux volumes ayant le label de groupe `default` (= tous les nouveaux volumes par défaut) |
| `retain` | `7` | Garde les **7 derniers backups** dans S3 — les plus anciens sont automatiquement supprimés |
| `concurrency` | `2` | Maximum 2 volumes sauvegardés simultanément (évite la saturation réseau/disque) |

### Politique de rétention

Avec `retain: 7` et un backup par jour :

- **Jour 1 à 7** : 1 backup/jour → bucket contient 7 backups
- **Jour 8** : nouveau backup créé → le plus ancien (jour 1) est supprimé automatiquement
- Régime stable : **toujours 7 jours d'historique disponibles**

> Pour récupérer plus loin dans le passé, il faudrait soit augmenter `retain` (coût ↑), soit créer un second RecurringJob hebdomadaire (`0 16 * * 0`) avec une rétention différente.

### Pourquoi 18h Paris ?

Choix utilisateur. Avantages :

- En fin de journée de travail — capture l'état après modifications de la journée
- Le cluster est généralement moins chargé qu'en pleine journée
- Pas en pleine nuit (si une restauration urgente est nécessaire, on n'a pas à attendre que le backup tourne)

---

## 7. Restauration d'un volume

### Cas d'usage

Le cluster a été supprimé et recréé. Les PVCs Longhorn sont vides. Comment retrouver les données de la base PostgreSQL Keycloak ?

### Procédure

1. **Configurer le `backupTarget` S3** dans le nouveau cluster Longhorn (même URL + même secret IAM)
2. Aller dans **Longhorn UI → Backup**
3. Cliquer sur **Refresh** — Longhorn liste tous les backups disponibles dans le bucket
4. Sélectionner un backup → bouton **Restore**
5. Donner un nom au nouveau volume (ex: `keycloak-postgres-restored`)
6. Créer manuellement un PVC qui référence ce volume

### Schéma 3 — Cycle restauration

```mermaid
flowchart LR
    A["Cluster détruit<br/>(Longhorn vide)"] -->|"recréation"| B["Cluster neuf"]
    B -->|"configure backupTarget<br/>+ Secret AWS"| C["Longhorn voit S3"]
    C -->|"Refresh dans UI"| D["Liste des backups"]
    D -->|"Restore"| E["Nouveau volume créé"]
    E -->|"crée PVC<br/>+ référence volume"| F["App pod monte le PVC<br/>→ données restaurées"]

    style A fill:#e76f51,color:#fff
    style F fill:#2a9d8f,color:#fff
```

---

## 8. Récapitulatif des fichiers modifiés/créés

### Compte AWS (manuel)

- IAM user `kubequest-s3-user` avec policy `AmazonS3FullAccess`
- Bucket `kubequest-tls7-backups-mg` (région `eu-north-1`, versioning activé)
- Bucket `kubequest-tls7-tfstate-mg` (région `eu-north-1`, versioning activé)

### Dépôt T-CLO-902-TLS_7

| Fichier | Rôle |
|---|---|
| [`kube-config/application/longhorn.yaml`](../kube-config/application/longhorn.yaml) | Ajout `backupTarget` + `backupTargetCredentialSecret` dans `defaultSettings` |
| [`kube-config/application/longhorn-backup.yaml`](../kube-config/application/longhorn-backup.yaml) | Nouvelle Application ArgoCD pour gérer Secret + RecurringJob |
| [`kube-config/longhorn-backup/secret.yaml`](../kube-config/longhorn-backup/secret.yaml) | Secret K8s `aws-backup-credentials` avec les credentials IAM |
| [`kube-config/longhorn-backup/recurring-backup.yaml`](../kube-config/longhorn-backup/recurring-backup.yaml) | RecurringJob Longhorn quotidien à 18h Paris |
| [`terraform/main.tf`](../terraform/main.tf) | Ajout `backend "s3"` pointant sur le bucket tfstate |

---

## 9. FAQ rapide

**Q : Si le cluster brûle entièrement, je perds quoi ?**
R : Rien des données utilisateur — tout est dans S3 (compte perso, séparé du cluster). On peut recréer un cluster, configurer le même `backupTarget`, et restaurer chaque volume.

**Q : Combien de temps prend un backup d'un volume de 5 Gi ?**
R : Premier backup : ~2-5 min (transfert intégral compressé). Backups suivants : <30 sec (incrémentaux delta).

**Q : Le RecurringJob backup tous les volumes ou juste certains ?**
R : Tous les volumes du **groupe `default`** — c'est-à-dire **tous les volumes nouvellement créés** par défaut. Pour exclure un volume, il faut l'éditer dans Longhorn UI et retirer le tag `default`.

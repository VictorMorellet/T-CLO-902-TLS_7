# Supervision, Alerting et Autoscaling (KEDA & Prometheus)

Ce document décrit l'architecture technique mise en place pour la supervision, les alertes automatiques et l'autoscaling des applications.

---

## 1. Stack de Supervision et Observabilité

### 1.1 Bascule vers Kubeview
L'outil de visualisation initial `kube-ops-view` a été remplacé par **Kubeview** (de Benc-UK) car le cluster bare-metal utilise des processeurs ARM64. Le conteneur initial `hjacobs/kube-ops-view` n'étant compilé que pour `x86_64`, il générait l'erreur bloquante `exec format error`.

**Correction réseau (ClusterIP vs LoadBalancer) :**
Le Chart Helm de Kubeview tente par défaut de déployer un Service de type `LoadBalancer`. Dans un cluster bare-metal sans contrôleur cloud (comme AWS ELB ou MetalLB), ce type de Service reste bloqué à l'état `<pending>`, ce qui fige la synchronisation d'ArgoCD sur le statut *Progressing*.
- **Solution** : Dans le fichier `kube-ops-view.yaml` d'ArgoCD, l'option `loadBalancer.enabled: false` a été ajoutée pour forcer la création d'un Service standard `ClusterIP`. Le trafic externe est géré par l'Ingress Traefik (classe `traefik`).

---

## 2. KEDA : Autoscaling Basé sur les Événements

Le composant `ScaledObject` de KEDA surveille la consommation CPU via Prometheus pour adapter le nombre de réplicas de l'application `kubequest-app`.

### 2.1 Configuration des Triggers et des Comportements
KEDA s'appuie sur une requête PromQL pour évaluer le besoin de scalabilité.

- **Trigger CPU** : L'autoscaler interroge l'URL locale de Prometheus pour mesurer la consommation CPU des Pods `kubequest-app`.
- **Comportement Agressif (Scale-down)** : La politique `scaleDown` est configurée avec un `periodSeconds: 15`. Cela signifie que KEDA détruit les Pods inactifs presque instantanément dès que la charge CPU redescend. Cette politique est excellente pour réduire les coûts d'infrastructure, mais demande une gestion particulière des alertes Prometheus (voir Section 3).

---

## 3. Alertes Prometheus & Alertmanager

Prometheus évalue périodiquement des règles personnalisées (définies dans `prometheus-rules.yaml`) et transfère les états d'alerte vers un Webhook Discord via Alertmanager.

### 3.1 Alerte `ApplicationDownTest`
Remplace la surveillance par défaut des boucles `CrashLoopBackOff`. 
- **Logique** : Si la métrique `kube_deployment_status_replicas_available` tombe à 0 pour un déploiement clé (comme `taxi-driver-app`), une alerte rouge ("CRITICAL") est envoyée.

### 3.2 Alerte `AITrainingFinished`
Alerte informative verte ("INFO") déclenchée dès qu'un Job Kubernetes d'entraînement IA (ex: `frozenlake-train`) se termine avec succès (Métrique `kube_job_status_succeeded > 0`).

### 3.3 Alerte `KedaScaledUp` (Le piège de la fonction Delta)
L'alerte originelle utilisait la fonction `delta(metric[2m]) > 0` pour détecter un scale-up de KEDA.
- **Le problème** : Puisque KEDA est configuré pour faire un *scale-down* très agressif (15 secondes), les pics de charge engendrés par les tests de stress (ex. `make` dans le Makefile) ne durent parfois que quelques dizaines de secondes. Au bout du cycle d'évaluation de 2 minutes, Prometheus comparait les réplicas restants au nombre de réplicas initial et constatait une différence de 0. L'alerte passait "sous le radar".
- **La solution** : Le déclencheur a été simplifié en `kube_deployment_spec_replicas > 1`. Étant donné que le déploiement de base est limité à 1 réplica, le simple dépassement de cette valeur suffit à certifier que KEDA est intervenu, garantissant un déclenchement instantané à l'évaluation.

---

## 4. Tests de Charge (Stress Test)

Le dossier `monitoring/` contient un `Makefile` permettant de simuler un pic de charge massif.

- **Fonctionnement** : Il déploie temporairement un Pod `busybox` (nommé `load-generator`) dans le namespace ciblé.
- **Charge HTTP** : Ce Pod exécute une boucle infinie générant un grand nombre de requêtes HTTP `wget` concurrentes directement vers le DNS interne du Service (ex: `http://kubequest-app`).
- **Objectif** : Cette saturation réseau et CPU déclenche immédiatement le trigger KEDA, ce qui force le cluster à multiplier les réplicas (jusqu'au `maxReplicaCount`) et lève l'alerte Discord correspondante.

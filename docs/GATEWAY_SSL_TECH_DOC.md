# Configuration du Gateway et Automatisation SSL

Ce document détaille la configuration du Gateway Nginx, qui agit comme point d'entrée principal (Reverse Proxy) vers le cluster Kubernetes, ainsi que l'automatisation de la génération des certificats HTTPS via Certbot.

---

## 1. Rôle du Gateway

Le cluster utilise une architecture d'Ingress gérée en deux temps :
1. **Le Gateway Externe (Nginx sur EC2 / Instance dédiée)** : Intercepte le trafic public (Port 80/443), s'occupe de la terminaison SSL, puis relaie les flux déchiffrés vers le contrôleur d'Ingress interne du cluster (Port 8443).
2. **L'Ingress Interne (Traefik dans K8s)** : Reçoit le trafic depuis le Gateway Nginx et effectue le routage vers les Services Kubernetes appropriés (ArgoCD, Grafana, Applications IA, etc.).

---

## 2. Automatisation (GitHub Actions)

La mise en place de ce Gateway est entièrement scriptée et automatisable via un Workflow GitHub Actions : `.github/workflows/setup-gateway.yml`.

Ce script s'exécute directement sur l'instance Gateway cible (via connexion SSH) et effectue les opérations suivantes :
- Nettoyage des anciennes configurations.
- Installation de Nginx et Stream/SSL modules.
- Configuration d'un "Stream Multiplexer" pour permettre le routage SNI sans couper le trafic existant.
- Génération et installation des certificats Let's Encrypt avec Certbot.

---

## 3. Certbot et la Gestion Multi-Domaines (Le flag `--expand`)

Lors de la déclaration d'une nouvelle application (ex: ajout de `kube-ops-view.kubequesttls7.duckdns.org` dans la stack), le certificat HTTPS doit être mis à jour pour englober ce nouveau sous-domaine.

### 3.1 Le Blocage Non-Interactif
Si l'on relance la commande `certbot --nginx -d domaine1 -d domaine2 ...` (en ayant ajouté un nouveau domaine à la liste) dans un script automatisé (avec `--non-interactive`), Certbot va paniquer et interrompre le processus avec une erreur stipulant :
> *You have an existing certificate that contains a portion of the domains you requested... Do you want to expand and replace this existing certificate with the new certificate?*

Certbot refuse de remplacer un certificat existant sans validation humaine, car cette opération "écrase" l'ancien certificat.

### 3.2 La Solution : Le paramètre `--expand`
Pour permettre au workflow GitHub Actions de tourner de manière robuste, que ce soit pour une installation vierge ou pour l'ajout d'une énième application, le paramètre `--expand` a été ajouté à la commande `certbot` :

```bash
sudo certbot --nginx --expand -d kubequesttls7.duckdns.org -d argocd.kubequesttls7.duckdns.org ... --non-interactive
```

- **Sur un serveur vierge (Installation Initiale)** : Certbot constate qu'aucun certificat n'existe, il ignore simplement le flag `--expand` et génère un certificat standard.
- **Lors d'un ajout de domaine (Mise à jour)** : Certbot constate que l'ancien certificat couvre une partie des domaines demandés. Grâce au `--expand`, il est formellement autorisé à remplacer automatiquement l'ancien certificat par le nouveau (incluant le nouveau domaine) sans demander l'intervention manuelle de l'utilisateur.

# Architecture : ArgoCD, Helm et Applications

```mermaid
graph TD
    subgraph "1. Dépôt Git (T-CLO-902)"
        direction TB
        subgraph "Définition de l'App ArgoCD"
            AppYaml["📄 kube-config/application/mon-app.yaml<br/><i>(Dit à ArgoCD où chercher le code<br/>et où le déployer)</i>"]
        end
        
        subgraph "Helm Chart (Le code source de l'App)"
            ChartDir["📁 kube-config/charts/mon-app/"]
            ChartYaml["📄 Chart.yaml<br/><i>(Méta-données)</i>"]
            Values["📄 values.yaml<br/><i>(Variables de configuration)</i>"]
            Templates["📁 templates/*.yaml<br/><i>(Manifests K8s avec variables {{ ... }})</i>"]
            
            ChartDir --> ChartYaml
            ChartDir --> Values
            ChartDir --> Templates
        end
        
        AppYaml -.->|"path: kube-config/charts/mon-app"| ChartDir
    end

    subgraph "2. Serveur ArgoCD (Dans le cluster)"
        direction TB
        ArgoController["⚙️ ArgoCD Application Controller<br/><i>(Surveille le dépôt Git en permanence)</i>"]
        HelmEngine["🛠️ Moteur de rendu Helm<br/><i>(Intégré dans ArgoCD)</i>"]
        RawYaml["📄 Manifests K8s finaux générés<br/><i>(Sans variables, pur YAML)</i>"]
        
        ArgoController -->|"1. Détecte et lit"| AppYaml
        ArgoController -->|"2. Récupère le Chart"| ChartDir
        ArgoController -->|"3. Demande le rendu"| HelmEngine
        HelmEngine -->|"4. Injecte values.yaml dans templates/"| RawYaml
    end

    subgraph "3. Cluster Kubernetes (Cible)"
        direction TB
        K8sAPI["🧠 API Kubernetes (Master)"]
        
        subgraph "Namespace applicatif (ex: ia-apps)"
            Deploy["📦 Deployment (Pods)"]
            Svc["🌐 Service"]
            Ingress["🔗 Ingress (Traefik)"]
            Job["⏳ Job (Entraînement)"]
        end
        
        RawYaml -->|"5. Synchronise (kubectl apply)"| K8sAPI
        K8sAPI --> Deploy
        K8sAPI --> Svc
        K8sAPI --> Ingress
        K8sAPI --> Job
    end

    %% Styles pour rendre le schéma plus lisible
    style AppYaml fill:#e76f51,color:#fff,stroke:#333,stroke-width:2px
    style ChartDir fill:#2a9d8f,color:#fff,stroke:#333,stroke-width:2px
    style ArgoController fill:#f4a261,stroke:#333,stroke-width:2px
    style HelmEngine fill:#e9c46a,stroke:#333,stroke-width:2px
    style K8sAPI fill:#264653,color:#fff,stroke:#333,stroke-width:2px
```

### Explication de l'enchaînement :

1. **Le point d'entrée (`application/mon-app.yaml`)** : C'est le fichier que lit ArgoCD. Ce fichier ne contient pas de code Kubernetes applicatif, il contient juste les "coordonnées" GPS de l'application (Quel dépôt Git ? Quel dossier ? Quel Namespace cible ?).
2. **Le Chart Helm (`charts/mon-app/`)** : ArgoCD suit les coordonnées et trouve le dossier Chart. Il y trouve des templates (fichiers YAML avec des "trous" comme `{{ .Values.image.tag }}`) et un fichier `values.yaml` qui remplit ces trous.
3. **Le Rendu (Helm Engine)** : ArgoCD possède un moteur Helm intégré. Il va virtuellement exécuter l'équivalent de la commande `helm template`. Cela génère des manifests Kubernetes "purs" et compréhensibles par la machine.
4. **Le Déploiement** : ArgoCD compare ces manifests générés avec ce qui tourne réellement dans le cluster. S'il y a une différence (nouveau tag d'image, nouveau port), il pousse les modifications vers l'API Kubernetes. L'Application est alors `Healthy` et `Synced`.

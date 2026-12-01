```mermaid
graph TD
    RealUser((Utilisateur))
    Admin((Administrateur))
    
    subgraph "Cluster Kubernetes"
        
        subgraph "Namespace: kubequest-app"
            App["Application Web"]
        end
        
        subgraph "Namespace: monitoring"

            Prometheus[("Prometheus")]
            NodeExporter["Node Exporter"]
            cAdvisor["cAdvisor"]
            
            Loki[("Loki")]
            Promtail["Promtail"]
            
            OTel["OpenTelemetry"]
            Tempo[("Tempo")]
            
            Grafana["Grafana"]
        end
        
        NodeExporter -- "Métriques Nodes" --> Prometheus
        cAdvisor -- "Métriques Pods" --> Prometheus
        
        App -- "Écriture des logs locaux" --> Promtail
        Promtail -- "Transfert en temps réel" --> Loki
        
        App -- "Traces" --> OTel
        OTel -- "Transfert des traces" --> Tempo
        Tempo -- "Source de données" --> Grafana
        
        Prometheus -- "Source de données" --> Grafana
        Loki -- "Source de données" --> Grafana
    end
    
    RealUser -- "Requêtes HTTP" --> App
    Admin -- "Lance le stress test" --> App
    Admin -- "Monitore" --> Grafana
    
    classDef admin fill:#EAECEE,stroke:#5D6D7E,stroke-width:2px,color:#2C3E50;
    classDef user fill:#D4EFDF,stroke:#1E8449,stroke-width:2px,color:#145A32;
    classDef app fill:#D6EAF8,stroke:#2E86C1,stroke-width:2px,color:#1B4F72;
    classDef metrics fill:#D1F2EB,stroke:#117A65,stroke-width:2px,color:#0E6251;
    classDef logs fill:#FDEBD0,stroke:#D68910,stroke-width:2px,color:#7E5109;
    classDef traces fill:#FADBD8,stroke:#922B21,stroke-width:2px,color:#641E16;
    classDef dash fill:#E8DAEF,stroke:#8E44AD,stroke-width:3px,color:#512E5F;
    
    class Admin admin;
    class RealUser user;
    class App app;
    class Prometheus,NodeExporter,cAdvisor metrics;
    class Loki,Promtail logs;
    class OTel,Tempo traces;
    class Grafana dash;
```
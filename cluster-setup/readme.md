Installer le tunnel ssh pour kubectl :
ssh -i ~/.ssh/<YOUR_KEY>.pem -L 6443:127.0.0.1:6443 ec2-user@<GATEWAY_PUBLIC_IP>
Depuis le dossier qui contient la clé pem

Ligne a taper pour ne pas préciser la config dans toutes les commandes :
export KUBECONFIG=~/.kube/config

Automatisation avec Ansible https :
Nettoyage préalable : Supprimer ou décaler les ports NodePort des autres services (ArgoCD).

Configuration CNI (Calico) : * Forcer le mode VXLAN dès l'installation.

Régler le MTU à 1440 (au lieu de 1500) pour laisser de la place à "l'enveloppe" du tunnel VXLAN sur AWS.

Installation Traefik :

Utiliser un values.yaml qui définit clairement :

service.type: NodePort

service.nodePorts.web: 30500

ports.web.containerPort: 8000

Post-Config Gateway : Automatiser la génération du fichier /etc/nginx/conf.d/ avec l'IP du Master et le port 30500.

ssh -A -J ec2-user@<GATEWAY_PUBLIC_IP> -L 8080:localhost:8080 ec2-user@10.0.7.74

kubectl port-forward svc/argocd-server -n argocd 8080:443

kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d; echo

kubectl run test-root-pod --image=alpine -n ia-apps --restart=Never --overrides='{"spec":{"securityContext":{"runAsUser":0}}}'
#!/bin/bash
GATEWAY_IP="${1:-${GATEWAY_IP:?Usage: $0 <GATEWAY_PUBLIC_IP>}}"
MASTER_IP="${MASTER_IP:-10.0.7.74}"

echo "🔄 Téléchargement du nouveau kubeconfig depuis le Master..."
ssh -J "ec2-user@${GATEWAY_IP}" "ec2-user@${MASTER_IP}" "sudo cat /etc/kubernetes/admin.conf" > ~/.kube/config

echo "✏️ Mise à jour du nom de domaine vers api-kubequesttls7.duckdns.org..."
sed -i.bak "s/${MASTER_IP}:6443/api-kubequesttls7.duckdns.org:443/g" ~/.kube/config && rm -f ~/.kube/config.bak

echo "✅ Terminé ! Vous pouvez utiliser kubectl."
kubectl get nodes

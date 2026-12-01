output "vm_ingress_public_ip" {
  description = "Public IP of vm-ingress (gateway)"
  value       = aws_eip.ingress.public_ip
}

output "kube_master_private_ip" {
  description = "Private IP of kube-1 (master)"
  value       = aws_instance.kube_master.private_ip
}

output "kube_worker_private_ip" {
  description = "Private IP of kube-2 (worker)"
  value       = aws_instance.kube_worker.private_ip
}

output "vm_monitoring_private_ip" {
  description = "Private IP of vm-monitoring"
  value       = aws_instance.vm_monitoring.private_ip
}

# Génère le contenu de l'inventory Ansible à partir des IPs Terraform
output "ansible_inventory" {
  description = "Ansible inventory generated from Terraform outputs"
  value       = <<-EOT
    [gateway]
    ${aws_eip.ingress.public_ip} ansible_user=ec2-user ansible_ssh_private_key_file=~/.ssh/kubequest-epitech-group-07.pem

    [master]
    master-node ansible_host=${aws_instance.kube_master.private_ip} ansible_user=ec2-user ansible_ssh_private_key_file=~/.ssh/kubequest-epitech-group-07.pem ansible_ssh_common_args='-o ProxyJump=ec2-user@${aws_eip.ingress.public_ip}'

    [workers]
    worker-1 ansible_host=${aws_instance.kube_worker.private_ip} ansible_user=ec2-user ansible_ssh_private_key_file=~/.ssh/kubequest-epitech-group-07.pem ansible_ssh_common_args='-o ProxyJump=ec2-user@${aws_eip.ingress.public_ip}'
  EOT
}

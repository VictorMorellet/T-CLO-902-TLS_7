variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-3"
}

variable "availability_zone" {
  description = "AWS Availability Zone"
  type        = string
  default     = "eu-west-3a"
}

variable "ssh_key_name" {
  description = "Name of the AWS key pair"
  type        = string
  default     = "kubequest-epitech-group-07"
}

variable "instance_type_ingress" {
  description = "Instance type for vm-ingress"
  type        = string
  default     = "t3.small"
}

variable "instance_type_k8s" {
  description = "Instance type for Kubernetes nodes"
  type        = string
  default     = "t3.medium"
}

variable "instance_type_monitoring" {
  description = "Instance type for vm-monitoring"
  type        = string
  default     = "t3.small"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.1.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block for the public subnet (vm-ingress)"
  type        = string
  default     = "10.1.1.0/24"
}

variable "private_subnet_cidr" {
  description = "CIDR block for the private subnet (k8s nodes + monitoring)"
  type        = string
  default     = "10.1.21.0/24"
}

variable "allowed_ssh_cidr" {
  description = "CIDR block allowed to SSH into vm-ingress (restrict to your IP/32 in terraform.tfvars)"
  type        = string
  default     = "0.0.0.0/0"
}

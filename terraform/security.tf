resource "aws_security_group" "vm_ingress" {
  name        = "kubequest-sg-ingress"
  description = "Gateway - expose HTTP/HTTPS/SSH to internet"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH access to gateway"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ssh_cidr]
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "kubequest-sg-ingress"
    Project = "T-CLO-902"
  }
}

resource "aws_security_group" "k8s_master" {
  name        = "kubequest-sg-k8s-master"
  description = "Kubernetes master - API, etcd, kubelet"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "SSH via gateway"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.vm_ingress.id]
  }

  ingress {
    description = "Kubernetes API server"
    from_port   = 6443
    to_port     = 6443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "etcd"
    from_port   = 2379
    to_port     = 2380
    protocol    = "tcp"
    cidr_blocks = [var.private_subnet_cidr]
  }

  ingress {
    description = "kubelet + metrics"
    from_port   = 10250
    to_port     = 10255
    protocol    = "tcp"
    cidr_blocks = [var.private_subnet_cidr]
  }

  ingress {
    description = "NodePort services (internal VPC / gateway proxy only)"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Calico VXLAN"
    from_port   = 4789
    to_port     = 4789
    protocol    = "udp"
    cidr_blocks = [var.private_subnet_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "kubequest-sg-k8s-master"
    Project = "T-CLO-902"
  }
}

resource "aws_security_group" "k8s_worker" {
  name        = "kubequest-sg-k8s-worker"
  description = "Kubernetes worker - kubelet, NodePort"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "SSH via gateway"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.vm_ingress.id]
  }

  ingress {
    description = "kubelet + metrics"
    from_port   = 10250
    to_port     = 10255
    protocol    = "tcp"
    cidr_blocks = [var.private_subnet_cidr]
  }

  ingress {
    description = "NodePort services (internal VPC only)"
    from_port   = 30000
    to_port     = 32767
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Calico VXLAN"
    from_port   = 4789
    to_port     = 4789
    protocol    = "udp"
    cidr_blocks = [var.private_subnet_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "kubequest-sg-k8s-worker"
    Project = "T-CLO-902"
  }
}

resource "aws_security_group" "monitoring" {
  name        = "kubequest-sg-monitoring"
  description = "Monitoring VM - Grafana, Prometheus, Loki"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "SSH via gateway"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.vm_ingress.id]
  }

  ingress {
    description = "Grafana"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Prometheus"
    from_port   = 9090
    to_port     = 9090
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  ingress {
    description = "Loki"
    from_port   = 3100
    to_port     = 3100
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "kubequest-sg-monitoring"
    Project = "T-CLO-902"
  }
}

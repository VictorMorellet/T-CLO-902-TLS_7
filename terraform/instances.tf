data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_instance" "vm_ingress" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = var.instance_type_ingress
  key_name               = var.ssh_key_name
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.vm_ingress.id]
  availability_zone      = var.availability_zone

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  tags = {
    Name    = "vm-ingress"
    Role    = "gateway"
    Project = "T-CLO-902"
  }
}

resource "aws_instance" "kube_master" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = var.instance_type_k8s
  key_name               = var.ssh_key_name
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.k8s_master.id]
  availability_zone      = var.availability_zone

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
  }

  tags = {
    Name    = "kube-1"
    Role    = "k8s-master"
    Project = "T-CLO-902"
  }
}

resource "aws_instance" "kube_worker" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = var.instance_type_k8s
  key_name               = var.ssh_key_name
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.k8s_worker.id]
  availability_zone      = var.availability_zone

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
  }

  tags = {
    Name    = "kube-2"
    Role    = "k8s-worker"
    Project = "T-CLO-902"
  }
}

resource "aws_instance" "vm_monitoring" {
  ami                    = data.aws_ami.amazon_linux_2023.id
  instance_type          = var.instance_type_monitoring
  key_name               = var.ssh_key_name
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.monitoring.id]
  availability_zone      = var.availability_zone

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  tags = {
    Name    = "vm-monitoring"
    Role    = "monitoring"
    Project = "T-CLO-902"
  }
}

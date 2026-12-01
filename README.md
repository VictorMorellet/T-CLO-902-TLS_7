# ☁️ KubeQuest – Kubernetes Infrastructure Project

## 📌 Overview

KubeQuest is a cloud computing project focused on designing and deploying a complete Kubernetes-based infrastructure.  
The objective is to build a production-ready cluster capable of hosting applications with proper observability, security, and automation.

This project demonstrates skills in:
- Kubernetes cluster management
- Cloud infrastructure provisioning
- DevOps practices (GitOps, CI/CD)
- Monitoring, logging, and security

---

## 🎯 Objectives

The project consists of two main parts:

### 1. Kubernetes Infrastructure Setup

Deploy and configure a fully functional Kubernetes cluster including:

- Ingress Controller to expose services externally  
- Dashboard to manage and visualize cluster resources  
- Monitoring Stack to collect and display metrics  
- Logging Stack to centralize and visualize logs  
- GitOps Repository to store and manage manifests  

---

### 2. Application Deployment

- Convert a Docker Compose application into Kubernetes manifests  
- Create a Helm chart for the application  
- Use an official Helm chart for the database  
- Deploy the application using GitOps (Kustomize)  
- Automate deployment and verify application health  

---

## 🏗️ Infrastructure

The project runs on AWS with 4 virtual machines:

| Node        | Role |
|------------|------|
| kube-1     | Control plane + worker |
| kube-2     | Worker node |
| ingress    | External traffic routing |
| monitoring | Metrics, logs, dashboards |

Infrastructure provisioning is done using Terraform.

---

## ⚙️ Features & Best Practices

### 🔧 Resource Management
- CPU and memory requests & limits  
- High availability with replicas  
- Pod scheduling using affinity rules  

### 🔐 Security
- Secrets for sensitive data  
- Authentication for cluster and tools  
- Policy validation using OPA  

### 💾 Storage
- Persistent volumes for database  
- Backup strategy implemented  

### 🏷️ Organization
- Proper labeling of all Kubernetes resources  

---

## 🔄 CI/CD & GitOps

- Declarative configuration using Kustomize  
- Application packaging with Helm  
- Automated deployments  
- Rollback on failure  

---

## 📊 Observability

- Metrics collection with Prometheus  
- Visualization dashboards with Grafana  
- Log aggregation with Loki  

---

## 🚀 Deployment

Typical deployment commands:

kubectl apply -f <manifests>  
kubectl apply -k <kustomize>  
helm install <release> <chart>  

---

## 🧪 Demonstration

During the project defense:

- Deploy a fresh Kubernetes cluster  
- Deploy all services live  
- Simulate load to demonstrate:  
  - Auto-scaling  
  - Failure handling  
- Show:  
  - Successful deployment  
  - Broken deployment with rollback  

---

## ⭐ Bonus Features (Optional)

- HTTPS with Let's Encrypt  
- ArgoCD for GitOps  
- Multi-tenant monitoring  
- Private Docker registry  
- Zero-downtime deployments  
- Network security improvements  

---

## 📁 Repository Structure (example)

.
├── terraform/        # Infrastructure provisioning  
├── k8s/             # Kubernetes manifests  
├── helm/            # Helm charts  
├── kustomize/       # GitOps configurations  
├── scripts/         # Automation scripts  
└── README.md  

---

## 📖 Documentation

This repository includes:
- Setup instructions  
- Deployment commands  
- Architecture explanation  

---

## 👥 Team

Project carried out as part of a cloud engineering training program.


kubectl scale deployment taxi-driver-app -n ia-apps --replicas=0
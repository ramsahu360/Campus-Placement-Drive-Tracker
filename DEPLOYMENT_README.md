# Real-Time Campus Placement & Drive Tracker — AWS EKS + Load Balancer + Docker Hub + Jenkins + Terraform

A production-style full-stack real-time placement tracking platform built with **React 19 (TypeScript + Vite)**, **Node.js 22 (Express + Socket.IO + Redis 7 Pub/Sub)**, **BullMQ Worker**, and **PostgreSQL 16 (Prisma)** — deployed end-to-end on **AWS (`ap-southeast-2`, Sydney)** using **GitHub**, **Terraform**, **Docker & Docker Hub**, **Amazon EKS + AWS Network Load Balancer (NGINX Ingress + Helm)**, and **Jenkins CI/CD**.

---

## Architecture

```mermaid
flowchart LR
    Dev["Developer PC (Windows)"] -->|git push main| GH["GitHub Repository<br/>ramsahu360/Campus-Placement-Drive-Tracker"]
    GH -->|SCM Checkout| J["Jenkins Controller EC2<br/>m7i-flex.large · 8 GB RAM · 80 GB<br/>Port 8081"]
    J -->|Stage 1: Secret Scan| GL["Gitleaks (.gitleaks.toml)"]
    J -->|Stage 2: Test & Build| N22["Node 22 Alpine"]
    J -->|Stage 3: IaC Scan| CK["Checkov"]
    J -->|Stage 4: Build + Trivy + Push| DH["Docker Hub<br/>ramsahu360/campus-placement-*"]
    J -.->|Terraform Apply| EKS["Amazon EKS Cluster (campus-placement-eks)<br/>2x c7i-flex.large Worker Nodes (AL2023)<br/>EBS CSI (gp3) + NGINX Ingress + HPA"]
    J -->|Stage 5: aws eks + helm upgrade --install| EKS
    DH -->|Pull Images| EKS
    User["User Browser"] -->|HTTP :80| NLB["AWS Network Load Balancer<br/>(*.elb.ap-southeast-2.amazonaws.com)"]
    NLB --> EKS
```

### AWS Resources Layout (`ap-southeast-2` Sydney)
| Component | AWS Resource | Purpose |
| --- | --- | --- |
| **CI/CD Controller** | EC2 `m7i-flex.large` (8 GB RAM, 80 GB, Ubuntu 26.04) | Runs Jenkins (`:8081`), Docker builds, Gitleaks, Checkov, Trivy, and Terraform |
| **Kubernetes Control Plane** | Amazon EKS `campus-placement-eks` (v1.31) | Managed K8s control plane + `vpc-cni`, `coredns`, `kube-proxy`, `aws-ebs-csi-driver` |
| **Worker Nodes** | EKS Managed Node Group `campus-placement-eks-workers` (`2 x c7i-flex.large`, AL2023) | Runs `api` (x2), `web`, `worker`, `postgres` (EBS `gp3` PVC), `redis`, and `ingress-nginx` |
| **Load Balancer** | AWS Network Load Balancer (Internet-facing) | Provisioned via `ingress-nginx` (`LoadBalancer` service) in public subnets |
| **Networking** | Multi-AZ VPC (`10.60.0.0/16`) | 2 Public Subnets (`role/elb=1`), 2 Private Subnets (`role/internal-elb=1`), IGW, NAT Gateway |

---

## Repository Structure

```text
Campus-Placement-Drive-Tracker/
├── .gitleaks.toml                     # Gitleaks allowlist for RFC 6455 sample Sec-WebSocket-Key
├── Jenkinsfile                        # 5-stage CI/CD pipeline (Push to Docker Hub -> Helm deploy on EKS)
├── package.json                       # Monorepo scripts (db:generate, test, typecheck, build)
├── backend/
│   ├── api/                           # Express + Socket.IO + Prisma API (port 4000)
│   │   └── Dockerfile                 # Targets: runner (API) & migrator (Prisma migrate + seed)
│   └── worker/                        # BullMQ background worker + Redis emitter
│       └── Dockerfile
├── frontend/                          # React 19 + Vite -> unprivileged NGINX (port 8080)
│   └── Dockerfile
├── database/
│   ├── schema.prisma                  # PostgreSQL 16 schema
│   ├── migrations/
│   └── seed.ts
├── infra/
│   ├── terraform/eks-sydney/          # Active Terraform module (Multi-AZ VPC, NAT, EKS, Node Group, EBS CSI)
│   │   ├── versions.tf
│   │   ├── variables.tf
│   │   ├── main.tf
│   │   └── outputs.tf
│   ├── k8s/scripts/
│   │   └── bootstrap-eks.sh           # Sets gp3 StorageClass, metrics-server, ingress-nginx (AWS NLB), K8s secrets
│   └── helm/campus-placement/         # Helm chart (api, web, worker, postgres, redis, HPA, NetworkPolicy)
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/
└── DEPLOYMENT_README.md               # This complete start-to-finish guide
```

---

## Prerequisites

1. **AWS Account** (Sydney `ap-southeast-2` region).
2. **GitHub Account & Repository** (`https://github.com/ramsahu360/Campus-Placement-Drive-Tracker.git`).
3. **Docker Hub Account** (`ramsahu360` with password or Personal Access Token).

---

## Step-by-Step Deployment Guide (Start to Finish)

### Phase 1: Prepare Controller EC2 (`m7i-flex.large`)

1. Launch an Ubuntu EC2 (`m7i-flex.large`, 80 GB storage) in **`ap-southeast-2` (Sydney)**.
2. Attach an **IAM Role** with permissions for EC2, VPC, IAM, and EKS (`eks:*`, `ec2:*`, `iam:*`).
3. Open Security Group inbound rules on this Controller EC2:
   - `22` (SSH) → **My IP**
   - `8081` (Jenkins UI) → **My IP**
4. SSH into the server (`ubuntu`), switch to root (`sudo su -`), and install **Docker, `kubectl`, `helm`, `terraform`, and `aws` CLI**:
   ```bash
   apt-get update && apt-get install -y git curl unzip ca-certificates gnupg

   # Docker
   curl -fsSL https://get.docker.com | sh
   usermod -aG docker ubuntu

   # kubectl
   curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
   install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl && rm -f kubectl

   # Helm
   curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

   # Terraform v1.10.5
   curl -fsSL https://releases.hashicorp.com/terraform/1.10.5/terraform_1.10.5_linux_amd64.zip -o terraform.zip
   unzip -o terraform.zip -d /usr/local/bin/ && rm -f terraform.zip

   # AWS CLI v2
   curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o awscliv2.zip
   unzip -q -o awscliv2.zip && ./aws/install --update && rm -rf aws awscliv2.zip

   # Verify
   docker --version && kubectl version --client && helm version && terraform -version && aws --version
   ```
5. Verify IAM role and clone the repository:
   ```bash
   export AWS_DEFAULT_REGION=ap-southeast-2
   aws sts get-caller-identity
   git clone https://github.com/ramsahu360/Campus-Placement-Drive-Tracker.git /opt/campus-placement
   ```

---

### Phase 2: Provision Amazon EKS Cluster in Sydney with Terraform

1. Run Terraform from `infra/terraform/eks-sydney/`:
   ```bash
   cd /opt/campus-placement/infra/terraform/eks-sydney
   terraform init
   terraform plan -out=tfplan
   terraform apply tfplan
   ```
   *(Provisioning the Multi-AZ VPC, NAT Gateway, EKS Control Plane, `2 x c7i-flex.large` AL2023 Worker Nodes, and EBS CSI Driver takes ~12–15 minutes.)*
2. Verify outputs:
   - `cluster_name = "campus-placement-eks"`
   - `aws_region = "ap-southeast-2"`

---

### Phase 3: Bootstrap EKS Addons, AWS Load Balancer & Secrets

Run the bootstrap script on the Controller EC2:
```bash
bash /opt/campus-placement/infra/k8s/scripts/bootstrap-eks.sh
```
This script automatically:
1. Updates `/root/.kube/config` via `aws eks update-kubeconfig`.
2. Creates the default `gp3` `StorageClass` (`ebs.csi.aws.com`) for PostgreSQL persistent storage.
3. Installs `metrics-server` for Horizontal Pod Autoscaler (`HPA`).
4. Installs **`ingress-nginx`** (`type=LoadBalancer`), which provisions an internet-facing **AWS Network Load Balancer** in Sydney.
5. Creates namespace `campus-placement` and secret `campus-placement-secrets`.
6. Prints your **`AWS Load Balancer DNS`** (e.g. `http://a512ba4892872483daf195023ad33be6-a7c6958f64c20bfc.elb.ap-southeast-2.amazonaws.com`).

---

### Phase 4: Set Up Jenkins Controller (`m7i-flex.large`)

1. Enable IMDSv2 hop limit `2` so the Jenkins container can use the EC2 IAM Role:
   ```bash
   TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")
   MY_ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
   aws ec2 modify-instance-metadata-options --instance-id "$MY_ID" --http-put-response-hop-limit 2 --region ap-southeast-2
   ```
2. Launch `jenkins/jenkins:lts-jdk21` on port `8081` (bind-mounting `/var/jenkins_home:/var/jenkins_home`) and install `docker-ce-cli`, `kubectl`, `helm`, and `aws` CLI inside the container:
   ```bash
   mkdir -p /var/jenkins_home && chown 1000:1000 /var/jenkins_home
   DOCKER_GID=$(stat -c '%g' /var/run/docker.sock)

   docker run -d --name jenkins-controller --restart unless-stopped \
     -p 8081:8080 -p 50000:50000 \
     --group-add "${DOCKER_GID}" \
     -v /var/jenkins_home:/var/jenkins_home \
     -v /var/run/docker.sock:/var/run/docker.sock \
     jenkins/jenkins:lts-jdk21

   docker exec -u 0 jenkins-controller bash -c '
     apt-get update && apt-get install -y ca-certificates curl gnupg unzip &&
     install -m 0755 -d /etc/apt/keyrings &&
     curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc &&
     chmod a+r /etc/apt/keyrings/docker.asc &&
     echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo $VERSION_CODENAME) stable" > /etc/apt/sources.list.d/docker.list &&
     apt-get update && apt-get install -y docker-ce-cli docker-buildx-plugin &&
     curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl" &&
     install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl && rm -f kubectl &&
     curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash &&
     curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o awscliv2.zip &&
     unzip -q -o awscliv2.zip && ./aws/install --update && rm -rf aws awscliv2.zip
   '

   docker exec jenkins-controller cat /var/jenkins_home/secrets/initialAdminPassword
   ```
3. Open **`http://<CONTROLLER_PUBLIC_IP>:8081`**, unlock Jenkins, install **Suggested Plugins**, and create your admin user.
4. Add **Docker Hub Credentials** (**Manage Jenkins → Credentials → System → Global credentials (unrestricted) → + Add Credentials**):
   - **Kind:** `Username with password`
   - **ID:** `dockerhub-creds`
   - **Username:** `ramsahu360` *(your Docker Hub username)*
   - **Password:** your Docker Hub password or Access Token

---

### Phase 5: Create & Run the Jenkins Pipeline

1. In Jenkins, click **+ New Item** → Name: `campus-placement-eks` → **Pipeline** → **OK**.
2. Under **Pipeline**:
   - **Definition:** `Pipeline script from SCM`
   - **SCM:** `Git`
   - **Repository URL:** `https://github.com/ramsahu360/Campus-Placement-Drive-Tracker.git`
   - **Branch Specifier:** `*/main`
   - **Script Path:** `Jenkinsfile`
3. Click **Save** → **Build Now**.

**Pipeline Stages (`Jenkinsfile`):**
1. **Secret Scan (`Gitleaks`)** using `.gitleaks.toml`.
2. **Build, Test & Typecheck (`Node 22`)** (`npm install`, `db:generate`, `test`, `typecheck`, `build`).
3. **IaC Security Scan (`Checkov`)** across Terraform and Dockerfiles.
4. **Build, Trivy Scan & Push to Docker Hub** (`<dockerhub_user>/campus-placement-{api,migrator,worker,web,nginx}:<commit-sha>`).
5. **Deploy to AWS EKS & Load Balancer (`Helm`)** — updates kubeconfig, reads the AWS NLB DNS, deploys all services with `helm upgrade --install`, and verifies `/readyz`.

---

## Accessing & Verifying the Deployed Website

1. **Get your live Load Balancer URL anytime:**
   ```bash
   kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='http://{.status.loadBalancer.ingress[0].hostname}{"\n"}'
   ```
2. **Open in browser (`http://`, not `https://`):**
   - Current live URL: **`http://a512ba4892872483daf195023ad33be6-a7c6958f64c20bfc.elb.ap-southeast-2.amazonaws.com`**
   - Health/Readiness JSON: **`http://a512ba4892872483daf195023ad33be6-a7c6958f64c20bfc.elb.ap-southeast-2.amazonaws.com/readyz`**
3. **Verify in AWS Console (`ap-southeast-2` Sydney):**
   - **EKS → Clusters → `campus-placement-eks`**
   - **EC2 → Load Balancers** (internet-facing NLB)
4. **Verify Pods & Ingress in CLI:**
   ```bash
   kubectl -n campus-placement get pods,svc,ingress
   ```
5. **Real-Time Multi-Tab Test:** Open the URL in two browser tabs, confirm the green **`Live WebSocket`** pill, and add/update a placement drive in Tab 1 to see Tab 2 update instantaneously.

---

## Clean Teardown (Cost Guard)

> **Important:** Always delete the Kubernetes `ingress-nginx` service (which owns the AWS Load Balancer) and `campus-placement` release **before** running `terraform destroy`, so AWS releases the Load Balancer and VPC ENIs cleanly.

```bash
# 1. Remove Helm releases (deletes AWS NLB & EBS PVC)
helm uninstall campus-placement -n campus-placement || true
kubectl delete pvc --all -n campus-placement || true
helm uninstall ingress-nginx -n ingress-nginx || true
sleep 30

# 2. Destroy EKS Cluster, Node Group, NAT Gateway & VPC
cd /opt/campus-placement/infra/terraform/eks-sydney
terraform destroy -auto-approve
```
Also stop your Controller EC2 (`m7i-flex.large`) in AWS Console when not in use, and lock ports `22` & `8081` to **My IP (`/32`)**.

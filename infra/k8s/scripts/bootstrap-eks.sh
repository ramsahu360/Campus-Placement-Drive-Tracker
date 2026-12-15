#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-campus-placement-eks}"
AWS_REGION="${AWS_REGION:-ap-southeast-2}"
DB_PASSWORD="${POSTGRES_PASSWORD:-CampusStrongPass2026}"

echo "[1/5] Updating kubeconfig for EKS cluster ${CLUSTER_NAME} (${AWS_REGION})..."
aws eks update-kubeconfig --region "${AWS_REGION}" --name "${CLUSTER_NAME}"
kubectl get nodes -o wide

echo "[2/5] Creating default gp3 StorageClass (EBS CSI Driver)..."
kubectl apply -f - <<'EOF'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: gp3
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: ebs.csi.aws.com
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Delete
parameters:
  type: gp3
  encrypted: "true"
EOF

echo "[3/5] Installing metrics-server for HPA autoscaling..."
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null 2>&1 || true
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx >/dev/null 2>&1 || true
helm repo update
helm upgrade --install metrics-server metrics-server/metrics-server \
  -n kube-system --wait --timeout 3m

echo "[4/5] Installing NGINX Ingress Controller + AWS Network Load Balancer..."
helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
  -n ingress-nginx --create-namespace \
  --set controller.service.type=LoadBalancer \
  --set 'controller.service.annotations.service\.beta\.kubernetes\.io/aws-load-balancer-type=nlb' \
  --set 'controller.service.annotations.service\.beta\.kubernetes\.io/aws-load-balancer-scheme=internet-facing' \
  --wait --timeout 5m

echo "[5/5] Creating campus-placement namespace and database secret..."
kubectl create namespace campus-placement --dry-run=client -o yaml | kubectl apply -f -
kubectl -n campus-placement create secret generic campus-placement-secrets \
  --from-literal=POSTGRES_USER=placement_user \
  --from-literal=POSTGRES_PASSWORD="${DB_PASSWORD}" \
  --from-literal=POSTGRES_DB=campus_placement \
  --from-literal=DATABASE_URL="postgresql://placement_user:${DB_PASSWORD}@campus-placement-postgres:5432/campus_placement?schema=public" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Waiting for AWS Load Balancer DNS..."
LB_DNS=""
for _ in $(seq 1 30); do
  LB_DNS=$(kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  if [[ -n "${LB_DNS}" ]]; then
    break
  fi
  sleep 5
done

echo "AWS Load Balancer DNS: http://${LB_DNS}"

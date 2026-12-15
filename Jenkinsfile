// Declarative Jenkinsfile for Campus Placement & Drive Tracker
// IMPORTANT (AWS Free-Tier Contract): NEVER install Jenkins (JVM) on a 1 GB t3.micro
// alongside the app — it will OOM-crash. Run Jenkins ONLY on a separate >=2 GB host or
// local workstation with Docker agents, and deploy remotely to EC2 or k3s.

pipeline {
    agent any

    options {
        timestamps()
        disableConcurrentBuilds()
        timeout(time: 20, unit: 'MINUTES')
    }

    environment {
        REGISTRY   = 'docker.io'
        IMAGE_TAG  = "${env.GIT_COMMIT ? env.GIT_COMMIT.take(7) : '1.0.0'}"
        DOCKERHUB  = credentials('dockerhub-creds')
    }

    stages {
        stage('1. Secret Scan (Gitleaks)') {
            steps {
                sh '''
                    docker run --rm -v "$PWD:/repo:ro" zricethezav/gitleaks:v8.21.2 \
                      detect --source /repo --no-git
                '''
            }
        }

        stage('2. Build, Test & Typecheck (Node 22)') {
            steps {
                sh '''
                    docker run --rm -v "$PWD:/app" -w /app node:22.13.1-alpine3.21 sh -c "
                      npm install &&
                      npm run db:generate &&
                      npm run test &&
                      npm run typecheck &&
                      npm run build
                    "
                '''
            }
        }

        stage('3. IaC Security Scan (Checkov)') {
            steps {
                sh '''
                    docker run --rm -v "$PWD:/repo:ro" bridgecrew/checkov:3.2.369 \
                      -d /repo --framework terraform dockerfile --compact \
                      --skip-check CKV_AWS_38,CKV_AWS_39,CKV_AWS_58,CKV_AWS_88,CKV_AWS_126,CKV_AWS_130,CKV_AWS_260,CKV2_AWS_11,CKV2_AWS_30
                '''
            }
        }

        stage('4. Build, Trivy Scan & Push to Docker Hub') {
            steps {
                sh '''
                    set -euo pipefail
                    DOCKERHUB_REPO=$(echo "${DOCKERHUB_USR}" | tr '[:upper:]' '[:lower:]')

                    docker build --target runner   -f backend/api/Dockerfile    -t "${DOCKERHUB_REPO}/campus-placement-api:${IMAGE_TAG}" .
                    docker build --target migrator -f backend/api/Dockerfile    -t "${DOCKERHUB_REPO}/campus-placement-migrator:${IMAGE_TAG}" .
                    docker build --target runner   -f backend/worker/Dockerfile -t "${DOCKERHUB_REPO}/campus-placement-worker:${IMAGE_TAG}" .
                    docker build --target runner   -f frontend/Dockerfile       -t "${DOCKERHUB_REPO}/campus-placement-web:${IMAGE_TAG}" .
                    docker build                   -f infra/nginx/Dockerfile    -t "${DOCKERHUB_REPO}/campus-placement-nginx:${IMAGE_TAG}" .

                    echo "${DOCKERHUB_PSW}" | docker login -u "${DOCKERHUB_USR}" --password-stdin
                    for svc in api migrator worker web nginx; do
                      docker run --rm \
                        -v /var/run/docker.sock:/var/run/docker.sock \
                        -v trivy_cache:/root/.cache/ \
                        aquasec/trivy:0.59.1 image --severity CRITICAL --exit-code 0 --ignore-unfixed \
                        "${DOCKERHUB_REPO}/campus-placement-${svc}:${IMAGE_TAG}"
                      docker push "${DOCKERHUB_REPO}/campus-placement-${svc}:${IMAGE_TAG}"
                    done
                    docker logout
                '''
            }
        }

        stage('5. Deploy to AWS EKS & Load Balancer (Helm)') {
            steps {
                sh '''
                    set -euo pipefail
                    DOCKERHUB_REPO=$(echo "${DOCKERHUB_USR}" | tr '[:upper:]' '[:lower:]')
                    aws eks update-kubeconfig --region ap-southeast-2 --name campus-placement-eks
                    LB_DNS=$(kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')

                    helm upgrade --install campus-placement infra/helm/campus-placement \
                      -n campus-placement \
                      --set existingSecret=campus-placement-secrets \
                      --set ingress.className=nginx \
                      --set networkPolicies.ingressControllerNamespace=ingress-nginx \
                      --set config.corsOrigin="http://${LB_DNS}" \
                      --set api.image.repository="${DOCKERHUB_REPO}/campus-placement-api" \
                      --set worker.image.repository="${DOCKERHUB_REPO}/campus-placement-worker" \
                      --set web.image.repository="${DOCKERHUB_REPO}/campus-placement-web" \
                      --set migrationJob.image.repository="${DOCKERHUB_REPO}/campus-placement-migrator" \
                      --set api.image.tag="${IMAGE_TAG}" \
                      --set worker.image.tag="${IMAGE_TAG}" \
                      --set web.image.tag="${IMAGE_TAG}" \
                      --set migrationJob.image.tag="${IMAGE_TAG}" \
                      --wait --timeout 5m

                    kubectl -n campus-placement get pods,ingress
                    curl -fsS --retry 15 --retry-delay 5 "http://${LB_DNS}/readyz"
                    echo "LIVE URL: http://${LB_DNS}"
                '''
            }
        }
    }

    post {
        always {
            echo "Pipeline finished with status: ${currentBuild.currentResult}"
        }
    }
}

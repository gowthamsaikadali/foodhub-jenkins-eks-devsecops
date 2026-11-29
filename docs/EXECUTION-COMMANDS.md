> **Older guide.** For the AWS-only, no-local-testing path use `START-HERE.md`, `docs/PATH-A-LITE-GUIDE.md` or `docs/PATH-B-FULL-EKS-GUIDE.md` instead.

# FoodHub: Execution Commands Only (start to end)

Run in order. Replace `<PLACEHOLDERS>`. Laptop = WSL2 Ubuntu. Phases 7+ cost money; do Phase 16 when done.

---
## PHASE 2: Frontend
```bash
cd foodhub-devsecops/frontend
npm ci
npm test
npm run build
```

## PHASE 3: Backend
```bash
cd foodhub-devsecops/backend
mvn -B test
mvn -B clean package
```
Fix any compile error it prints, then re-run.

## PHASE 4: MySQL + backend locally
```bash
cd foodhub-devsecops
cp .env.example .env
openssl rand -base64 48
```
Edit `.env` (DB_PASSWORD, MYSQL_ROOT_PASSWORD, JWT_SECRET, SEED_ADMIN_PASSWORD, SEED_CUSTOMER_PASSWORD).
```bash
docker compose up -d mysql
docker compose ps
set -a; . ./.env; set +a
export DB_URL='jdbc:mysql://localhost:3307/foodhub?sslMode=DISABLED&allowPublicKeyRetrieval=true&serverTimezone=UTC'
cd backend && mvn -B spring-boot:run
```
Second terminal:
```bash
sudo apt install -y jq
cd foodhub-devsecops
bash scripts/smoke-test.sh http://localhost:8080 admin@foodhub.local '<SEED_ADMIN_PASSWORD>'
```
Frontend dev (third terminal):
```bash
cd foodhub-devsecops/frontend && npm ci && npm run dev
```

## PHASE 5: Docker Compose
```bash
cd foodhub-devsecops
docker compose config -q
docker compose build
docker compose up -d
docker compose ps
docker compose logs -f backend
curl -s http://localhost:3000/api/restaurants | head -c 300
bash scripts/smoke-test.sh http://localhost:3000 admin@foodhub.local '<SEED_ADMIN_PASSWORD>'
docker exec foodhub-backend id
docker exec foodhub-frontend id
docker compose down
```
Open http://localhost:3000

## PHASE 6: GitHub
```bash
cd foodhub-devsecops
git config --global user.name "<Your Name>"
git config --global user.email "<you@example.com>"
git config --global core.autocrlf input
git init -b main
git status --short
git add .
git ls-files | grep -Ei '(\.env$|\.tfstate|\.pem$|terraform\.tfvars$|node_modules|/target/)' || echo clean
git commit -m "Initial commit: FoodHub three-tier DevSecOps project"
git remote add origin https://github.com/<YOUR_USER>/foodhub-jenkins-eks-devsecops.git
git push -u origin main
git switch -c develop
git push -u origin develop
```
GitHub website: create the empty private repo first; protect `main`; enable secret scanning.

## PHASE 7: AWS preparation
Console: root MFA, create IAM user `foodhub-admin` (MFA + access key).
```bash
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o awscliv2.zip
unzip awscliv2.zip && sudo ./aws/install
aws --version
aws configure --profile foodhub
export AWS_PROFILE=foodhub
aws sts get-caller-identity
terraform version
curl -s https://checkip.amazonaws.com
cd foodhub-devsecops/terraform/bootstrap
cp terraform.tfvars.example terraform.tfvars
```
Edit `terraform.tfvars` (`budget_email`).
```bash
terraform init
terraform plan
terraform apply
aws s3 ls | grep foodhub-tfstate
```

## PHASE 8: Terraform
```bash
cd foodhub-devsecops/terraform
```
Edit `environments/dev/backend.hcl` (bucket name). Then:
```bash
cp terraform.tfvars.example terraform.tfvars
```
Edit `terraform.tfvars`:
```hcl
state_bucket_name    = "foodhub-tfstate-<ACCOUNT_ID>-ap-south-1"
admin_cidrs          = ["<YOUR_PUBLIC_IP>/32"]
admin_principal_arns = ["arn:aws:iam::<ACCOUNT_ID>:user/foodhub-admin"]
```
```bash
terraform fmt -recursive
terraform init -backend-config=environments/dev/backend.hcl
terraform validate
terraform plan -var-file=environments/dev/dev.tfvars -out=dev.plan
terraform apply dev.plan
terraform output
aws eks update-kubeconfig --region ap-south-1 --name foodhub-dev-eks
kubectl get nodes
terraform plan -var-file=environments/dev/dev.tfvars
```

## PHASE 9: Jenkins
Laptop:
```bash
cd foodhub-devsecops/terraform
terraform output jenkins_url
terraform output jenkins_instance_id
aws ssm start-session --target <JENKINS_INSTANCE_ID>
```
On the Jenkins server:
```bash
sudo -iu ubuntu
git clone https://github.com/<YOUR_USER>/foodhub-jenkins-eks-devsecops.git
bash foodhub-jenkins-eks-devsecops/scripts/install-jenkins-tools.sh
for t in java mvn node docker trivy terraform kubectl helm aws sonar-scanner; do printf '%-14s' $t; command -v $t >/dev/null && echo OK || echo MISSING; done
aws sts get-caller-identity
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
```
Jenkins UI: open the `jenkins_url`, paste password, install suggested plugins, create admin. Install plugins: SonarQube Scanner, Pipeline Stage View, HTML Publisher, Docker Pipeline, Credentials Binding, JUnit, GitHub Integration, Timestamper, Workspace Cleanup, Pipeline Utility Steps. Add credential `github-pat` (private repo). Create Multibranch Pipeline `foodhub`: GitHub repo, script path `Jenkinsfile`.

## PHASE 10: SonarQube
Laptop:
```bash
cd foodhub-devsecops/terraform
terraform output sonarqube_url
terraform output sonarqube_instance_id
aws ssm start-session --target <SONARQUBE_INSTANCE_ID>
```
On the SonarQube server:
```bash
sudo -iu ubuntu
git clone https://github.com/<YOUR_USER>/foodhub-jenkins-eks-devsecops.git
bash foodhub-jenkins-eks-devsecops/scripts/install-sonarqube.sh
```
SonarQube UI (`http://<SONAR_ADDRESS>:9000`, admin/admin): change password, My Account > Security > generate token. Jenkins: add Secret text credential `sonar-token`; Manage Jenkins > System > SonarQube servers: name `sonarqube`, URL, token. SonarQube > Administration > Webhooks: `http://<JENKINS_PRIVATE_IP>:8080/sonarqube-webhook/`.

## PHASE 11: Trivy
```bash
cd foodhub-devsecops
trivy --version
trivy fs --config trivy.yaml .
trivy config --config trivy.yaml terraform kubernetes docker-compose.yml backend/Dockerfile frontend/Dockerfile
docker build -t foodhub-backend:scan backend
trivy image --config trivy.yaml foodhub-backend:scan
```

## PHASE 12: Pipeline
GitHub > Settings > Webhooks: `http://<JENKINS_PUBLIC_IP>:8080/github-webhook/` (application/json, push). Do Phase 13 step 1-4 before the first deploying build.
```bash
git switch develop
git commit --allow-empty -m "Trigger first pipeline run"
git push
aws ecr list-images --repository-name foodhub-backend --query 'imageIds[].imageTag'
```
Jenkins: watch develop build. Merge `develop` into `main` via Pull Request to deploy. Optional: Pipeline job `foodhub-infra`, script path `jenkins/Jenkinsfile.infra`.

## PHASE 13: EKS deployment
```bash
cd foodhub-devsecops
kubectl get nodes
bash scripts/bootstrap-cluster.sh dev
helm list -A
kubectl -n kube-system get deploy aws-load-balancer-controller
kubectl -n external-secrets get pods
kubectl -n foodhub get externalsecret
kubectl -n foodhub get secret foodhub-secrets
export ECR_REGISTRY="$(aws sts get-caller-identity --query Account --output text).dkr.ecr.ap-south-1.amazonaws.com"
aws ecr list-images --repository-name foodhub-backend --query 'imageIds[].imageTag' --output text
IMAGE_TAG=build-1 bash scripts/deploy.sh
kubectl -n foodhub rollout status deploy/foodhub-backend
kubectl -n foodhub get pods,svc,ingress,hpa
kubectl -n foodhub get ingress foodhub -o jsonpath='{.status.loadBalancer.ingress[0].hostname}{"\n"}'
bash scripts/create-admin.sh admin@yourdomain.com
curl -s http://<ALB_HOSTNAME>/api/restaurants | head -c 200
```
Optional: add `alb.ingress.kubernetes.io/inbound-cidrs: "<YOUR_IP>/32"` to `kubernetes/ingress/ingress.yaml`, redeploy. (HTTPS step skipped: no domain.)
Checks:
```bash
kubectl -n foodhub get hpa -w
kubectl -n foodhub delete pod <BACKEND_POD>
bash scripts/rollback.sh
kubectl -n foodhub rollout history deploy/foodhub-backend
```

## PHASE 14: Monitoring
```bash
cd foodhub-devsecops
bash scripts/install-monitoring.sh
kubectl -n monitoring get pods
helm list -n monitoring
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
```
Browse http://localhost:3000 (user `admin`). Another terminal:
```bash
kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090:9090
kubectl -n foodhub scale deploy/foodhub-backend --replicas=0
kubectl -n foodhub scale deploy/foodhub-backend --replicas=2
kubectl -n monitoring port-forward svc/kube-prometheus-stack-alertmanager 9093:9093
```

## PHASE 15: Validation
```bash
cd foodhub-devsecops
ALB=$(kubectl -n foodhub get ingress foodhub -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
bash scripts/smoke-test.sh "http://$ALB" admin@yourdomain.com '<ADMIN_PASSWORD>'
terraform -chdir=terraform plan -var-file=environments/dev/dev.tfvars
kubectl -n foodhub get deploy,pods,hpa,ingress,networkpolicy,externalsecret
aws rds describe-db-instances --query 'DBInstances[].[PubliclyAccessible,StorageEncrypted]'
aws ecr describe-repositories --query 'repositories[].[repositoryName,imageTagMutability,imageScanningConfiguration.scanOnPush]'
```

## PHASE 16: Cleanup (do every time you stop)
```bash
cd foodhub-devsecops
aws rds create-db-snapshot --db-instance-identifier <DB_ID> --db-snapshot-identifier foodhub-final-$(date +%Y%m%d)   # optional
bash scripts/cleanup-aws.sh
kubectl delete namespace foodhub monitoring --wait=true
terraform -chdir=terraform plan -destroy -var-file=environments/dev/dev.tfvars
terraform -chdir=terraform destroy -var-file=environments/dev/dev.tfvars
```
Verify nothing is left:
```bash
aws eks list-clusters
aws rds describe-db-instances --query 'DBInstances[].DBInstanceIdentifier'
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query 'Reservations[].Instances[].InstanceId'
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query 'NatGateways[].NatGatewayId'
aws ec2 describe-addresses --query 'Addresses[].PublicIp'
aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerName'
aws ec2 describe-volumes --filters Name=status,Values=available --query 'Volumes[].VolumeId'
aws secretsmanager list-secrets --query 'SecretList[].Name'
```

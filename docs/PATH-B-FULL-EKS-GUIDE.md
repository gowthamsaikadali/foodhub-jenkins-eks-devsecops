# PATH B: FULL (EKS). Complete step-by-step guide (all on AWS, no local testing)

Tags: **[LAPTOP]** = Windows PowerShell on your computer, **[SERVER]** = inside an EC2 server (SSM shell), **[BROWSER]** = web pages.
Time: 4-6 hours the first time. Cost: about **$14-16 per day** (estimate) from your credits. Destroy the same day (Step 17).
Code for this path: `terraform/`, `kubernetes/`, `monitoring/`, `Jenkinsfile`, `scripts/`. Do not use the `lite/` folder (that is Path A).

## What you will build
```
 GitHub --> Jenkins EC2 --> SonarQube gate --> Trivy scans --> Docker build --> ECR --> deploy to EKS
 Browser --> ALB --> frontend pods (Nginx/React) --> backend pods (Spring Boot) --> RDS MySQL (private)
 Secrets Manager --> External Secrets Operator --> Kubernetes Secret.   Prometheus + Grafana + Alertmanager monitor it.
```

---
## STEP 1: Install the tools  [LAPTOP]
```powershell
winget install Amazon.AWSCLI
winget install Hashicorp.Terraform
winget install Git.Git
winget install Kubernetes.kubectl
winget install Helm.Helm
```
Close PowerShell, open a new window. Install the **AWS Session Manager plugin** (Windows installer, AWS docs page "Install the Session Manager plugin for the AWS CLI"). Check:
```powershell
aws --version; terraform version; git --version; kubectl version --client; helm version
```
Terraform must be 1.10 or newer.

## STEP 2: Connect the CLI to your account  [BROWSER] then [LAPTOP]
1. Console > IAM > Users > **foodhub-admin** (policy `AdministratorAccess`, MFA on) > Security credentials > Create access key (CLI).
2.
```powershell
aws configure --profile foodhub
$env:AWS_PROFILE = "foodhub"
aws sts get-caller-identity
```
Region `ap-south-1`. Note the **Arn** (needed in Step 5) and the **Account** number. `InvalidClientTokenId` = dead key: create a new one.

## STEP 3: Empty-account check and credits  [LAPTOP] + [BROWSER]
```powershell
aws eks list-clusters
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query "NatGateways[].NatGatewayId"
aws ec2 describe-addresses --query "Addresses[].PublicIp"
aws ecr describe-repositories --query "repositories[].repositoryName"
aws secretsmanager list-secrets --query "SecretList[].Name"
```
All empty (also delete any old S3 bucket named `foodhub-tfstate-...` only if you are sure it is yours and unused). Billing > Credits: note balance.

## STEP 4: Unzip the project  [LAPTOP]
```powershell
cd $HOME\Desktop
Expand-Archive foodhub-devsecops.zip -DestinationPath .
cd foodhub-devsecops
```
All later commands run from this folder (the **repo root**) unless stated.

## STEP 5: Create the Terraform state bucket and budget alarm  [LAPTOP]
Why: Terraform stores its record of what it built in S3 (versioned, encrypted, locked).
```powershell
cd terraform\bootstrap
Copy-Item terraform.tfvars.example terraform.tfvars
notepad terraform.tfvars
```
Set `budget_email = "you@example.com"`. Then:
```powershell
terraform init
terraform apply
```
Type `yes`. Note the bucket name printed: `foodhub-tfstate-<ACCOUNT_ID>-ap-south-1`. Return: `cd ..\..`

## STEP 6: Configure the main Terraform  [LAPTOP]
```powershell
curl.exe -s https://checkip.amazonaws.com
cd terraform
Copy-Item terraform.tfvars.example terraform.tfvars
notepad terraform.tfvars
notepad environments\dev\backend.hcl
```
`terraform.tfvars`:
```hcl
admin_cidrs                  = ["<YOUR_IP>/32"]
admin_principal_arns         = ["arn:aws:iam::<ACCOUNT_ID>:user/foodhub-admin"]
terraform_extra_trusted_arns = ["arn:aws:iam::<ACCOUNT_ID>:user/foodhub-admin"]
state_bucket_name            = "foodhub-tfstate-<ACCOUNT_ID>-ap-south-1"
```
`backend.hcl`: replace `REPLACE_ACCOUNT_ID` in the bucket name with your account number (same bucket as Step 5). Leave `use_lockfile = true`.
Your IP must be correct or you cannot reach Jenkins, SonarQube or the cluster API.

## STEP 7: Create the infrastructure  [LAPTOP]
```powershell
terraform init -backend-config=environments/dev/backend.hcl
terraform validate
terraform plan -var-file=environments/dev/dev.tfvars -out=dev.plan
terraform apply dev.plan
terraform output
```
Takes 15-25 minutes (EKS and RDS are slow). It creates: VPC with public / private / database subnets, security groups, IAM roles, ECR, EKS (2 x c7i-flex.large nodes, KMS, add-ons), RDS MySQL with an AWS-generated password in Secrets Manager, the secrets, and the Jenkins and SonarQube servers (which then **install themselves**, see Step 9).
- `AccessDenied` / `InvalidClientTokenId`: key problem (Step 2).
- `ResourceInUseException ... access entry`: an access entry for that user already exists (old cluster of the same name). Make sure Step 3 was empty; otherwise list entries with `aws eks list-access-entries --cluster-name foodhub-dev-eks`.
- `Free Plan ... instance type`: use an allowed type in the error text in `environments/dev/dev.tfvars` (`node_instance_types`).
- Any other error: copy the full text to Claude.

## STEP 8: Connect to the cluster  [LAPTOP]
```powershell
cd ..
aws eks update-kubeconfig --region ap-south-1 --name foodhub-dev-eks
kubectl get nodes
```
Expect 2 nodes `Ready`. `Unauthorized`: your IAM user ARN is not in `admin_principal_arns`, or your IP is not in `admin_cidrs`.

## STEP 9: Wait for Jenkins and SonarQube to install themselves  [LAPTOP] then [SERVER]
About 10 minutes after Step 7. Check Jenkins:
```powershell
$JEN = terraform -chdir=terraform output -raw jenkins_instance_id
aws ssm start-session --target $JEN
```
[SERVER]
```bash
sudo tail -n 3 /var/log/foodhub-bootstrap.log
```
Wait until it shows `FOODHUB-BOOTSTRAP-DONE`. Then:
```bash
for t in java mvn node docker trivy terraform kubectl helm aws sonar-scanner; do printf '%-14s' $t; command -v $t >/dev/null && echo OK || echo MISSING; done
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
exit
```
Copy the password. Same check for SonarQube:
```powershell
$SON = terraform -chdir=terraform output -raw sonarqube_instance_id
aws ssm start-session --target $SON
```
[SERVER] `sudo tail -n 3 /var/log/foodhub-bootstrap.log` (wait for `FOODHUB-BOOTSTRAP-DONE`), `sudo docker ps` (two containers: sonarqube, postgres), `exit`.
SonarQube restarting with exit code 137 means too little memory; the default 4 GB size avoids it.

## STEP 10: Prepare the cluster once  [LAPTOP]
This installs metrics-server, the AWS Load Balancer Controller, External Secrets, and applies secrets sync, network policies and RBAC. PowerShell script (no WSL needed):
```powershell
$env:AWS_PROFILE = "foodhub"
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\windows\bootstrap-cluster.ps1
```
Check:
```powershell
kubectl -n kube-system get deploy aws-load-balancer-controller
kubectl -n external-secrets get pods
kubectl -n foodhub get externalsecret
kubectl -n foodhub get secret foodhub-backend-secrets
```
Expect the controller `2/2`, three external-secrets pods Running, ExternalSecret `SecretSynced True`, and the secret with 4 keys. (Secret name is `foodhub-backend-secrets`.)

## STEP 11: Put the code on GitHub  [BROWSER] then [LAPTOP]
1. [BROWSER] GitHub: New repository (Private, empty). Settings > Developer settings > fine-grained token, this repo only, **Contents: Read-only**.
2. [LAPTOP] (repo root):
```powershell
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
git init -b main
git add .
git ls-files | Select-String -Pattern "\.env$|\.tfstate|\.pem$|terraform\.tfvars$"
```
The last command must print nothing.
```powershell
git commit -m "FoodHub initial commit"
git remote add origin https://github.com/<YOUR_USER>/<YOUR_REPO>.git
git push -u origin main
git switch -c develop
git push -u origin develop
git switch main
```

## STEP 12: Configure Jenkins  [BROWSER]
Address: `terraform -chdir=terraform output jenkins_url`.
1. Paste the initial admin password, **Install suggested plugins**, create your admin user.
2. Manage Jenkins > Plugins: *SonarQube Scanner*, *HTML Publisher*, *Pipeline Stage View*, *GitHub Branch Source*, *Timestamper*, *JUnit*. Restart if asked.
3. Credentials > Global > Add: *Username with password*, your GitHub user + token, ID **`github-pat`**.
4. New Item > `foodhub` > **Multibranch Pipeline** > Branch Sources > GitHub > `github-pat` > repo URL > Script Path **`Jenkinsfile`** > Save. (Do not build yet.)

## STEP 13: Configure SonarQube and connect it to Jenkins  [BROWSER] + [LAPTOP]
1. `terraform -chdir=terraform output sonarqube_url`; open it; login `admin` / `admin`; set a new password.
2. My Account > Security > generate a token; copy it.
3. Administration > Configuration > Webhooks > Create: name `jenkins`, URL `http://<jenkins_private_ip>:8080/sonarqube-webhook/` where the IP comes from `terraform -chdir=terraform output jenkins_private_ip`.
4. Jenkins > Credentials > Add: *Secret text*, ID **`sonar-token`**, value = the token.
5. Jenkins > Manage Jenkins > System > **SonarQube servers** > Add: name **`sonarqube`** (exactly), URL = `terraform -chdir=terraform output sonarqube_private_url`, token `sonar-token`. Save.
6. SonarQube > Quality Gates: keep **Sonar way**. If coverage on new code blocks the first run, copy the gate, relax only the coverage condition (never security), set it as default.

## STEP 14: Run the pipeline  [BROWSER]
First build `develop` (it builds, scans and pushes images but does not deploy): Jenkins > foodhub > `develop` > Build Now > Console Output.

| Stage | Does | If it fails |
|---|---|---|
| Checkout | gets code, makes tags | repo/token |
| Dependency installation, Frontend/Backend build | `npm ci`, Maven | **first code errors appear here**: copy ~20 lines around the first `ERROR` to Claude |
| Unit testing | Vitest, JUnit | same |
| SonarQube analysis, Quality gate | uploads, waits for the verdict | token, URL or webhook; gate rules |
| Trivy filesystem / IaC | libraries, secrets, Terraform/K8s/Docker issues | fix, or document an exception with reason and expiry in `.trivyignore.yaml` |
| AWS authentication | instance role | missing instance profile |
| Docker build, Trivy image scan | images, vulnerability scan | upgrade base image/library |
| ECR push | immutable tags | permissions |
| EKS auth, Kubernetes deployment, Rollout verification, API health check | **main only**; auto-rollback on failure | see Step 15 |

Fix, `git push`, rebuild. When `develop` is green: GitHub > Pull request `develop` to `main` > merge. The `main` build deploys.
List the images:
```powershell
aws ecr list-images --repository-name foodhub-backend --query "imageIds[].imageTag"
```

## STEP 15: Open the site and create the admin  [LAPTOP]
```powershell
kubectl -n foodhub get pods
kubectl -n foodhub get ingress foodhub -o jsonpath="{.status.loadBalancer.ingress[0].hostname}"
.\scripts\windows\create-admin.ps1 admin@example.com
```
The ALB address appears after 2-4 minutes. Open `http://<ALB-hostname>` (customer) and `/admin/login` (admin). It is HTTP (no domain). To limit it to your IP, add `alb.ingress.kubernetes.io/inbound-cidrs: "<YOUR_IP>/32"` under the annotations in `kubernetes/ingress/ingress.yaml`, commit and push.
Pods not Running: `kubectl -n foodhub describe pod <pod>` and `kubectl -n foodhub logs deploy/foodhub-backend --tail=100`.

## STEP 16: Monitoring  [LAPTOP]
```powershell
.\scripts\windows\install-monitoring.ps1
kubectl -n monitoring get pods
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
```
Open http://localhost:3000 (user `admin`; the script prints how to read the password). Open the FoodHub dashboards. Press Ctrl+C to stop the port-forward.

## STEP 17: DELETE EVERYTHING  [LAPTOP]
Do this the same day.
```powershell
.\scripts\windows\cleanup-aws.ps1
terraform -chdir=terraform destroy -var-file=environments/dev/dev.tfvars
```
Type `yes`. Check nothing is left:
```powershell
aws eks list-clusters
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query "NatGateways[].NatGatewayId"
aws ec2 describe-addresses --query "Addresses[].PublicIp"
aws elbv2 describe-load-balancers --query "LoadBalancers[].LoadBalancerName"
aws ec2 describe-volumes --filters Name=status,Values=available --query "Volumes[].VolumeId"
aws secretsmanager list-secrets --query "SecretList[].Name"
```
All empty. The state bucket from Step 5 costs almost nothing and is protected on purpose; leave it. Check Billing tomorrow.

---
## Troubleshooting
| Problem | Fix |
|---|---|
| `InvalidClientTokenId` / `ExpiredToken` | create a new access key; `aws configure --profile foodhub`; `$env:AWS_PROFILE="foodhub"` |
| Cannot reach Jenkins / SonarQube / cluster | IP changed: update `admin_cidrs`, `terraform apply -var-file=environments/dev/dev.tfvars` |
| SSM 403 / TargetNotConnected | wait 5 minutes after boot; Session Manager plugin installed |
| `kubectl` Unauthorized | your ARN in `admin_principal_arns`; `aws eks update-kubeconfig` again |
| EKS access entry conflict | cluster-creator auto-admin is off in this code; remove stale entries of an old cluster or destroy/recreate |
| RDS backup retention error | dev uses 1 day; do not raise it on the Free Plan |
| SonarQube exit 137 | memory: 4 GB size + swap (default) |
| Jenkins `docker: permission denied` | [SERVER] `sudo usermod -aG docker jenkins; sudo systemctl restart jenkins` |
| `ImagePullBackOff` | tag not in ECR: list tags; deploy a tag that exists in both repos |
| `CreateContainerConfigError: secret not found` | ExternalSecret not synced: `kubectl -n foodhub describe externalsecret` |
| Frontend pod `read-only file system` | add one more `emptyDir` mount for the path in the log in `kubernetes/frontend/deployment.yaml` |
| Ingress has no address | `kubectl -n kube-system logs deploy/aws-load-balancer-controller` |
| `terraform destroy` stuck on VPC | run `.\scripts\windows\cleanup-aws.ps1`, delete leftover load balancers, retry |

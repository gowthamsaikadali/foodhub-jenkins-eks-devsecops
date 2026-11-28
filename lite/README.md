# FoodHub LITE: everything on AWS, free-plan friendly

Same app and the same three tiers, but **no EKS, no NAT gateway, no load balancer** (those are not free and cost about ₹800-950/day).

```
You -> http://<app-ip>  ->  EC2 "app" (Docker: Nginx+React, Spring Boot)  ->  RDS MySQL (private)
GitHub -> Jenkins EC2 -> tests, Trivy scans, Docker build -> ECR -> deploy to the app EC2 through AWS SSM
```

Nothing runs on your laptop except the AWS CLI, Terraform and a browser. Secrets stay in AWS Secrets Manager.

## Cost (estimates; check Billing)
- New free-plan accounts get up to $200 in credits for 6 months. This setup (2 x t3.small, RDS db.t3.micro, small disks, 2 public IPv4 addresses) is roughly **₹4,000-5,000 per month, about ₹150 per day** while running, and is paid from the credits.
- Stop Jenkins when not building (Step 9). Destroy everything when finished (Step 10).
- The free plan only allows some instance types. This project uses `t3.small` (allowed). If AWS refuses a type, you will get a clear error; pick another allowed type in `terraform.tfvars`.

## Step 0: Destroy the old EKS stack first (if it still exists)
It costs the most. From the repo root in PowerShell:
```powershell
terraform -chdir=terraform destroy -var-file=environments/dev/dev.tfvars
```
Then check: `aws eks list-clusters`, `aws ec2 describe-nat-gateways --filter Name=state,Values=available`. Both must be empty. (The old Jenkins and SonarQube servers are destroyed by this too; the lite stack creates its own.)

## Step 1: Add the lite folder to your repo
Copy this `lite` folder into the root of your repo (next to `scripts/`, `frontend/`, `backend/`). It also uses `scripts/install-jenkins-tools.sh`, `trivy.yaml` and the Dockerfiles that are already there.

## Step 2: Create everything with Terraform
```powershell
cd lite/terraform
Copy-Item terraform.tfvars.example terraform.tfvars
```
Edit `terraform.tfvars`: put your public IP (`curl https://checkip.amazonaws.com`) as `"<ip>/32"` and your email.
```powershell
$env:AWS_PROFILE="foodhub"
terraform init
terraform validate
terraform plan -out=lite.plan
terraform apply lite.plan
terraform output
```
This takes about 10 minutes (RDS is the slow part). `terraform.tfstate` is saved in this folder and contains generated secrets: never commit or share it (`.gitignore` already excludes it).
If `validate` or `plan` shows an error, it names the file and line; paste it to me.

## Step 3: Check the app server finished its setup
Wait 3-4 minutes after apply.
```powershell
$APP = terraform output -raw app_instance_id
aws ssm start-session --target $APP
```
Inside the session:
```bash
sudo tail -n 5 /var/log/foodhub-bootstrap.log
docker --version
ls /opt/foodhub
exit
```
You want `FoodHub bootstrap finished` and the files `config.env`, `deploy.sh`, `docker-compose.yml`. (If `start-session` fails, install the AWS Session Manager plugin for Windows.)

## Step 4: Set up Jenkins
```powershell
terraform output jenkins_url
$JEN = terraform output -raw jenkins_instance_id
aws ssm start-session --target $JEN
```
Inside the session:
```bash
sudo -iu ubuntu
bash ~/install-jenkins-tools.sh
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
exit
exit
```
In the browser (`jenkins_url`):
1. Paste the password, **Install suggested plugins**, create your admin user.
2. Manage Jenkins > Plugins: add *HTML Publisher*, *Timestamper*, *Pipeline Stage View*, *GitHub Branch Source* (skip SonarQube).
3. Manage Jenkins > Credentials > Global > add *Username with password*, ID `github-pat` (GitHub user + token with read access to the repo).
4. New Item > `foodhub-lite` > **Multibranch Pipeline** > Branch Sources > GitHub > your repo and `github-pat` > Build Configuration > Script Path: **`lite/Jenkinsfile`** > Save.

## Step 5: Push the code and run the pipeline
```powershell
cd ../..
git add lite
git commit -m "Add lite (free-plan) deployment"
git push origin main
```
Jenkins scans the repo and builds `main`. Watch **Console Output**. The first run is slow (10-20 minutes: Maven, npm and Trivy downloads). Stages: checkout, unit tests, Trivy fs, AWS auth, Docker build, Trivy image, push to ECR, deploy.
- A compile or test error shows up in the *Unit tests* stage. Fix it, push again.
- A Trivy HIGH/CRITICAL finding fails the build. Upgrade the named dependency or base image.

## Step 6: Open the site and get the admin password
```powershell
cd lite/terraform
terraform output app_url
terraform output admin_email
aws secretsmanager get-secret-value --secret-id foodhub-lite/admin-password --query SecretString --output text
```
Open `<app_url>` (customer site) and `<app_url>/admin/login` (admin). It is plain HTTP on the server's IP, reachable only from your IP.

## Step 7: Check it works
On the app server (`aws ssm start-session --target $APP`):
```bash
sudo docker compose -f /opt/foodhub/docker-compose.yml ps
sudo docker logs foodhub-backend-1 --tail 50
curl -s http://127.0.0.1/api/restaurants | head -c 200
```
(Container names can differ; `docker ps` shows them.)
Deploy by hand if needed: `sudo /opt/foodhub/deploy.sh build-1` (use a tag that exists in ECR).

## Step 8: Normal changes later
Edit code, `git push`. Jenkins rebuilds; `main` deploys. A failed health check rolls the server back to the previous tag automatically.

## Step 9: Save money between sessions
```powershell
aws ec2 stop-instances --instance-ids $JEN
aws ec2 stop-instances --instance-ids $APP
aws rds stop-db-instance --db-instance-identifier foodhub-lite-mysql
```
Start again later (`start-instances`, `start-db-instance`). RDS restarts itself after 7 days. Public IPs change after a stop/start: run `terraform apply -refresh-only` then `terraform output`.

## Step 10: Delete everything
```powershell
cd lite/terraform
terraform destroy
```
Verify: `aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"` and `aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"` must be empty.

## What is different from the full project
| Full (EKS) | Lite |
|---|---|
| EKS, ALB, HPA, NetworkPolicies | One EC2 with Docker Compose; security groups instead |
| External Secrets | `deploy.sh` reads Secrets Manager into memory at deploy time |
| SonarQube quality gate | Skipped (needs 4 GB RAM) |
| Prometheus/Grafana | Skipped (use CloudWatch basic metrics) |
| Terraform remote state in S3 | Local state |

## Honest status
Written but **not run**: Terraform `validate`/`apply`, the Jenkinsfile and the Docker deploy flow were never executed by the author, only syntax-checked. Expect to fix a small thing or two on the first run; paste the error and the fix is usually one line.

# PATH A: LITE. Complete step-by-step guide (all on AWS, no local testing)

Tags: **[LAPTOP]** = Windows PowerShell on your computer, **[SERVER]** = inside an EC2 server (SSM shell), **[BROWSER]** = web pages.
Time: about 2-3 hours the first time. Cost: about $2-5 per day (estimate), paid from your credits. Destroy at the end (Step 14).

## What you will build
```
 You --> EC2 "app" (Docker: Nginx+React :80 -> Spring Boot) --> RDS MySQL (private)
 GitHub --> Jenkins EC2 --> tests --> Trivy scans --> Docker build --> ECR --> deploy to app EC2 (through AWS SSM)
 (optional) SonarQube EC2 for a code-quality gate
 Secrets (DB password, JWT key, admin password) live in AWS Secrets Manager.
```
Code for this path: the `lite/` folder. Do not use the `terraform/` folder (that is Path B).

---
## STEP 1: Install the tools  [LAPTOP]
Why: these four tools talk to AWS and GitHub.
```powershell
winget install Amazon.AWSCLI
winget install Hashicorp.Terraform
winget install Git.Git
```
Close PowerShell, open a new window. Install the **AWS Session Manager plugin** (Windows installer from the AWS documentation page "Install the Session Manager plugin for the AWS CLI"). Check:
```powershell
aws --version
terraform version
git --version
```
Expect version numbers; Terraform must be 1.10 or newer (`winget upgrade Hashicorp.Terraform`).

## STEP 2: Connect the CLI to your account  [BROWSER] then [LAPTOP]
Skip if `aws sts get-caller-identity` already works with profile `foodhub`.
1. [BROWSER] Console > IAM > Users > **foodhub-admin** (create it if missing, policy `AdministratorAccess`, MFA on) > Security credentials > **Create access key** > CLI. Copy both values.
2. [LAPTOP]
```powershell
aws configure --profile foodhub
$env:AWS_PROFILE = "foodhub"
aws sts get-caller-identity
```
Enter the key, secret, region `ap-south-1`, output `json`. Expect your account id and `user/foodhub-admin`.
`InvalidClientTokenId` = wrong or deleted key: create a new key and configure again.

## STEP 3: Confirm the account is empty and check credits  [LAPTOP] + [BROWSER]
```powershell
aws eks list-clusters
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query "NatGateways[].NatGatewayId"
aws ecr describe-repositories --query "repositories[].repositoryName"
aws secretsmanager list-secrets --query "SecretList[].Name"
```
All must be empty. [BROWSER] Billing > Credits: note the balance and expiry.
Also confirm a default VPC exists: Console > VPC > Your VPCs, one marked **Default VPC = Yes**. If not: Actions > **Create default VPC**.

## STEP 4: Unzip the project  [LAPTOP]
```powershell
cd $HOME\Desktop
Expand-Archive foodhub-devsecops.zip -DestinationPath .
cd foodhub-devsecops\lite\terraform
dir
```
Expect: `main.tf variables.tf outputs.tf versions.tf terraform.tfvars.example templates`.

## STEP 5: Your settings  [LAPTOP]
```powershell
curl.exe -s https://checkip.amazonaws.com
Copy-Item terraform.tfvars.example terraform.tfvars
notepad terraform.tfvars
```
Set:
```hcl
admin_cidrs = ["<YOUR_IP>/32"]        # only this IP can open Jenkins, SonarQube and the site
admin_email = "you@example.com"
# create_sonarqube = true             # uncomment for the code-quality gate (adds a 4 GB server, about $2/day)
```
Save. If your IP changes later, edit this and run `terraform apply` again.

## STEP 6: Create everything  [LAPTOP]
```powershell
terraform init
terraform validate
terraform plan -out=lite.plan
terraform apply lite.plan
terraform output
```
- `init` downloads providers; `validate` checks the files; `plan` shows what will be created (read it); `apply` creates it. Takes about 10 minutes (RDS is slowest).
- Expect `Apply complete! Resources: N added`.
- Error on an instance type: the free plan does not allow it; use a type from the error message in `terraform.tfvars`.
- Any other error: copy the whole message to Claude.

## STEP 7: Look at what exists  [BROWSER]
Console, region **Mumbai**: EC2 (app + Jenkins [+ SonarQube]) Running; RDS `foodhub-lite-mysql` (Available after about 10 min; "Publicly accessible: No"); ECR two repositories; Secrets Manager three secrets.

## STEP 8: Wait for the servers to install themselves  [LAPTOP] then [SERVER]
The servers install their software automatically at first boot (Docker; Jenkins and all tools; SonarQube). Wait about 10 minutes after apply, then check.
```powershell
$APP = terraform output -raw app_instance_id
$JEN = terraform output -raw jenkins_instance_id
aws ssm start-session --target $JEN
```
[SERVER]
```bash
sudo tail -n 5 /var/log/foodhub-bootstrap.log
```
Expect the last line to contain `FOODHUB-BOOTSTRAP-DONE`. If it is still installing, wait and repeat. Then:
```bash
for t in java mvn node docker trivy aws; do printf '%-8s' $t; command -v $t >/dev/null && echo OK || echo MISSING; done
sudo systemctl is-active jenkins
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
exit
```
Copy the password. Repeat the `tail` check for the app server (`aws ssm start-session --target $APP`, then `ls /opt/foodhub`; expect `config.env deploy.sh docker-compose.yml`) and exit.
"TargetNotConnected": the server is still booting; wait 3-5 minutes. Plugin missing: install the Session Manager plugin (Step 1).

## STEP 9: Put the code on GitHub  [BROWSER] then [LAPTOP]
1. [BROWSER] GitHub > New repository, **Private**, no README. Settings > Developer settings > fine-grained token: this repo only, **Contents: Read-only**; copy it.
2. [LAPTOP] from the project root (the folder containing `backend`, `frontend`, `lite`):
```powershell
cd ..\..
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
git init -b main
git add .
git ls-files | Select-String -Pattern "\.env$|\.tfstate|\.pem$|terraform\.tfvars$"
```
The last command must print nothing. Then:
```powershell
git commit -m "FoodHub initial commit"
git remote add origin https://github.com/<YOUR_USER>/<YOUR_REPO>.git
git push -u origin main
```

## STEP 10: Configure Jenkins  [BROWSER]
Address: `terraform output jenkins_url` (in `lite\terraform`).
1. Paste the initial admin password, **Install suggested plugins**, create your admin user.
2. Manage Jenkins > Plugins > Available: *HTML Publisher*, *Timestamper*, *Pipeline Stage View*, *GitHub Branch Source* (and *SonarQube Scanner* if you use SonarQube). Restart if asked.
3. Manage Jenkins > Credentials > System > Global > Add: *Username with password*, username = your GitHub user, password = the token, ID **`github-pat`**.
4. New Item > `foodhub-lite` > **Multibranch Pipeline** > Branch Sources > GitHub > credentials `github-pat` > your repo URL > **Build Configuration > Script Path: `lite/Jenkinsfile`** > Save.

## STEP 11 (OPTIONAL): SonarQube  [BROWSER] + [LAPTOP]
Only if `create_sonarqube = true`. Wait for its bootstrap log (Step 8 method) to show `FOODHUB-BOOTSTRAP-DONE`.
1. `terraform output sonarqube_url`; open it; login `admin` / `admin`; set a new password.
2. My Account > Security > Generate token. Copy it.
3. Administration > Configuration > Webhooks > Create: URL `http://<jenkins_private_ip>:8080/sonarqube-webhook/` (from `terraform output jenkins_private_ip`).
4. Jenkins > Credentials > add *Secret text*, ID `sonar-token`.
5. Jenkins > Manage Jenkins > System > SonarQube servers > Add: name **`sonarqube`**, URL = `terraform output sonarqube_private_url`, token `sonar-token`. Save.
6. When running the build, tick **RUN_SONAR** (Build with Parameters).
If SonarQube dies with exit code 137 it ran out of memory: it must be a 4 GB type (the default).

## STEP 12: Run the pipeline and read it  [BROWSER]
Jenkins > foodhub-lite > main > #1 > Console Output. First run: 10-25 minutes.

| Stage | Does | If it fails |
|---|---|---|
| Checkout | gets code, makes tags `build-N`, `sha-xxxx` | repo URL or token wrong |
| Unit tests | `npm test`, `mvn test` | **most likely first error**: copy the lines to Claude |
| SonarQube + Quality gate | only with RUN_SONAR | token, URL or webhook wrong |
| Trivy filesystem scan | vulnerable libraries, leaked secrets | upgrade what it names |
| AWS authentication | uses the server's IAM role | missing instance profile |
| Docker build | builds both images | read the failing step |
| Trivy image scan | scans images, stops on HIGH/CRITICAL | upgrade base image/library |
| Push to ECR | uploads with immutable tags | permissions / repo names |
| Deploy to EC2 | SSM runs `/opt/foodhub/deploy.sh <tag>` on the app server; it checks the site answers and **rolls back** if not | read the output printed in the console |

Fix and retry: edit one file, `git push`; Jenkins checks GitHub every 5 minutes (or press **Scan Multibranch Pipeline Now**). Success: `DEPLOYED build-N` and `Final status: Success`.

## STEP 13: Open the site  [LAPTOP] + [BROWSER]
```powershell
cd lite\terraform
terraform output app_url
terraform output admin_email
aws secretsmanager get-secret-value --secret-id foodhub-lite/admin-password --query SecretString --output text
```
Customer: `<app_url>` (register, order, pay (simulated), track). Admin: `<app_url>/admin/login`. It is plain HTTP, reachable only from your IP.
Proofs for screenshots:
```powershell
aws rds describe-db-instances --query "DBInstances[].[PubliclyAccessible,StorageEncrypted]"
aws ecr list-images --repository-name foodhub-lite-backend --query "imageIds[].imageTag"
```
Expect `false true` and tags like `build-1`.

## STEP 14: DELETE EVERYTHING  [LAPTOP]
```powershell
cd <project>\lite\terraform
$env:AWS_PROFILE = "foodhub"
terraform destroy
```
Type `yes`. Then check everything is gone:
```powershell
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws ecr describe-repositories --query "repositories[].repositoryName"
aws secretsmanager list-secrets --query "SecretList[].Name"
aws ec2 describe-addresses --query "Addresses[].PublicIp"
```
All empty. Check Billing tomorrow. To pause instead: `aws ec2 stop-instances --instance-ids $APP $JEN` and `aws rds stop-db-instance --db-instance-identifier foodhub-lite-mysql` (RDS restarts itself after 7 days; public IPs change after a restart: `terraform apply -refresh-only`).

---
## Troubleshooting
| Problem | Fix |
|---|---|
| `InvalidClientTokenId` / `ExpiredToken` | new access key, `aws configure --profile foodhub`, `$env:AWS_PROFILE="foodhub"` |
| `SSM` 403 / `TargetNotConnected` | server still booting (wait 5 min); Session Manager plugin installed; the server needs its IAM instance profile (Terraform adds it) |
| Cannot open Jenkins/site | your IP changed: update `admin_cidrs`, `terraform apply` |
| No default VPC | Console > VPC > Actions > Create default VPC |
| Instance type not allowed | pick a Free-Plan-eligible type (`c7i-flex.large`, `t3.small`, `t3.micro`) |
| RDS backup retention error | lite already uses 1 day; do not raise it |
| Jenkins build `docker: permission denied` | SERVER: `sudo usermod -aG docker jenkins; sudo systemctl restart jenkins` |
| Out of memory / 137 | server too small; use `c7i-flex.large`; swap is already created |
| Deploy: `/opt/foodhub/deploy.sh: No such file` | app bootstrap unfinished: Step 8 log check |
| Deploy: health check failed | SERVER (app): `sudo docker ps -a`, `sudo docker logs <backend container>` |
| `Unit tests` fails | code error: send the 20 lines around the first `ERROR` |

# FoodHub on AWS, No Local Testing: Step-by-Step Spoon-Feed Guide

You will **not** run the app on your laptop. You will create everything on AWS and let Jenkins build and deploy it there.
Your laptop only needs: AWS CLI, Terraform, Git, a browser. All commands are **PowerShell** unless stated.

**What you will have at the end:** a working food-ordering website on AWS: React + Nginx and Spring Boot on an EC2 server, MySQL on RDS, images in ECR, built and deployed by Jenkins, secrets in AWS Secrets Manager.

**Cost:** about $2 (about ₹150-200) per day, paid from your free-plan credits. Destroy it when finished (Step 13).

**Honest warning:** the Java code, Terraform and pipeline were never run by the author. Because you skip local testing, the **first Jenkins build is where any code error will appear**. That is normal. Each error names a file and line; you paste it to Claude, fix one line, push again.

---

## The picture first

```
 You (browser) ---> EC2 "app" server  (Docker: Nginx+React on port 80, Spring Boot behind it)
                          |
                          v
                    RDS MySQL  (private: only the app server can connect)

 GitHub --push--> Jenkins EC2 --> runs tests --> Trivy security scan --> builds Docker images
                                  --> pushes images to ECR --> tells the app server to deploy (through AWS SSM)

 AWS Secrets Manager holds the DB password, the JWT key and the admin password. Nothing secret is in Git.
```

| Piece | What it is | Why we need it |
|---|---|---|
| Default VPC | The network AWS already gives every account | We avoid the NAT gateway, which costs money |
| Security groups | Firewalls | Jenkins only from your IP, site only from your IP, database only from the app server |
| EC2 "app" | A virtual server running Docker | Runs the frontend and backend containers |
| EC2 "jenkins" | A second server | Builds and deploys automatically |
| RDS MySQL | Managed database | Tier 3; AWS backs it up and patches it |
| ECR | Private Docker image storage | Jenkins pushes images, the app server pulls them |
| Secrets Manager | Vault | Passwords never appear in code |
| IAM roles | Permissions attached to the servers | Servers use AWS **without any access keys** |
| SSM | AWS remote-command service | Lets you open a shell and lets Jenkins deploy, with no SSH keys and no open port 22 |

---

## STEP 1: Install the tools on your laptop

**What and why:** these are the four tools that talk to AWS and GitHub. Nothing else is installed.

```powershell
winget install Amazon.AWSCLI
winget install Hashicorp.Terraform
winget install Git.Git
```
Close PowerShell and open a new one (so the tools are found). Then install the **AWS Session Manager plugin** (it lets `aws ssm start-session` work) from the AWS documentation page "Install the Session Manager plugin for the AWS CLI", Windows installer.

Check:
```powershell
aws --version
terraform version
git --version
```
**Expect:** version numbers. Terraform must be **1.10 or newer**. If older, run `winget upgrade Hashicorp.Terraform`.
**If a command is "not recognized":** you did not reopen PowerShell, or the install failed. Reopen and retry.

## STEP 2: Connect the AWS CLI to your account

**What and why:** the CLI needs credentials of an IAM user (not the root user) with permission to create resources. If you already did this earlier and the checks in Step 3 pass, skip to Step 3.

1. AWS Console > IAM > Users > Create user `foodhub-admin` > attach policy `AdministratorAccess` (learning account only) > turn on MFA.
2. User > Security credentials > **Create access key** > "Command Line Interface" > copy both values (shown once).
3. In PowerShell:
```powershell
aws configure --profile foodhub
```
Enter: Access key, Secret key, region `ap-south-1`, output `json`. Then:
```powershell
$env:AWS_PROFILE="foodhub"
aws sts get-caller-identity
```
**Expect:** your account id and `user/foodhub-admin`.
**Important:** `$env:AWS_PROFILE` is per window. Set it again in every new PowerShell window.

## STEP 3: Make sure the account is empty and check your credits

```powershell
aws eks list-clusters
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query "NatGateways[].NatGatewayId"
aws ecr describe-repositories --query "repositories[].repositoryName"
```
**Expect:** empty lists. Anything listed from an earlier attempt costs money and may clash with names: delete it first.
Then in the Console open **Billing > Credits** and note your balance and expiry date.

## STEP 4: Unzip the project and open the lite folder

```powershell
cd $HOME\Desktop
Expand-Archive foodhub-devsecops.zip -DestinationPath .
cd foodhub-devsecops\lite\terraform
dir
```
**Expect:** `main.tf  variables.tf  outputs.tf  versions.tf  terraform.tfvars.example  templates`.
(If your zip is somewhere else, adjust the path. Use your repo folder if you already have one: the folder named `lite` must sit next to `backend`, `frontend`, `scripts`.)

## STEP 5: Configure your settings

**What and why:** `terraform.tfvars` holds your personal values. Git ignores it. The most important value is **your public IP**: only you can open Jenkins and the website.

```powershell
curl.exe -s https://checkip.amazonaws.com
Copy-Item terraform.tfvars.example terraform.tfvars
notepad terraform.tfvars
```
Edit to:
```hcl
admin_cidrs = ["<YOUR_IP>/32"]      # example: ["49.37.10.20/32"]
admin_email = "you@example.com"
```
Save. `/32` means "exactly this one address".
**Note:** if your IP changes later (restart router, new Wi-Fi), you lose access: update this file and run `terraform apply` again.

## STEP 6: Create everything on AWS

**What each command does**
- `terraform init`: downloads the AWS provider.
- `terraform validate`: checks the files for mistakes.
- `terraform plan`: shows what *will* be created; changes nothing. Always read it.
- `terraform apply`: creates it.

```powershell
terraform init
terraform validate
terraform plan -out=lite.plan
```
**Expect (plan):** about 40 resources "to add", 0 to change, 0 to destroy.
```powershell
terraform apply lite.plan
```
Takes about 10 minutes (RDS is slowest). **Expect:** `Apply complete! Resources: N added`.
```powershell
terraform output
```
**Expect:** `app_url`, `jenkins_url`, `app_instance_id`, `jenkins_instance_id`, `rds_address`, `admin_email`.

**If `validate`/`plan` errors:** it prints the file and line. Copy the whole message to Claude. Typical causes: an argument name changed in the AWS provider, or your account has no default VPC (see Troubleshooting).
**If apply says an instance type is not allowed:** change `app_instance_type` / `jenkins_instance_type` in `terraform.tfvars` to another free-plan type (`t3.micro` is the smallest), then plan and apply again.

## STEP 7: Check what was created (Console)

Open the AWS Console, region **Mumbai (ap-south-1)**:
- **EC2 > Instances:** `foodhub-lite-app` and `foodhub-lite-jenkins`, state Running.
- **RDS > Databases:** `foodhub-lite-mysql`, status Available (can take 10 min).
- **ECR > Repositories:** `foodhub-lite-backend`, `foodhub-lite-frontend`.
- **Secrets Manager:** three secrets (JWT, admin password, and the RDS one that starts with `rds!`).
Click the RDS instance: "Publicly accessible" must say **No**.

## STEP 8: Check the app server prepared itself

**What and why:** at first boot, the server installs Docker and the AWS CLI and writes the deploy script. We confirm that finished. We use SSM (a secure shell through AWS), so no SSH key is needed.

```powershell
$APP = terraform output -raw app_instance_id
aws ssm start-session --target $APP
```
(Wait 3-4 minutes after apply if it says the instance is not connected.) You are now **inside the server**. Run:
```bash
sudo tail -n 5 /var/log/foodhub-bootstrap.log
docker --version
ls /opt/foodhub
exit
```
**Expect:** the log ends with `FoodHub bootstrap finished`; Docker version shown; the folder lists `config.env deploy.sh docker-compose.yml`.
**If the session will not start:** the Session Manager plugin is missing (Step 1), or the instance is still booting.

## STEP 9: Put the code on GitHub

**What and why:** Jenkins builds from GitHub. The code must be there.

1. github.com > New repository > name `foodhub-jenkins-eks-devsecops` (or any name) > **Private** > do not add README/.gitignore > Create.
2. From the project root (the folder that contains `backend`, `frontend`, `lite`):
```powershell
cd ..\..
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
git init -b main
git add .
git ls-files | Select-String -Pattern "\.env$|\.tfstate|\.pem$|terraform\.tfvars$"
```
The last command must print **nothing** (no secret files tracked).
```powershell
git commit -m "FoodHub initial commit"
git remote add origin https://github.com/<YOUR_USER>/<YOUR_REPO>.git
git push -u origin main
```
3. GitHub > your profile > Settings > Developer settings > **Fine-grained token**: repository access = this repo, permission **Contents: Read-only**. Copy the token (used in Step 11).

## STEP 10: Install Jenkins

**What and why:** the Jenkins server is empty. A script installs Jenkins and every tool the pipeline needs (Java, Maven, Node, Docker, Trivy, AWS CLI...). About 10 minutes.

```powershell
cd lite\terraform
$JEN = terraform output -raw jenkins_instance_id
aws ssm start-session --target $JEN
```
Inside the server:
```bash
sudo -iu ubuntu
bash ~/install-jenkins-tools.sh
```
Wait for it to end. Then:
```bash
for t in java mvn node docker trivy aws; do printf '%-8s' $t; command -v $t >/dev/null && echo OK || echo MISSING; done
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
exit
exit
```
**Expect:** all `OK`, then a long password string (copy it).
**If something says MISSING:** re-run the install script; paste the last lines if it fails.

## STEP 11: Configure Jenkins in the browser

Get the address: `terraform output jenkins_url` and open it.
1. Paste the admin password > **Install suggested plugins** > create your admin user > Save and Finish.
2. **Manage Jenkins > Plugins > Available plugins:** install *HTML Publisher*, *Timestamper*, *Pipeline Stage View*, *GitHub Branch Source*. Restart if asked.
3. **Manage Jenkins > Credentials > System > Global > Add Credentials:** Kind *Username with password*; Username = your GitHub user; Password = the token from Step 9; ID = `github-pat`.
4. **New Item:** name `foodhub-lite` > **Multibranch Pipeline** > OK.
   - Branch Sources > Add source > **GitHub** > Credentials `github-pat` > Repository HTTPS URL = your repo.
   - **Build Configuration > Script Path:** `lite/Jenkinsfile`
   - Save.

Jenkins now scans the repo, finds branch `main`, and starts a build.

## STEP 12: Watch the pipeline and understand each stage

Open **foodhub-lite > main > #1 > Console Output** (or Stage View). First run takes 10-25 minutes.

| Stage | What it does | If it fails |
|---|---|---|
| Checkout | Gets the code, makes image tags `build-1` and `sha-xxxx` | Wrong repo URL or token |
| Unit tests | `npm test` (frontend), `mvn test` (backend) | **Most likely place for the first error.** Copy the error lines |
| Trivy filesystem scan | Looks for vulnerable libraries and leaked secrets | Upgrade the library it names |
| AWS authentication | Uses the server's IAM role (no keys) | Role missing: check the EC2 has an instance profile |
| Docker build | Builds backend and frontend images | Read the failing Docker step |
| Trivy image scan | Scans the finished images; stops on HIGH/CRITICAL | Upgrade the base image/dependency |
| Push to ECR | Uploads images with immutable tags | Permission or repo name problem |
| Deploy to EC2 | Jenkins asks the app server (via SSM) to pull the images and start them; the server checks the site answers, and **rolls back** if not | Console prints the server's output |

**When a stage fails:** open Console Output, scroll to the first `ERROR`, copy about 20 lines above and below, send to Claude. Fix the one file, commit, `git push`; Jenkins rebuilds (it checks GitHub every 5 minutes, or press **Build Now** / **Scan Multibranch Pipeline Now**).
**Success looks like:** every stage green, last console lines `DEPLOYED build-N` and `Final status: Success`.

## STEP 13A: Open the website

```powershell
terraform output app_url
terraform output admin_email
aws secretsmanager get-secret-value --secret-id foodhub-lite/admin-password --query SecretString --output text
```
- Customer site: `<app_url>`: register a new customer, order food, pay (simulated), track the order.
- Admin: `<app_url>/admin/login` with the admin email and the password printed above. Accept the order, mark it Preparing, Ready, Delivered.

The site is plain **HTTP** and reachable only from your IP. (HTTPS needs a domain name; not used.)

## STEP 13B: Prove it is built the way we said

```powershell
aws rds describe-db-instances --query "DBInstances[].[PubliclyAccessible,StorageEncrypted]"
aws ecr describe-repositories --query "repositories[].[repositoryName,imageTagMutability]"
aws ecr list-images --repository-name foodhub-lite-backend --query "imageIds[].imageTag"
```
**Expect:** `false true` (private, encrypted); `IMMUTABLE`; tags like `build-1`, `sha-xxxxxxxx`.
Take screenshots: Jenkins stage view, ECR images, RDS page, the website, Secrets Manager (names only, never values).

## STEP 14: DELETE EVERYTHING when you finish

**Do this the same day.** Running servers keep using credits.
```powershell
cd <project>\lite\terraform
$env:AWS_PROFILE="foodhub"
terraform destroy
```
Type `yes`. Takes about 5-10 minutes. Then confirm nothing is left:
```powershell
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query "Reservations[].Instances[].InstanceId"
aws rds describe-db-instances --query "DBInstances[].DBInstanceIdentifier"
aws ecr describe-repositories --query "repositories[].repositoryName"
aws secretsmanager list-secrets --query "SecretList[].Name"
aws ec2 describe-addresses --query "Addresses[].PublicIp"
```
**Expect:** all empty. Check **Billing** the next day.
**Taking a break instead of deleting?** Stop (not terminate): `aws ec2 stop-instances --instance-ids $APP $JEN` and `aws rds stop-db-instance --db-instance-identifier foodhub-lite-mysql`. Disks and IP addresses still cost a little, and the public IPs change on restart (`terraform apply -refresh-only`).

---

## Troubleshooting

| Problem | Cause and fix |
|---|---|
| `No default VPC` error in plan | Your account deleted the default VPC. Console > VPC > Actions > **Create default VPC**, then run plan again |
| `terraform apply` says instance type not eligible | Change the type in `terraform.tfvars` to `t3.micro` or `t3.small` and re-apply |
| `start-session` fails / "not connected" | Wait 3-5 min after boot; install the Session Manager plugin; confirm `AWS_PROFILE` and region |
| Cannot open Jenkins in the browser | Your IP changed: update `admin_cidrs`, `terraform apply` |
| Jenkins stage `Unit tests` fails | Code error: paste the lines to Claude, fix, push |
| Trivy fails the build | Upgrade what it names; do not ignore it just to pass |
| `docker: permission denied` in a build | On the Jenkins server: `sudo usermod -aG docker jenkins; sudo systemctl restart jenkins` |
| Deploy stage fails: `/opt/foodhub/deploy.sh: No such file` | The app server's first-boot script did not finish: check `/var/log/foodhub-bootstrap.log` (Step 8) |
| Deploy output says health check failed | On the app server: `sudo docker ps -a` then `sudo docker logs <backend container>`; usually a database setting or the code |
| Site does not open | Your IP changed, or the deploy has not succeeded yet |
| Out-of-memory / very slow build | Jenkins `t3.small` is tight: set `jenkins_instance_type = "c7i-flex.large"` if allowed, else wait; swap is already on |

## One-page order of work
1 Install tools > 2 AWS profile > 3 Empty-account check > 4 Unzip > 5 `terraform.tfvars` > 6 `init, validate, plan, apply` > 7 Console check > 8 App server check > 9 Push to GitHub > 10 Install Jenkins > 11 Configure Jenkins > 12 Pipeline run and fixes > 13 Open site > 14 `terraform destroy`.

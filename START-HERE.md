# START HERE: FoodHub on AWS (nothing runs on your laptop)

You will create everything on AWS and let Jenkins build and deploy it. Your laptop only runs the AWS CLI, Terraform, Git and a browser.
Date of this package: 29 Nov 2026. Region: `ap-south-1` (Mumbai).

## Pick ONE path (do not mix them)

| | **Path A: LITE (recommended for one day)** | **Path B: FULL (EKS)** |
|---|---|---|
| Guide | `docs/PATH-A-LITE-GUIDE.md` | `docs/PATH-B-FULL-EKS-GUIDE.md` |
| Code folder | `lite/` | `terraform/`, `kubernetes/`, `monitoring/`, `Jenkinsfile` |
| Runs the app on | 1 EC2 server with Docker | EKS Kubernetes cluster behind an ALB |
| Database | RDS MySQL (private) | RDS MySQL (private) |
| Jenkins | yes (auto-installed) | yes (auto-installed) |
| SonarQube | optional | yes (auto-installed) |
| Kubernetes, autoscaling, Prometheus/Grafana | no | yes |
| Approx cost per day (estimate, paid from credits) | $2-5 (₹170-450) | $14-16 (₹1,200-1,400) |
| Effort / things that can break | lower | much higher |

**These are two different architectures.** Use the guide and the folders of one path only. The lite guide never uses `terraform/`; the full guide never uses `lite/`.
Not used anywhere in this package: Minikube. Everything runs on real AWS services.

With $75 in credits and a one-day project, both fit. Choose Path A for a reliable working app, Path B if you must show Kubernetes.

## Where each command runs (the most common source of confusion)

| Tag in the guides | Where | Examples |
|---|---|---|
| **[LAPTOP]** | Windows PowerShell on your computer | `aws ...`, `terraform ...`, `git ...`, `kubectl ...` (Path B) |
| **[SERVER]** | Inside an EC2 server, in an SSM shell opened with `aws ssm start-session --target <id>` | `sudo cat /var/lib/jenkins/...`, `docker ps` |
| **[BROWSER]** | AWS Console, Jenkins, SonarQube, GitHub, your site | clicking and pasting |

Rule: **`aws` commands are always [LAPTOP]**. Linux commands (`sudo`, `ls`, `cat`, `docker`) are always [SERVER]. Never type placeholders like `sg-JENKINS_GROUP_ID`: Terraform creates and links every security group for you.

## Every time you open a new PowerShell window (30 seconds)

```powershell
$env:AWS_PROFILE = "foodhub"
aws sts get-caller-identity
curl.exe -s https://checkip.amazonaws.com
```
1. `get-caller-identity` must print your account. If it says `InvalidClientTokenId` or `ExpiredToken`, your access key is dead: Console > IAM > Users > foodhub-admin > Security credentials > **Create access key**, then `aws configure --profile foodhub`.
2. Compare your public IP with `admin_cidrs` in your `terraform.tfvars`. If it changed (new Wi-Fi, router restart), you cannot reach Jenkins or the site: edit the file and run `terraform apply` again.

## What changed from the earlier attempt (your 15 lessons, now built in)

| # | Lesson | What the package does now |
|---|---|---|
| 1 | Credentials expired | "Every new window" check above, in both guides |
| 2 | Free Plan restricts instance types | Terraform **validation** rejects non-eligible types before AWS does |
| 3 | Jenkins needs `c7i-flex.large` | Default for Jenkins in both paths |
| 4 | SonarQube needs 4 GB | Default `c7i-flex.large`; smaller types are rejected |
| 5 | RDS backup retention must be 1 day | `dev.tfvars` and lite both use 1 |
| 6 | EKS access entries conflict | Cluster-creator auto-admin is turned **off**; you list your user in `admin_principal_arns` (validated, required) |
| 7 | Public IP must match admin CIDR | Checked at the start of every session |
| 8 | Servers did not install Jenkins/SonarQube | **user_data bootstraps install them automatically** (about 10 min after the server shows "running"); log in `/var/log/foodhub-bootstrap.log` |
| 9 | Persistent volumes | SonarQube and PostgreSQL use named Docker volumes; Jenkins data lives on the encrypted EBS disk (survives stop/start) |
| 10 | SonarQube exit 137 | 4 GB server + 2 GB swap file |
| 11, 12 | Where to run what | Tags above |
| 13 | `sg-...` placeholders | Not used; Terraform wires security groups |
| 14 | Lite vs full confusion | Two separate guides and a table above |
| 15 | Recreate reproducibly | `terraform destroy` then `apply` rebuilds both servers identically |

## Honest status
The frontend was built and unit-tested. Everything else was **written but never executed**: the Java backend was not compiled, Terraform was not `validate`d, and the pipelines, PowerShell scripts and Docker deploy flow were not run. Terraform and shell files were only syntax-checked. Expect to fix a small thing or two. Because you skip local testing, **the first Jenkins build is where code errors appear**: copy about 20 lines around the first `ERROR` to Claude, fix one file, `git push`.

## Cost safety
- Destroy everything the same day (last step of each guide). Left running, Path B uses about $14-16 of credits per day.
- Check Billing > Credits before and after.

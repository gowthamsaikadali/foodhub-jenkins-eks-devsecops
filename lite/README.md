# FoodHub LITE (Path A)

Same app, no EKS/NAT/ALB: one EC2 with Docker, RDS MySQL, Jenkins (auto-installed), optional SonarQube.

**Follow `docs/PATH-A-LITE-GUIDE.md`** (step by step, from install to destroy). Start with `START-HERE.md` at the repo root.

Folders: `terraform/` (infrastructure), `app/` (docker-compose.yml and deploy.sh that run on the app server), `Jenkinsfile` (pipeline, script path `lite/Jenkinsfile`).
Status: written but not run; Terraform and shell files syntax-checked only.

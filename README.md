# FoodHub: Three-Tier DevSecOps Project on AWS EKS with Jenkins

A food-ordering web application (like a small Swiggy/Zomato) built as a **three-tier system** and delivered through a complete **DevSecOps pipeline**: Jenkins, SonarQube, Trivy, Docker, Amazon ECR, Terraform, Amazon EKS, RDS MySQL, Secrets Manager, Prometheus and Grafana. Region: `ap-south-1` (Mumbai).

> **Start here:** open `START-HERE.md`. Pick Path A (lite, one EC2 server) or Path B (full EKS) and follow its guide in `docs/`. Everything runs on AWS; nothing needs local testing.
>
> **Purpose:** learning and portfolio project. Payments are simulated. Everything is written; the guides in `docs/` explain how to run, verify and clean up each part.

---

## 1. What the application does

**Customers** can: register and log in, browse restaurants and dishes, search foods, keep a cart, place an order, pay (simulated), track the order status, cancel while allowed, and edit their profile.

**Restaurant admins** can: manage their own restaurants, dishes and categories, see and move orders through their lifecycle, see customers who ordered from them, and view a dashboard (orders, revenue, customers).

**Order lifecycle** (enforced in code): `PLACED -> ACCEPTED -> PREPARING -> READY -> DELIVERED`, with `CANCELLED` allowed only from early states. Any other jump is rejected.

---

## 2. Architecture

```
Developer -> GitHub -> Jenkins (EC2) -> SonarQube gate -> Trivy scans -> Docker build -> ECR -> EKS
                                                                                            |
Browser -> ALB -> "/"    -> React + Nginx pods (Tier 1)                                     |
              -> "/api"  -> Spring Boot pods   (Tier 2) ----------------------------------> RDS MySQL (Tier 3, private)
Secrets Manager -> External Secrets Operator -> Kubernetes Secret -> backend pods
Prometheus + Grafana + Alertmanager monitor nodes, pods and the backend
```

| Tier | Technology | Where it runs |
|---|---|---|
| 1. Presentation | React 18, Vite, Axios, React Router, served by Nginx | EKS pods, behind the ALB |
| 2. Application | Java 21, Spring Boot 3.5, JPA, Spring Security, JWT, Flyway, Actuator, Swagger | EKS pods (private subnets) |
| 3. Data | MySQL 8 on Amazon RDS | Private DB subnets, only nodes can connect |

**Network:** one VPC, three subnet layers: public (ALB, NAT), private app (EKS nodes), private DB (RDS). Only the load balancer faces the internet.

---

## 3. Tech stack and why each piece exists

| Tool | Role | Why |
|---|---|---|
| **React + Nginx** | UI | Fast SPA; Nginx serves files and proxies `/api` to the backend |
| **Spring Boot** | REST API | Mature, secure, production-friendly Java framework |
| **MySQL + Flyway** | Data and migrations | Relational data (orders, money); Flyway versions every schema change |
| **Docker / Compose** | Packaging, local run | Same image runs on a laptop and in the cluster |
| **GitHub** | Source control | Single source of truth; triggers Jenkins |
| **Jenkins** | CI/CD | Automates build, test, scan, push, deploy, rollback |
| **SonarQube** | Code quality and SAST | Quality gate blocks bad code |
| **Trivy** | Security scanning | Dependencies, secrets, IaC and image vulnerabilities |
| **Amazon ECR** | Image registry | Private, immutable tags, scan on push |
| **Terraform** | Infrastructure as code | Repeatable, reviewable, destroyable infrastructure |
| **Amazon EKS** | Kubernetes | Self-healing, rolling updates, autoscaling |
| **AWS Load Balancer Controller** | ALB from an Ingress | Public entry point, HTTPS with ACM |
| **Secrets Manager + External Secrets** | Secrets | No passwords in Git or config files |
| **Prometheus / Grafana / Alertmanager** | Monitoring | Dashboards and alerts |

---

## 4. The CI/CD pipeline (what Jenkins does on every push)

1. Checkout the code and compute image tags (`build-N`, `sha-<commit>`)
2. Install dependencies (npm, Maven)
3. Build frontend
4. Build backend
5. Run unit tests (Vitest, JUnit 5 + Mockito)
6. SonarQube analysis
7. **Quality gate** (stops the pipeline if it fails)
8. Trivy filesystem scan (dependencies and secrets)
9. Terraform format and validate
10. Trivy IaC scan (Terraform, Kubernetes, Dockerfiles)
11. AWS authentication (EC2 instance role, no keys)
12. Docker image build
13. Trivy image scan (fails on HIGH/CRITICAL before pushing)
14. ECR login and push (immutable tags, never `latest`)
15. EKS authentication
16. Kubernetes deployment (only the `main` branch)
17. Rollout verification
18. API health check
19. Reports archived; **automatic rollback** if a deployed build fails verification

`develop` branch: builds, tests, scans and pushes images, but does **not** deploy. `main` deploys.
Infrastructure changes use a **separate manual pipeline** (`jenkins/Jenkinsfile.infra`) with plan, human approval, then apply. No pipeline destroys infrastructure.

---

## 5. Security design (DevSecOps)

- **No secrets in Git.** `.env`, personal `*.tfvars`, `*.tfstate`, `*.pem` are ignored.
- **No AWS keys anywhere.** Jenkins uses an EC2 instance profile; pods use EKS Pod Identity.
- **Database password is generated by RDS**, kept in Secrets Manager, delivered by External Secrets.
- **Prices are computed on the server.** The client cannot send a price.
- **JWT (HS256) + BCrypt**, role-based access; admins can manage only their own restaurants.
- **Containers:** non-root, read-only root filesystem, dropped capabilities, Pod Security `restricted`.
- **NetworkPolicies:** default deny, then explicit allows only.
- **Access limited to your IP:** Jenkins, SonarQube, EKS API (`admin_cidrs`, `0.0.0.0/0` is rejected by validation).
- **Pipeline gates:** SonarQube quality gate and Trivy HIGH/CRITICAL fail the build. Exceptions only in `.trivyignore.yaml` with a reason and an expiry date.
- **Encryption:** RDS storage, EKS secrets (KMS), S3 state bucket, EBS volumes. IMDSv2 on EC2.
- **Actuator** runs on a separate port (8081) that the Ingress never exposes.

---

## 6. Database (11 tables)

`roles`, `users`, `user_roles`, `restaurants`, `food_categories`, `food_items`, `carts`, `cart_items`, `orders`, `order_items`, `payments`.
Money uses `DECIMAL`; `order_items` stores a **snapshot** of name and price at order time. Constraints (CHECK, foreign keys, unique) protect data even outside the app. Diagram: `database/ER-DIAGRAM.md`.

## 7. API overview

| Area | Endpoints |
|---|---|
| Auth | `POST /api/auth/register`, `POST /api/auth/login` |
| Browse (public) | `GET /api/restaurants`, `/api/restaurants/{id}`, `/api/restaurants/{id}/foods`, `/api/foods`, `/api/categories` |
| Profile | `GET/PUT /api/users/me` |
| Cart | `GET/DELETE /api/cart`, `POST /api/cart/items`, `PUT/DELETE /api/cart/items/{foodItemId}` |
| Orders | `POST /api/orders`, `GET /api/orders/my-orders`, `GET /api/orders/{id}`, `POST /api/orders/{id}/cancel` |
| Payment | `POST /api/payments`, `GET /api/payments/{orderId}` |
| Admin | `/api/admin/restaurants`, `/api/admin/foods`, `/api/admin/categories`, `/api/admin/orders` (+ `PATCH /{id}/status`), `/api/admin/customers`, `/api/admin/dashboard` |

Interactive docs: Swagger UI at `/swagger-ui.html` on the backend.

---

## 8. Repository layout

```
foodhub-jenkins-eks-devsecops/
├── frontend/            React app (pages, components, context, services) + Nginx config + Dockerfile
├── backend/             Spring Boot app, Flyway migrations, 6 test classes, Dockerfile
├── database/            ER diagram and schema reference
├── docker/              MySQL settings for Compose
├── terraform/           bootstrap/ (state bucket + budget) and modules: vpc, iam, ecr, eks, rds, secrets, security, ci_servers
│   └── environments/    dev and prod presets and remote-state settings
├── kubernetes/          namespace, backend, frontend, ingress, autoscaling, network-policies, external-secrets, rbac, monitoring
├── monitoring/          Prometheus stack values, Alertmanager example, 2 Grafana dashboards
├── jenkins/             Terraform pipeline (Jenkinsfile.infra), Trivy report template
├── scripts/             install, bootstrap, deploy, rollback, health-check, smoke-test, cleanup
├── docs/                16 phase guides + cost, troubleshooting, interview Q&A, checklist, glossary
├── Jenkinsfile          application CI/CD pipeline
├── docker-compose.yml   local stack
├── sonar-project.properties, trivy.yaml, .trivyignore.yaml
└── .env.example, .gitignore
```

---

## 9. Run it locally (free)

Needs Docker Desktop (WSL2 on Windows), and optionally Node 20+ and JDK 21 + Maven.

```bash
cp .env.example .env              # edit the passwords; JWT_SECRET: openssl rand -base64 48
docker compose up --build         # wait until the backend is healthy
```
- Customer site: http://localhost:3000
- Admin login: http://localhost:3000/admin/login (`admin@foodhub.local` + your `SEED_ADMIN_PASSWORD`)
- Swagger: http://localhost:8080/swagger-ui.html
- Automated API test:
```bash
bash scripts/smoke-test.sh http://localhost:8080 admin@foodhub.local '<SEED_ADMIN_PASSWORD>'
```

## 10. Deploy to AWS (paid), in short

1. **Phase 7:** secure the account, configure the CLI, run `terraform/bootstrap` (state bucket + budget alarm).
2. **Phase 8:** `terraform init -backend-config=environments/dev/backend.hcl`, then `plan` and `apply` (VPC, EKS, RDS, ECR, secrets, Jenkins and SonarQube servers).
3. **Phases 9-10:** install Jenkins and SonarQube with the scripts, add plugins, token, webhook.
4. **Phase 12:** run the pipeline; images land in ECR.
5. **Phase 13:** `bash scripts/bootstrap-cluster.sh dev`, deploy, create the admin with `scripts/create-admin.sh`.
6. **Phase 14:** `bash scripts/install-monitoring.sh`.
7. **Phase 16:** **destroy everything** (`scripts/cleanup-aws.sh`, then `terraform destroy`).

## 11. Cost warning (estimates, INR)

Left running, the dev environment costs about **₹800-950 per day** (EKS control plane, 2 nodes, NAT, RDS, two EC2 servers, ALB). A practice session of 8-10 hours is about **₹250-400**. **Destroy when you finish each day.** Details: `docs/COST.md`. Set the budget alarm in Phase 7 first.

---

## 12. What is verified and what is not (honest status)

| Part | Status |
|---|---|
| React frontend | Built and unit-tested (`vite build`, 4 Vitest tests). Not yet run against a live backend. |
| Spring Boot backend | Written, **not compiled**. Run `cd backend && mvn -B test` first and fix any small error it reports. |
| Flyway SQL, Dockerfiles | Written, not executed. `docker compose config` is valid. |
| Terraform | Parsed as valid HCL, **not `terraform validate`d or applied**. |
| Kubernetes manifests | Valid YAML, not applied to a cluster. |
| Jenkinsfiles, shell scripts | Jenkinsfiles not run; scripts pass `bash -n` syntax checks only. |
| Trivy policy | Configured, not run. First scan may show findings that need triage (Phase 11). |
| Cost figures | Estimates; confirm with the AWS Pricing Calculator. |

Expect small first-run fixes. Each phase guide ends with a verification step and a troubleshooting table. If you reach an error, stop, read it, fix one thing at a time.

## 13. Learning path

Open `docs/PHASE-01-ARCHITECTURE.md` and follow the phases in order (each is in the same A-M format: what, why, how, where, directory, file, code, explanation, commands, expected output, verification, troubleshooting, checklist). Track progress in `docs/CHECKLIST.md`. Interview preparation: `docs/INTERVIEW-QA.md`.

| # | Guide | Cost |
|---|---|---|
| 1 | Architecture and prerequisites | free |
| 2 | React frontend | free |
| 3 | Spring Boot backend | free |
| 4 | MySQL, Flyway, order flow | free |
| 5 | Docker and Compose | free |
| 6 | Git and GitHub | free |
| 7 | AWS preparation | pennies |
| 8 | Terraform infrastructure | paid while running |
| 9 | Jenkins | paid while running |
| 10 | SonarQube | paid while running |
| 11 | Trivy | free |
| 12 | CI/CD pipeline | paid while running |
| 13 | EKS deployment | paid while running |
| 14 | Monitoring | paid while running |
| 15 | Final validation | paid while running |
| 16 | Production hardening and cleanup | saves money |

## 14. Possible improvements

Real payment gateway, email/SMS notifications, image uploads (S3 + CloudFront), HTTPS with a custom domain and WAF, Argo CD (GitOps), image signing (cosign), centralized logging, multi-account setup, load testing, Terraform tests.

## 15. License

Learning and portfolio use. Never add real card handling without a PCI-compliant payment provider.

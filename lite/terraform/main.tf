# FoodHub LITE: the same three tiers, but with no EKS, NAT gateway or load balancer (those are not free).
#   Tier 1+2: one EC2 running Docker (Nginx/React + Spring Boot), images pulled from ECR
#   Tier 3  : RDS MySQL (private, only the app server can connect)
#   CI/CD   : Jenkins on its own EC2 (optional)
# Uses the account's DEFAULT VPC (no NAT gateway needed). State is local: keep terraform.tfstate private (it holds generated secrets).

locals {
  name      = "foodhub-lite"
  app_cidrs = length(var.app_access_cidrs) > 0 ? var.app_access_cidrs : var.admin_cidrs
  repos     = ["foodhub-lite-backend", "foodhub-lite-frontend"]
  registry  = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"
}

data "aws_caller_identity" "current" {}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_ssm_parameter" "ubuntu_ami" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

# ---------------------------------------------------------------- security groups
resource "aws_security_group" "app" {
  name        = "${local.name}-app"
  description = "FoodHub app server"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "app_http" {
  for_each          = toset(local.app_cidrs)
  security_group_id = aws_security_group.app.id
  description       = "Website"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_egress_rule" "app_out" {
  security_group_id = aws_security_group.app.id
  description       = "Outbound (ECR, Secrets Manager, package downloads)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "jenkins" {
  name        = "${local.name}-jenkins"
  description = "Jenkins server"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "jenkins_ui" {
  for_each          = toset(var.admin_cidrs)
  security_group_id = aws_security_group.jenkins.id
  description       = "Jenkins UI"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 8080
  to_port           = 8080
}

resource "aws_vpc_security_group_egress_rule" "jenkins_out" {
  security_group_id = aws_security_group.jenkins.id
  description       = "Outbound (GitHub, package mirrors, AWS APIs)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "sonarqube" {
  count       = var.create_sonarqube ? 1 : 0
  name        = "${local.name}-sonarqube"
  description = "SonarQube server"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "sonar_ui" {
  for_each          = var.create_sonarqube ? toset(var.admin_cidrs) : toset([])
  security_group_id = aws_security_group.sonarqube[0].id
  description       = "SonarQube UI"
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 9000
  to_port           = 9000
}

resource "aws_vpc_security_group_ingress_rule" "sonar_from_jenkins" {
  count                        = var.create_sonarqube && var.create_jenkins ? 1 : 0
  security_group_id            = aws_security_group.sonarqube[0].id
  description                  = "Scanner and quality gate calls from Jenkins"
  referenced_security_group_id = aws_security_group.jenkins.id
  ip_protocol                  = "tcp"
  from_port                    = 9000
  to_port                      = 9000
}

resource "aws_vpc_security_group_ingress_rule" "jenkins_from_sonar" {
  count                        = var.create_sonarqube && var.create_jenkins ? 1 : 0
  security_group_id            = aws_security_group.jenkins.id
  description                  = "SonarQube webhook back to Jenkins"
  referenced_security_group_id = aws_security_group.sonarqube[0].id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "sonar_out" {
  count             = var.create_sonarqube ? 1 : 0
  security_group_id = aws_security_group.sonarqube[0].id
  description       = "Outbound (image pulls, updates)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "rds" {
  name        = "${local.name}-rds"
  description = "MySQL: only from the app server"
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_app" {
  security_group_id            = aws_security_group.rds.id
  description                  = "MySQL from app server"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
}

# ---------------------------------------------------------------- ECR
resource "aws_ecr_repository" "repo" {
  for_each             = toset(local.repos)
  name                 = each.value
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "repo" {
  for_each   = aws_ecr_repository.repo
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep only the last 4 images (ECR storage is limited on the free plan)"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 4 }
      action       = { type = "expire" }
    }]
  })
}

# ---------------------------------------------------------------- generated secrets
resource "random_password" "jwt" {
  length  = 64
  special = false
}

resource "random_password" "admin" {
  length      = 20
  special     = false
  min_upper   = 2
  min_lower   = 2
  min_numeric = 2
}

resource "aws_secretsmanager_secret" "jwt" {
  name                    = "${local.name}/jwt-secret"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "jwt" {
  secret_id     = aws_secretsmanager_secret.jwt.id
  secret_string = random_password.jwt.result
}

resource "aws_secretsmanager_secret" "admin" {
  name                    = "${local.name}/admin-password"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "admin" {
  secret_id     = aws_secretsmanager_secret.admin.id
  secret_string = random_password.admin.result
}

# ---------------------------------------------------------------- RDS MySQL (free-plan sized)
resource "aws_db_subnet_group" "this" {
  name       = "${local.name}-db"
  subnet_ids = data.aws_subnets.default.ids
}

resource "aws_db_parameter_group" "this" {
  name   = "${local.name}-mysql8"
  family = "mysql8.0"

  parameter {
    name  = "character_set_server"
    value = "utf8mb4"
  }
  parameter {
    name  = "collation_server"
    value = "utf8mb4_unicode_ci"
  }
  parameter {
    name  = "time_zone"
    value = "UTC"
  }
}

resource "aws_db_instance" "this" {
  identifier     = "${local.name}-mysql"
  engine         = "mysql"
  engine_version = var.db_engine_version
  instance_class = var.db_instance_class

  db_name  = "foodhub"
  username = "foodhubadmin"
  # AWS generates the password and stores it in Secrets Manager: it never appears in code.
  manage_master_user_password = true

  allocated_storage    = 20
  storage_type         = "gp3"
  storage_encrypted    = true
  db_subnet_group_name = aws_db_subnet_group.this.name
  parameter_group_name = aws_db_parameter_group.this.name

  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  multi_az               = false

  backup_retention_period    = 1
  auto_minor_version_upgrade = true
  deletion_protection        = false # learning environment: lets `terraform destroy` work
  skip_final_snapshot        = true
  apply_immediately          = true
}

# ---------------------------------------------------------------- IAM
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app" {
  name               = "${local.name}-app"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "app_ssm" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "app_ecr" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_role_policy" "app_secrets" {
  name = "read-foodhub-secrets"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["secretsmanager:GetSecretValue"]
      Resource = [
        aws_db_instance.this.master_user_secret[0].secret_arn,
        aws_secretsmanager_secret.jwt.arn,
        aws_secretsmanager_secret.admin.arn,
      ]
    }]
  })
}

resource "aws_iam_instance_profile" "app" {
  name = "${local.name}-app"
  role = aws_iam_role.app.name
}

resource "aws_iam_role" "jenkins" {
  count              = var.create_jenkins ? 1 : 0
  name               = "${local.name}-jenkins"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "jenkins_ssm" {
  count      = var.create_jenkins ? 1 : 0
  role       = aws_iam_role.jenkins[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "jenkins" {
  count = var.create_jenkins ? 1 : 0
  name  = "build-push-deploy"
  role  = aws_iam_role.jenkins[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "EcrLogin"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Sid    = "EcrPush"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer",
          "ecr:DescribeImages", "ecr:ListImages",
        ]
        Resource = [for r in aws_ecr_repository.repo : r.arn]
      },
      {
        Sid      = "FindAppServer"
        Effect   = "Allow"
        Action   = ["ec2:DescribeInstances"]
        Resource = "*"
      },
      {
        Sid      = "RunDeployScriptOnAppServerOnly"
        Effect   = "Allow"
        Action   = ["ssm:SendCommand"]
        Resource = [
          "arn:aws:ssm:${var.region}::document/AWS-RunShellScript",
          aws_instance.app.arn,
        ]
      },
      {
        Sid      = "ReadCommandResult"
        Effect   = "Allow"
        Action   = ["ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
        Resource = "*"
      },
    ]
  })
}

resource "aws_iam_role" "sonarqube" {
  count              = var.create_sonarqube ? 1 : 0
  name               = "${local.name}-sonarqube"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "sonarqube_ssm" {
  count      = var.create_sonarqube ? 1 : 0
  role       = aws_iam_role.sonarqube[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "sonarqube" {
  count = var.create_sonarqube ? 1 : 0
  name  = "${local.name}-sonarqube"
  role  = aws_iam_role.sonarqube[0].name
}

resource "aws_iam_instance_profile" "jenkins" {
  count = var.create_jenkins ? 1 : 0
  name  = "${local.name}-jenkins"
  role  = aws_iam_role.jenkins[0].name
}

# ---------------------------------------------------------------- servers
resource "aws_instance" "app" {
  ami                         = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type               = var.app_instance_type
  subnet_id                   = data.aws_subnets.default.ids[0]
  vpc_security_group_ids      = [aws_security_group.app.id]
  iam_instance_profile        = aws_iam_instance_profile.app.name
  associate_public_ip_address = true
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile("${path.module}/templates/app-user-data.sh.tftpl", {
    region          = var.region
    ecr_registry    = local.registry
    db_address      = aws_db_instance.this.address
    rds_secret_arn  = aws_db_instance.this.master_user_secret[0].secret_arn
    jwt_secret_id   = aws_secretsmanager_secret.jwt.name
    admin_secret_id = aws_secretsmanager_secret.admin.name
    admin_email     = var.admin_email
    compose_file    = file("${path.module}/../app/docker-compose.yml")
    deploy_script   = file("${path.module}/../app/deploy.sh")
  }))

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1 # containers cannot reach the instance role credentials
  }

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${local.name}-app" }
}

resource "aws_instance" "jenkins" {
  count                       = var.create_jenkins ? 1 : 0
  ami                         = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type               = var.jenkins_instance_type
  subnet_id                   = data.aws_subnets.default.ids[0]
  vpc_security_group_ids      = [aws_security_group.jenkins.id]
  iam_instance_profile        = aws_iam_instance_profile.jenkins[0].name
  associate_public_ip_address = true
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile("${path.module}/templates/jenkins-user-data.sh.tftpl", {
    install_script = file("${path.module}/../../scripts/install-jenkins-tools.sh")
  }))

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 2 # Docker builds on this host may call AWS APIs
  }

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${local.name}-jenkins" }
}

resource "aws_instance" "sonarqube" {
  count                       = var.create_sonarqube ? 1 : 0
  ami                         = data.aws_ssm_parameter.ubuntu_ami.value
  instance_type               = var.sonarqube_instance_type
  subnet_id                   = data.aws_subnets.default.ids[0]
  vpc_security_group_ids      = [aws_security_group.sonarqube[0].id]
  iam_instance_profile        = aws_iam_instance_profile.sonarqube[0].name
  associate_public_ip_address = true
  user_data_replace_on_change = true

  user_data_base64 = base64gzip(templatefile("${path.module}/templates/sonarqube-user-data.sh.tftpl", {
    install_script = file("${path.module}/../../scripts/install-sonarqube.sh")
  }))

  metadata_options {
    http_tokens                 = "required"
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${local.name}-sonarqube" }
}

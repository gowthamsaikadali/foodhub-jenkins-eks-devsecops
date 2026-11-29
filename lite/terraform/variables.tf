variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "admin_cidrs" {
  description = "Your public IP as CIDR, e.g. [\"203.0.113.7/32\"]. Find it with: curl https://checkip.amazonaws.com. Allowed to open Jenkins (8080) and the site (80)."
  type        = list(string)
  validation {
    condition     = length(var.admin_cidrs) > 0 && !contains(var.admin_cidrs, "0.0.0.0/0")
    error_message = "admin_cidrs must contain at least one address and must NOT contain 0.0.0.0/0."
  }
}

variable "app_access_cidrs" {
  description = "Optional: extra CIDRs allowed to open the website on port 80 (for showing the demo to others). Empty = only admin_cidrs."
  type        = list(string)
  default     = []
}

variable "admin_email" {
  description = "Email used for the first restaurant-admin account (the password is generated and kept in Secrets Manager)."
  type        = string
  default     = "admin@foodhub.local"
}

variable "app_instance_type" {
  description = "Free-plan eligible x86 types only. t3.small (2 GB) is the smallest that runs Spring Boot comfortably."
  type        = string
  default     = "t3.small"
  validation {
    condition     = contains(["t3.micro", "t3.small", "c7i-flex.large", "m7i-flex.large"], var.app_instance_type)
    error_message = "Use one of: t3.micro, t3.small, c7i-flex.large, m7i-flex.large (free-plan eligible, x86)."
  }
}

variable "create_jenkins" {
  description = "Create the Jenkins server. Set false if you only want the app + database."
  type        = bool
  default     = true
}

variable "jenkins_instance_type" {
  description = "Jenkins + Maven + npm + Docker builds + Trivy need about 4 GB RAM: c7i-flex.large (Free Plan eligible) is the default."
  type        = string
  default     = "c7i-flex.large"
  validation {
    condition     = contains(["t3.small", "c7i-flex.large", "m7i-flex.large"], var.jenkins_instance_type)
    error_message = "Use one of: t3.small, c7i-flex.large, m7i-flex.large."
  }
}

variable "db_instance_class" {
  type    = string
  default = "db.t3.micro"
}

variable "db_engine_version" {
  type    = string
  default = "8.0"
}

variable "create_sonarqube" {
  description = "Optional SonarQube server (code-quality gate). Needs 4 GB RAM, so it adds about $2 per day. Default off; the pipeline works without it."
  type        = bool
  default     = false
}

variable "sonarqube_instance_type" {
  type    = string
  default = "c7i-flex.large"
  validation {
    condition     = contains(["c7i-flex.large", "m7i-flex.large"], var.sonarqube_instance_type)
    error_message = "SonarQube needs 4+ GB RAM: use c7i-flex.large or m7i-flex.large."
  }
}

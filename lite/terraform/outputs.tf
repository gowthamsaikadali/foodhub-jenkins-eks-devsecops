output "app_url" {
  description = "Open this after the first successful Jenkins deploy. The public IP changes if you stop/start the instance (run: terraform apply -refresh-only)."
  value       = "http://${aws_instance.app.public_ip}"
}

output "jenkins_url" {
  value = var.create_jenkins ? "http://${aws_instance.jenkins[0].public_ip}:8080" : "Jenkins not created"
}

output "app_instance_id" {
  value = aws_instance.app.id
}

output "jenkins_instance_id" {
  value = var.create_jenkins ? aws_instance.jenkins[0].id : "Jenkins not created"
}

output "ecr_registry" {
  value = local.registry
}

output "rds_address" {
  value = aws_db_instance.this.address
}

output "admin_email" {
  value = var.admin_email
}

output "admin_password_command" {
  description = "Run this to read the generated admin password (it is never printed by Terraform)"
  value       = "aws secretsmanager get-secret-value --secret-id ${aws_secretsmanager_secret.admin.name} --query SecretString --output text"
}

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

output "sonarqube_url" {
  value = var.create_sonarqube ? "http://${aws_instance.sonarqube[0].public_ip}:9000" : "SonarQube not created (set create_sonarqube = true)"
}

output "sonarqube_private_url" {
  description = "Use this address inside Jenkins (Manage Jenkins > System > SonarQube servers)"
  value       = var.create_sonarqube ? "http://${aws_instance.sonarqube[0].private_ip}:9000" : "SonarQube not created"
}

output "jenkins_private_ip" {
  description = "Use this for the SonarQube webhook: http://<this>:8080/sonarqube-webhook/"
  value       = var.create_jenkins ? aws_instance.jenkins[0].private_ip : "Jenkins not created"
}

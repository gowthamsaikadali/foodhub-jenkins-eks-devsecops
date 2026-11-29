# Run BEFORE terraform destroy (replacement for scripts/cleanup-aws.sh).
# Removes things Kubernetes created in AWS outside Terraform (the load balancer), otherwise the VPC cannot be deleted.
. "$PSScriptRoot\common.ps1"
$Ns = if ($env:K8S_NAMESPACE) { $env:K8S_NAMESPACE } else { "foodhub" }

Write-Host "Deleting the Ingress (this removes the Application Load Balancer)..."
kubectl -n $Ns delete ingress --all --ignore-not-found
Write-Host "Waiting 90 seconds for the controller to delete the ALB..."
Start-Sleep -Seconds 90
Write-Host "Uninstalling monitoring..."
helm -n monitoring uninstall kube-prometheus-stack 2>$null
kubectl delete namespace $Ns monitoring --ignore-not-found --wait=true
Write-Host ""
Write-Host "Load balancers still present (should be empty):"
aws elbv2 describe-load-balancers --query "LoadBalancers[].LoadBalancerName" --output text
Write-Host ""
Write-Host "Now run:  terraform -chdir=terraform destroy -var-file=environments/dev/dev.tfvars"

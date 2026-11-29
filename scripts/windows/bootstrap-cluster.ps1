# One-time EKS setup from Windows PowerShell (replacement for scripts/bootstrap-cluster.sh).
#   cd <repo root>
#   $env:AWS_PROFILE = "foodhub"
#   terraform -chdir=terraform init -backend-config=environments/dev/backend.hcl
#   .\scripts\windows\bootstrap-cluster.ps1
# Installs: namespace, metrics-server, AWS Load Balancer Controller, External Secrets Operator, secrets sync, network policies, RBAC.
. "$PSScriptRoot\common.ps1"

Write-Host "==> Reading Terraform outputs"
$Region  = Tf region
$Cluster = Tf eks_cluster_name
$VpcId   = Tf vpc_id

Write-Host "==> Pointing kubectl at $Cluster"
Run aws eks update-kubeconfig --region $Region --name $Cluster
Run kubectl get nodes

Write-Host "==> Namespace"
Run kubectl apply -f kubernetes/namespace.yaml

Write-Host "==> metrics-server (needed by the autoscalers)"
Run helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/
Run helm repo update
$v = @(VersionArgs $env:METRICS_SERVER_CHART_VERSION)
Run helm upgrade --install metrics-server metrics-server/metrics-server -n kube-system @v --wait

Write-Host "==> AWS Load Balancer Controller"
Run helm repo add eks https://aws.github.io/eks-charts
Run helm repo update
$v = @(VersionArgs $env:LBC_CHART_VERSION)
Run helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller -n kube-system @v `
    --set clusterName=$Cluster --set region=$Region --set vpcId=$VpcId `
    --set serviceAccount.create=true --set serviceAccount.name=aws-load-balancer-controller --wait

Write-Host "==> External Secrets Operator"
Run helm repo add external-secrets https://charts.external-secrets.io
Run helm repo update
$v = @(VersionArgs $env:ESO_CHART_VERSION)
Run helm upgrade --install external-secrets external-secrets/external-secrets -n external-secrets --create-namespace @v `
    --set installCRDs=true --set serviceAccount.name=external-secrets --wait

Write-Host "==> Secret store + ExternalSecret (only secret NAMES pass through here, never values)"
$DbMaster = Tf db_master_secret_name
$DbConn   = Tf db_connection_secret_name
$Jwt      = Tf jwt_secret_name
Run kubectl apply -f kubernetes/external-secrets/secret-store.yaml
$rendered = Get-Content kubernetes/external-secrets/external-secret.yaml -Raw
$rendered = $rendered.Replace('${DB_MASTER_SECRET_NAME}', $DbMaster)
$rendered = $rendered.Replace('${DB_CONNECTION_SECRET_NAME}', $DbConn)
$rendered = $rendered.Replace('${JWT_SECRET_NAME}', $Jwt)
$rendered | kubectl apply -f -
if ($LASTEXITCODE -ne 0) { throw "kubectl apply of the ExternalSecret failed" }

Write-Host "==> Network policies, RBAC, backend ConfigMap and ServiceAccount"
Run kubectl apply -f kubernetes/network-policies/
Run kubectl apply -f kubernetes/rbac/
Run kubectl apply -f kubernetes/backend/serviceaccount.yaml -f kubernetes/backend/configmap.yaml

Write-Host ""
Write-Host "Cluster bootstrap finished. Check:  kubectl -n foodhub get externalsecret   (expect SecretSynced)"
Run kubectl get pods -A

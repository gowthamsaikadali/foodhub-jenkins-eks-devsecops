# Installs Prometheus, Grafana, Alertmanager and the FoodHub dashboards (replacement for scripts/install-monitoring.sh).
#   .\scripts\windows\install-monitoring.ps1
. "$PSScriptRoot\common.ps1"

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
if ($LASTEXITCODE -ne 0) { throw "creating the monitoring namespace failed" }

# Random Grafana admin password, stored only in the cluster
kubectl -n monitoring get secret grafana-admin 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    $chars = [char[]]([char]'a'..[char]'z' + [char]'A'..[char]'Z' + [char]'0'..[char]'9')
    $pw = -join (1..24 | ForEach-Object { $chars | Get-Random })
    Run kubectl -n monitoring create secret generic grafana-admin "--from-literal=admin-user=admin" "--from-literal=admin-password=$pw"
}

Run helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
Run helm repo update
$v = @(VersionArgs $env:KPS_CHART_VERSION)
Run helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack -n monitoring @v -f monitoring/kube-prometheus-stack-values.yaml --wait --timeout 10m

Write-Host "==> FoodHub ServiceMonitor and alert rules"
Run kubectl apply -f kubernetes/monitoring/

Write-Host "==> Grafana dashboards"
Get-ChildItem monitoring/dashboards/*.json | ForEach-Object {
    $name = "dashboard-" + $_.BaseName
    kubectl -n monitoring create configmap $name "--from-file=$($_.Name)=$($_.FullName)" --dry-run=client -o yaml | kubectl label --local -f - grafana_dashboard=1 -o yaml | kubectl apply -f -
    if ($LASTEXITCODE -ne 0) { throw "dashboard $name failed" }
}

Write-Host ""
Write-Host "Monitoring installed. Grafana password:"
Write-Host "  [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String((kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}')))"
Write-Host "Open Grafana:  kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80   then http://localhost:3000  (user admin)"

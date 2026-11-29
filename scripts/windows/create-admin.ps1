# Creates the first restaurant admin in the cluster (replacement for scripts/create-admin.sh).
#   .\scripts\windows\create-admin.ps1 admin@example.com
param([Parameter(Mandatory)][string]$Email)
. "$PSScriptRoot\common.ps1"
$Ns = if ($env:K8S_NAMESPACE) { $env:K8S_NAMESPACE } else { "foodhub" }

$secure = Read-Host "Choose an admin password (8+ chars, letters and digits only)" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
$Pass = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
if ($Pass -notmatch '^(?=.*[A-Za-z])(?=.*\d)[A-Za-z0-9]{8,}$') { throw "Password must be 8+ characters, letters and digits only, with at least one of each." }

# temporary Secret read by the backend only while seeding
kubectl -n $Ns create secret generic foodhub-seed "--from-literal=SEED_ADMIN_PASSWORD=$Pass" "--from-literal=SEED_ADMIN_EMAIL=$Email" --dry-run=client -o yaml | kubectl apply -f -
if ($LASTEXITCODE -ne 0) { throw "creating the temporary secret failed" }

$on  = Write-Json '{"data":{"SEED_ENABLED":"true"}}'
$off = Write-Json '{"data":{"SEED_ENABLED":"false"}}'
Run kubectl -n $Ns patch configmap foodhub-backend-config --type merge --patch-file $on
Run kubectl -n $Ns rollout restart deployment/foodhub-backend
Run kubectl -n $Ns rollout status deployment/foodhub-backend --timeout=300s

Write-Host "Admin created. Removing the temporary secret and switching seeding off..."
Run kubectl -n $Ns delete secret foodhub-seed
Run kubectl -n $Ns patch configmap foodhub-backend-config --type merge --patch-file $off
Run kubectl -n $Ns rollout restart deployment/foodhub-backend
Run kubectl -n $Ns rollout status deployment/foodhub-backend --timeout=300s
Remove-Item $on, $off -ErrorAction SilentlyContinue
Write-Host "Done. Log in at /admin/login with $Email"

# Used with: terraform init -reconfigure -backend-config=environments/dev/backend.hcl
bucket       = "foodhub-tfstate-762131619075-ap-south-1"
key          = "foodhub/dev/terraform.tfstate"
region       = "ap-south-1"
encrypt      = true
use_lockfile = true

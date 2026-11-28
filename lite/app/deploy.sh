#!/usr/bin/env bash
# Runs ON the app server (as root, normally through AWS SSM from Jenkins):   /opt/foodhub/deploy.sh build-12
# Pulls the images with that exact tag, starts them, checks the site answers, and rolls back to the previous tag if not.
set -euo pipefail
export PATH=/usr/local/bin:/usr/bin:/bin:$PATH
DIR=/opt/foodhub
cd "$DIR"
set -a; . "$DIR/config.env"; set +a

TAG="${1:?usage: deploy.sh <image-tag>}"
[ "$TAG" != "latest" ] || { echo "Refusing to deploy the 'latest' tag"; exit 1; }
PREV="$(cat "$DIR/last_good_tag" 2>/dev/null || true)"

sm() { aws secretsmanager get-secret-value --region "$AWS_REGION" --secret-id "$1" --query SecretString --output text; }

# Secrets live only in this process's environment (no file on disk).
RDS_JSON="$(sm "$RDS_SECRET_ARN")"
export DB_URL="jdbc:mysql://${DB_ADDRESS}:3306/${DB_NAME}?sslMode=REQUIRED&serverTimezone=UTC"
export DB_USERNAME="$(echo "$RDS_JSON" | jq -r .username)"
export DB_PASSWORD="$(echo "$RDS_JSON" | jq -r .password)"
export JWT_SECRET="$(sm "$JWT_SECRET_ID")"
export SEED_ADMIN_EMAIL="$ADMIN_EMAIL"
export SEED_ADMIN_PASSWORD="$(sm "$ADMIN_SECRET_ID")"
export ECR_REGISTRY
export IMAGE_TAG="$TAG"

aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ECR_REGISTRY"

echo "==> Pulling images for $TAG"
docker compose pull
echo "==> Starting"
docker compose up -d --remove-orphans

healthy() {
  for i in $(seq 1 40); do
    if curl -fsS -o /dev/null http://127.0.0.1/api/restaurants; then return 0; fi
    sleep 10
  done
  return 1
}

if healthy; then
  echo "$TAG" > "$DIR/last_good_tag"
  docker image prune -f >/dev/null || true
  echo "DEPLOYED $TAG"
else
  echo "Health check failed for $TAG. Last backend log lines:"
  docker compose logs --tail=80 backend || true
  if [ -n "$PREV" ] && [ "$PREV" != "$TAG" ]; then
    export IMAGE_TAG="$PREV"
    docker compose up -d --remove-orphans
    echo "ROLLED BACK to $PREV"
  fi
  exit 1
fi

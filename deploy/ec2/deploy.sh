#!/usr/bin/env bash
# Deploy OrderFlow on the single EC2 host.
#
#   sudo bash deploy.sh <image-tag>        e.g. sudo bash deploy.sh 7ded466
#
# What it does, in order:
#   1. Reads the API's database login from Secrets Manager (instance role, read-only).
#   2. Asks once for the RDS master password; it is never printed or saved.
#   3. Creates the API's database role if missing and sets its password from the
#      secret, so Postgres and Secrets Manager always hold the same password.
#   4. Proves it: logs in as the API role with the password from the secret.
#   5. Runs migrations as the master user (owner of the tables).
#   6. Replaces the API container and waits until /readyz answers 200.
#
# Safe to run again: the password is re-synced, migrations already applied are
# skipped, and the container is replaced with the requested image.
set -euo pipefail

TAG="${1:?usage: sudo bash deploy.sh <image-tag>}"
REGION=us-east-2
SECRET_ID=orderflow/app/database
DB_ADMIN=orderflow_admin
CONF_DIR=/etc/orderflow
CA_FILE=$CONF_DIR/rds-ca.pem
CONTAINER=orderflow-api
export AWS_DEFAULT_REGION=$REGION

step() { printf '\n==> %s\n' "$*"; }
json() { python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1" <<<"$SECRET"; }
urlenc() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.stdin.read().rstrip("\n"), safe=""))' <<<"$1"; }

[ "$(id -u)" -eq 0 ] || { echo "Run with sudo." >&2; exit 1; }

step "Tools: psql client and the RDS certificate bundle"
dnf install -y -q postgresql17 >/dev/null
mkdir -p "$CONF_DIR"
[ -s "$CA_FILE" ] || curl -fsSL https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem -o "$CA_FILE"
PG_TLS="sslmode=verify-full sslrootcert=$CA_FILE"
URL_TLS="sslmode=verify-full&sslrootcert=/certs/rds-ca.pem"

step "Read the API database login from Secrets Manager ($SECRET_ID)"
SECRET=$(aws secretsmanager get-secret-value --secret-id "$SECRET_ID" --query SecretString --output text)
DB_HOST=$(json host); DB_PORT=$(json port); DB_NAME=$(json dbname)
export APP_USER APP_PW
APP_USER=$(json username); APP_PW=$(json password)
unset SECRET
echo "API user: $APP_USER @ $DB_HOST/$DB_NAME"

step "RDS master password"
echo "Console > Secrets Manager > rds!db-... > Retrieve secret value > password"
read -rsp "Password for $DB_ADMIN (not shown): " ADMIN_PW; echo

step "Create or update the database role $APP_USER"
PGPASSWORD="$ADMIN_PW" psql "host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$DB_ADMIN $PG_TLS" \
  -X -q -v ON_ERROR_STOP=1 <<'SQL'
\getenv app_user APP_USER
\getenv app_pw APP_PW
SELECT format('CREATE ROLE %I LOGIN', :'app_user')
 WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'app_user') \gexec
ALTER ROLE :"app_user" WITH LOGIN PASSWORD :'app_pw';
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT ON TABLES TO :"app_user";
GRANT SELECT, INSERT ON ALL TABLES IN SCHEMA public TO :"app_user";
SQL

step "Verify: log in as $APP_USER with the password from Secrets Manager"
WHO=$(PGPASSWORD="$APP_PW" psql "host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$APP_USER $PG_TLS" \
  -X -tAc "select current_user || ' tls=' || ssl from pg_stat_ssl where pid = pg_backend_pid()")
echo "$WHO"
[ "${WHO%% *}" = "$APP_USER" ] || { echo "Login as $APP_USER failed." >&2; exit 1; }

step "Pull orderflow-api:$TAG from ECR"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY=$ACCOUNT.dkr.ecr.$REGION.amazonaws.com
IMAGE=$REGISTRY/orderflow-api:$TAG
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY" >/dev/null 2>&1
docker pull -q "$IMAGE" >/dev/null

step "Migrations (as $DB_ADMIN, the owner of the tables)"
DATABASE_URL="postgres://$DB_ADMIN:$(urlenc "$ADMIN_PW")@$DB_HOST:$DB_PORT/$DB_NAME?$URL_TLS"
export DATABASE_URL
docker run --rm -e DATABASE_URL -v "$CA_FILE:/certs/rds-ca.pem:ro" "$IMAGE" node dist/migrate.js

step "Start the API as $APP_USER"
DATABASE_URL="postgres://$APP_USER:$(urlenc "$APP_PW")@$DB_HOST:$DB_PORT/$DB_NAME?$URL_TLS"
docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
docker run -d --name "$CONTAINER" --restart unless-stopped --init -p 8080:8080 \
  -e DATABASE_URL -e LOG_LEVEL=info -v "$CA_FILE:/certs/rds-ca.pem:ro" \
  --log-opt max-size=10m --log-opt max-file=3 "$IMAGE" >/dev/null
unset DATABASE_URL APP_PW ADMIN_PW

step "Wait for /readyz"
for _ in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:8080/readyz; then
    printf '\nOK: OrderFlow %s is running.\n' "$TAG"
    exit 0
  fi
  sleep 2
done
echo "API not ready after 60 s. Last logs:" >&2
docker logs --tail 50 "$CONTAINER" >&2
exit 1

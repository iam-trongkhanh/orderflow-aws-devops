# Database login for the OrderFlow API (least privilege, not the RDS master user).
# Single source of truth: the password is generated once here and stored only in
# Secrets Manager. The Postgres role is created from this secret, and the app reads it.
# Note: random_password is also kept in the local terraform.tfstate (git-ignored).

resource "random_password" "app_db" {
  length  = 32
  special = false # the password goes into a connection URL; @ : / # would break it
}

resource "aws_secretsmanager_secret" "app_db" {
  name                    = "orderflow/app/database"
  description             = "OrderFlow API database login (least privilege)"
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "app_db" {
  secret_id = aws_secretsmanager_secret.app_db.id
  secret_string = jsonencode({
    username = "orderflow_app"
    password = random_password.app_db.result
    host     = aws_db_instance.orderflow.address
    port     = aws_db_instance.orderflow.port
    dbname   = aws_db_instance.orderflow.db_name
  })
}

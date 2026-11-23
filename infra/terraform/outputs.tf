output "vpc_id" {
  description = "OrderFlow VPC ID"
  value       = aws_vpc.orderflow.id
}

output "subnet_ids" {
  description = "OrderFlow subnet IDs"
  value = {
    for name, subnet in aws_subnet.orderflow : name => subnet.id
  }
}

output "instance_id" {
  description = "OrderFlow API EC2 instance ID"
  value       = aws_instance.api.id
}

output "db_endpoint" {
  description = "RDS PostgreSQL endpoint (private)"
  value       = aws_db_instance.orderflow.address
}

output "ecr_repository_url" {
  description = "ECR repository for the API image"
  value       = aws_ecr_repository.api.repository_url
}

output "app_db_secret_arn" {
  description = "Secrets Manager ARN of the API database login"
  value       = aws_secretsmanager_secret.app_db.arn
}

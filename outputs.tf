output "ecr_uploader_role_arn" {
  description = "ARN of the uploader (push) IAM role"
  value       = aws_iam_role.github_ecr_push_role.arn
}

output "ecr_uploader_role_name" {
  description = "Name of the uploader (push) IAM role"
  value       = aws_iam_role.github_ecr_push_role.name
}

output "ecr_repo_url" {
  description = "URL of the ECR repo"
  value       = aws_ecr_repository.repo.repository_url
}

output "ecr_repo_arn" {
  description = "ARN of the ECR repo"
  value       = aws_ecr_repository.repo.arn
}

output "ecr_push_policy_arn" {
  description = "ARN of the IAM policy granting push access to the repo"
  value       = aws_iam_policy.github_ecr_push_policy.arn
}

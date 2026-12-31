variable "environment_name" {
  description = "The environment where this repo belongs"
  type        = string
  default     = "production" # normally we should only keep production repos (as they are cross-environment)
}

variable "repo_name" {
  description = "The name of the AWS ECR to create"
  type        = string
}

variable "uploader_role_name" {
  description = "Name of the role that can upload to this repo"
  type        = string
}

variable "uploader_user_arns" {
  description = "List of ARNs of IAM users that can assume the uploader role"
  type        = list(string)
  default     = [] # Default is empty in case unused
}

variable "lambda_iam_role_names" {
  description = "List of names of IAM roles accessing via lambda"
  type        = list(string)
  default     = [] # Default to an empty string if no name is passed in
}

variable "repo_lifecycle_policy" {
  description = "Lifecycle policy for the repo"
  type        = string
  default     = <<EOF
{
    "rules": [
        {
            "rulePriority": 1,
            "description": "Expire images older than 365 days",
            "selection": {
                "tagStatus": "untagged",
                "countType": "sinceImagePushed",
                "countUnit": "days",
                "countNumber": 365
            },
            "action": {
                "type": "expire"
            }
        }
    ]
}
EOF
}

variable "image_tag_mutability" {
  description = "Tag mutability of the ECR repo: MUTABLE or IMMUTABLE"
  type        = string
  default     = "MUTABLE"

  validation {
    condition     = contains(["MUTABLE", "IMMUTABLE"], var.image_tag_mutability)
    error_message = "image_tag_mutability must be MUTABLE or IMMUTABLE."
  }
}

variable "max_tagged_images" {
  description = "If set, add a lifecycle rule that keeps only the most recent N tagged images. Null leaves repo_lifecycle_policy unchanged."
  type        = number
  default     = null

  validation {
    condition     = var.max_tagged_images == null ? true : (var.max_tagged_images >= 1 && floor(var.max_tagged_images) == var.max_tagged_images)
    error_message = "max_tagged_images must be null or a whole number >= 1."
  }
}

variable "trust_account_root" {
  description = "Whether the uploader role trusts this account's root principal (any IAM principal in the account allowed by its own IAM policy)"
  type        = bool
  default     = true
}

variable "github_oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC provider (token.actions.githubusercontent.com) in this account. Required when github_subjects is set."
  type        = string
  default     = null

  validation {
    condition     = var.github_oidc_provider_arn == null ? true : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:oidc-provider/token\\.actions\\.githubusercontent\\.com$", var.github_oidc_provider_arn))
    error_message = "github_oidc_provider_arn must be an IAM OIDC provider ARN for token.actions.githubusercontent.com."
  }
}

variable "github_subjects" {
  description = "GitHub OIDC subject patterns allowed to assume the uploader role, e.g. repo:my-org/my-repo:ref:refs/heads/main. Empty disables OIDC trust."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for s in var.github_subjects : trimspace(s) != "" && trimspace(s) != "*"])
    error_message = "github_subjects entries must be non-empty and must not be a bare \"*\"; scope them to a repo, e.g. repo:my-org/my-repo:ref:refs/heads/main."
  }
}

variable "push_policy_name" {
  description = "Name of the IAM policy granting push access. Must be unique per account, so set it when using this module more than once in one account."
  type        = string
  default     = "GitHubECRPushPolicy"

  validation {
    condition     = can(regex("^[A-Za-z0-9+=,.@_-]{1,128}$", var.push_policy_name))
    error_message = "push_policy_name must be 1-128 characters of letters, digits and +=,.@_-."
  }
}

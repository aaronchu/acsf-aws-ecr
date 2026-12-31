data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# Create the ECR repo(s) with appropriate permissions
resource "aws_ecr_repository" "repo" {
  name = var.repo_name

  image_tag_mutability = var.image_tag_mutability

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    application = var.repo_name,
    environment = var.environment_name,
    managedby   = "Terraform"
  }
}

data "aws_iam_policy_document" "ecr_repo_private_policy" {
  statement {
    sid    = "Allow upload"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.github_ecr_push_role.arn]
    }
  }

  dynamic "statement" {
    for_each = length(var.lambda_iam_role_names) > 0 ? ["1"] : []
    content {
      sid    = "Allow Lambda Functions"
      effect = "Allow"
      actions = [
        "ecr:BatchCheckLayerAvailability",
        "ecr:BatchGetImage",
        "ecr:DescribeImages",
        "ecr:GetDownloadUrlForLayer",
      ]
      principals {
        type        = "Service"
        identifiers = ["lambda.amazonaws.com"]
      }
      principals {
        type        = "AWS"
        identifiers = [for name in var.lambda_iam_role_names : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${name}"]
      }
    }
  }
}

resource "aws_ecr_repository_policy" "app_repo_policy" {
  repository = aws_ecr_repository.repo.name
  policy     = data.aws_iam_policy_document.ecr_repo_private_policy.json
}

locals {
  base_lifecycle_rules = try(jsondecode(var.repo_lifecycle_policy).rules, [])

  # Only used when max_tagged_images is set: append a rule after the existing ones.
  tagged_images_rule = {
    rulePriority = length(local.base_lifecycle_rules) > 0 ? max([for r in local.base_lifecycle_rules : r.rulePriority]...) + 1 : 1
    description  = "Keep only the last ${coalesce(var.max_tagged_images, 0)} tagged images"
    selection = {
      tagStatus      = "tagged"
      tagPatternList = ["*"]
      countType      = "imageCountMoreThan"
      countNumber    = var.max_tagged_images
    }
    action = {
      type = "expire"
    }
  }

  # With max_tagged_images unset, the policy is passed through exactly as given.
  repo_lifecycle_policy = var.max_tagged_images == null ? var.repo_lifecycle_policy : jsonencode({
    rules = concat(local.base_lifecycle_rules, [local.tagged_images_rule])
  })
}

resource "aws_ecr_lifecycle_policy" "repo_lifecycle_policy" {
  repository = aws_ecr_repository.repo.name
  policy     = local.repo_lifecycle_policy
}

# Create an IAM Role that can upload images to the repo(s) above
resource "aws_iam_role" "github_ecr_push_role" {
  name               = var.uploader_role_name
  assume_role_policy = data.aws_iam_policy_document.ecr_assume_role_policy.json

  lifecycle {
    precondition {
      condition     = length(local.aws_trust_principals) > 0 || length(var.github_subjects) > 0
      error_message = "The uploader role needs at least one trusted principal: set trust_account_root = true, uploader_user_arns, or github_subjects."
    }
    precondition {
      condition     = length(var.github_subjects) == 0 || var.github_oidc_provider_arn != null
      error_message = "github_subjects requires github_oidc_provider_arn."
    }
  }
}

locals {
  # The account ID is kept (rather than the :root ARN) so that existing trust policies render unchanged.
  aws_trust_principals = concat(
    var.uploader_user_arns,
    var.trust_account_root ? [data.aws_caller_identity.current.account_id] : [],
  )
}

data "aws_iam_policy_document" "ecr_assume_role_policy" {
  dynamic "statement" {
    for_each = length(local.aws_trust_principals) > 0 ? ["1"] : []
    content {
      effect = "Allow"
      actions = [
        "sts:AssumeRole",
        "sts:TagSession"
      ]
      principals {
        type        = "AWS"
        identifiers = local.aws_trust_principals
      }
    }
  }

  dynamic "statement" {
    # Also gated on the provider ARN so a missing ARN surfaces as the role's precondition error.
    for_each = length(var.github_subjects) > 0 && var.github_oidc_provider_arn != null ? ["1"] : []
    content {
      sid    = "GitHubOIDC"
      effect = "Allow"
      actions = [
        "sts:AssumeRoleWithWebIdentity",
        "sts:TagSession"
      ]
      principals {
        type        = "Federated"
        identifiers = [var.github_oidc_provider_arn]
      }
      condition {
        test     = "StringEquals"
        variable = "token.actions.githubusercontent.com:aud"
        values   = ["sts.amazonaws.com"]
      }
      condition {
        test     = "StringLike"
        variable = "token.actions.githubusercontent.com:sub"
        values   = var.github_subjects
      }
    }
  }
}

data "aws_iam_policy_document" "ecr_push_policy" {
  # GetAuthorizationToken does not support resource-level permissions.
  statement {
    sid       = "GetAuthorizationToken"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "PushPullThisRepo"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [aws_ecr_repository.repo.arn]
  }
}

resource "aws_iam_policy" "github_ecr_push_policy" {
  name        = var.push_policy_name
  description = "Policy for GitHub pushing Docker images to ECR"

  policy = data.aws_iam_policy_document.ecr_push_policy.json
}

resource "aws_iam_role_policy_attachment" "ecr_push_attachment" {
  policy_arn = aws_iam_policy.github_ecr_push_policy.arn
  role       = aws_iam_role.github_ecr_push_role.name
}

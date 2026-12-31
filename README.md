# `acsf-aws-ecr` Terraform Module

## Purpose

Establish an AWS ECR to support apps such as lambda.

## Inputs

| Variable | Type | Example | Description |
| - | - | - | - |
| `environment_name` | `string` | `production` | (optional) The environment where this repo belongs. Defaults to `production`. |
| `repo_name` | `string` | `my-repo` | (required) The name of the AWS ECR to create. |
| `uploader_role_name` | `string` | `my-repo-uploader` | (required) Name of the role that can upload to this repo. Module will create this. |
| `uploader_user_arns` | `list(string)` | `["arn:aws:iam::123456789012:user/uploader-user"]` | (optional) List of ARNs of IAM users that can assume the uploader role. Default to none; may stay empty for an OIDC-only role. |
| `lambda_iam_role_names` | `list(string)` | `["lambda-exec-role","lambda-exec-role-2"]` | (optional) List of names of IAM roles accessing via lambda. Default to none. |
| `repo_lifecycle_policy` | `string` | [examples here](https://docs.aws.amazon.com/AmazonECR/latest/userguide/lifecycle_policy_examples.html) | (optional) Lifecycle policy for the repo. Defaults to expiring untagged images after 1yr. |
| `image_tag_mutability` | `string` | `IMMUTABLE` | (optional) `MUTABLE` or `IMMUTABLE`. Defaults to `MUTABLE`. See [Immutable tags](#immutable-tags). |
| `max_tagged_images` | `number` | `30` | (optional) When set, appends a lifecycle rule (after the rules in `repo_lifecycle_policy`) that keeps only the most recent N tagged images. Default `null` leaves the lifecycle policy exactly as given. |
| `trust_account_root` | `bool` | `false` | (optional) Whether the uploader role trusts this account's root principal, i.e. any IAM principal in the account whose own IAM policy allows `sts:AssumeRole` on it. Defaults to `true`. |
| `github_oidc_provider_arn` | `string` | `arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com` | (optional) ARN of the GitHub Actions OIDC provider in this account. Required when `github_subjects` is set. Default `null`. |
| `github_subjects` | `list(string)` | `["repo:my-org/my-repo:ref:refs/heads/main"]` | (optional) GitHub OIDC `sub` claim patterns (`StringLike`, so `*` wildcards work inside a pattern) allowed to assume the uploader role with `sts:AssumeRoleWithWebIdentity`. A bare `"*"` is rejected. Default `[]` adds no OIDC trust. |
| `push_policy_name` | `string` | `my-repo-push` | (optional) Name of the IAM policy granting push access. Defaults to `GitHubECRPushPolicy`. IAM policy names are unique per account, so **set a distinct value when using this module more than once in the same account**. Changing it on an existing deployment replaces the policy. |

The uploader role must trust at least one principal: keep `trust_account_root = true`, or set `uploader_user_arns` or `github_subjects`.

## Outputs

| Variable | Type | Example | Description |
| - | - | - | - |
| `ecr_uploader_role_arn` | `string` | `arn:aws:iam::123456789012:role/my-repo-uploader` | ARN of the uploader (push) role. Use as `role-to-assume` in GitHub Actions. |
| `ecr_uploader_role_name` | `string` | `my-repo-uploader` | Name of the uploader role, e.g. to attach more policies to it. |
| `ecr_repo_url` | `string` | `123456789012.dkr.ecr.us-east-1.amazonaws.com/my-repo` | URL of the ECR repo. |
| `ecr_repo_arn` | `string` | `arn:aws:ecr:us-east-1:123456789012:repository/my-repo` | ARN of the ECR repo. |
| `ecr_push_policy_arn` | `string` | `arn:aws:iam::123456789012:policy/GitHubECRPushPolicy` | ARN of the push policy attached to the uploader role. |

## Permissions

The push policy attached to the uploader role grants `ecr:GetAuthorizationToken` on `*` (AWS does not support resource-level permissions for it) and the push/pull actions (`BatchCheckLayerAvailability`, `BatchGetImage`, `CompleteLayerUpload`, `InitiateLayerUpload`, `PutImage`, `UploadLayerPart`) on this module's repo only.

## Usage

Using the module:

```
module "my_repo" {
  source                = "git::https://github.com/aaronchu/acsf-aws-ecr.git?ref=v0.2.0"
  repo_name             = "my-repo"
  uploader_role_name    = "my-repo-uploader"
  uploader_user_arns    = [aws_iam_user.uploader-user.arn]
  lambda_iam_role_names = ["lambda-exec-role"]
}
```

With GitHub OIDC instead of an IAM user:

```
module "my_repo" {
  source                   = "git::https://github.com/aaronchu/acsf-aws-ecr.git?ref=v0.2.0"
  repo_name                = "my-repo"
  uploader_role_name       = "my-repo-uploader"
  lambda_iam_role_names    = ["lambda-exec-role"]
  trust_account_root       = false
  github_oidc_provider_arn = aws_iam_openid_connect_provider.github.arn
  github_subjects          = ["repo:my-org/my-repo:ref:refs/heads/main"]
  push_policy_name         = "my-repo-push" # needed if the module is used more than once per account
}
```

## Migrating to GitHub OIDC

1. Create the GitHub OIDC provider **once per AWS account** (outside this module, since it is shared):

   ```
   resource "aws_iam_openid_connect_provider" "github" {
     url            = "https://token.actions.githubusercontent.com"
     client_id_list = ["sts.amazonaws.com"]
   }
   ```

   (Older AWS provider versions also require `thumbprint_list`; AWS no longer uses it to validate GitHub's certificate.)
2. Set `github_oidc_provider_arn` and `github_subjects` on this module, e.g. `github_subjects = ["repo:aaronchu/lambda-yahoo-finance-loader:ref:refs/heads/main"]`, and apply. The IAM user keeps working while you switch.
3. In the workflow, grant the job `permissions: id-token: write` (plus `contents: read`) and drop the access key inputs from `aws-actions/configure-aws-credentials`, keeping only `role-to-assume` (the `ecr_uploader_role_arn` output) and `aws-region`.
4. Run the workflow and confirm an image push succeeds.
5. Remove the IAM user from `uploader_user_arns`, delete the user and its access key, and remove the key secrets from the GitHub repo. Optionally set `trust_account_root = false` if nothing else in the account assumes the role.

Any other permissions granted to the uploader role outside this module (for example `lambda:UpdateFunctionCode`) are attached to the role, not the user, so they keep working after the switch.

### Immutable tags

With `image_tag_mutability = "IMMUTABLE"`, pushing an existing tag fails, so a workflow has to push a unique tag per build (for example the git SHA) instead of re-pushing `:latest`. Lambda functions then have to be deployed by that tag or, better, by digest (`repo@sha256:...`); they cannot keep pointing at `:latest`. Unique tags accumulate, so pair it with `max_tagged_images`, making sure N comfortably covers every image a function might be rolled back to. The `*_WITH_EXCLUSION` modes (e.g. keeping `latest` mutable) are not offered because they need AWS provider 6.x (no 5.x release supports them) and this module supports `~> 5.0`.

## Requirements

| Name | Version |
|------|---------|
| terraform | >= 1.5.7 |
| aws | ~> 5.0 |

## Providers

`aws` (see requirements)

## Notes

1. Intended for hobbyist use only.
2. Built with `terraform` version `1.5.x` and intent to move to [`opentofu`](https://opentofu.org/) eventually.

data "aws_caller_identity" "current" {}

data "aws_iam_policy" "task-execution-policy" {
  name = "AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "file-system-policy-document" {
  statement {
    actions = [
      "elasticfilesystem:ClientMount",
      "elasticfilesystem:ClientWrite",
    ]
    effect    = "Allow"
    resources = [aws_efs_file_system.file-system.arn]

    condition {
      test     = "StringEquals"
      values   = [aws_efs_access_point.file-system-access-point.arn]
      variable = "elasticfilesystem:AccessPointArn"
    }
  }
}

data "aws_iam_policy_document" "task-definition-assume-role-policy-document" {
  statement {
    actions = ["sts:AssumeRole"]
    effect  = "Allow"

    principals {
      identifiers = ["ecs-tasks.amazonaws.com"]
      type        = "Service"
    }
  }
}

data "aws_route53_zone" "root-hosted-zone" {
  count        = var.manage_parent_ns_record ? 1 : 0
  name         = var.domain_name
  private_zone = false
}

data "archive_file" "autoscaler-lambda" {
  output_path = "lambda/dist/autoscaler-payload.zip"
  source_file = "lambda/autoscaler.py"
  type        = "zip"
}

data "aws_caller_identity" "current" {}

//noinspection X,MissingProperty
data "aws_iam_policy" "autoscaler-lambda-basic-execution-policy" {
  name     = "AWSLambdaBasicExecutionRole"
  provider = aws.us-east-1
}

//noinspection X,MissingProperty
data "aws_iam_policy" "task-execution-policy" {
  name = "AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "autoscaler-lambda-policy-document" {
  statement {
    actions = ["sts:AssumeRole"]
    effect  = "Allow"

    principals {
      identifiers = ["lambda.amazonaws.com"]
      type        = "Service"
    }
  }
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

data "aws_iam_policy_document" "hosted-zone-policy-document" {
  statement {
    actions   = ["route53:ChangeResourceRecordSets"]
    resources = [aws_route53_zone.hosted-zone.arn]

    condition {
      test     = "ForAllValues:StringEquals"
      variable = "route53:ChangeResourceRecordSetsNormalizedRecordNames"
      values   = [lower(trimsuffix(local.subdomain, "."))]
    }

    condition {
      test     = "ForAllValues:StringEquals"
      variable = "route53:ChangeResourceRecordSetsRecordTypes"
      values   = ["A"]
    }

    condition {
      test     = "ForAllValues:StringEquals"
      variable = "route53:ChangeResourceRecordSetsActions"
      values   = ["UPSERT"]
    }
  }
}

data "aws_iam_policy_document" "query-log-group-policy-document" {
  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = [
      "${aws_cloudwatch_log_group.query-log-group.arn}:*"
    ]

    principals {
      type        = "Service"
      identifiers = ["route53.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "server-notifications-policy-document" {
  statement {
    actions   = ["sns:Publish"]
    effect    = "Allow"
    resources = [aws_sns_topic.server-notifications.arn]
  }
}

data "aws_iam_policy_document" "server-notifications-topic-policy-document" {
  statement {
    actions = ["sns:Publish"]
    effect  = "Allow"

    resources = [aws_sns_topic.server-notifications.arn]

    principals {
      identifiers = [aws_iam_role.task-definition-role.arn]
      type        = "AWS"
    }
  }
}

data "aws_iam_policy_document" "autoscaler-service-policy-document" {
  statement {
    actions   = ["ecs:DescribeServices", "ecs:UpdateService"]
    resources = [aws_ecs_service.service.id]
  }
}

data "aws_iam_policy_document" "watchdog-service-policy-document" {
  statement {
    actions   = ["ecs:UpdateService"]
    resources = [aws_ecs_service.service.id]
  }

  statement {
    actions   = ["ecs:DescribeTasks"]
    resources = ["arn:aws:ecs:${var.aws_region}:${local.aws_account_id}:task/${aws_ecs_cluster.cluster.name}/*"]
  }

  statement {
    actions   = ["ec2:DescribeNetworkInterfaces"]
    effect    = "Allow"
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [var.aws_region]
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

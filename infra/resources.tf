resource "aws_cloudwatch_log_group" "server-log-group" {
  name_prefix       = "mod-server-logs-"
  retention_in_days = 3
}

resource "aws_ecs_cluster" "cluster" {
  name = local.ecs_cluster_name

  setting {
    name  = "containerInsights"
    value = "disabled"
  }
}

resource "aws_ecs_cluster_capacity_providers" "cluster-capacity-provider" {
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
  cluster_name       = aws_ecs_cluster.cluster.name
}

resource "aws_ecs_service" "service" {
  depends_on = [
    aws_ecs_cluster_capacity_providers.cluster-capacity-provider,
    aws_efs_mount_target.file-system-mount-target,
    aws_iam_role_policy_attachment.exec,
  ]

  enable_execute_command = true
  cluster                = aws_ecs_cluster.cluster.id
  desired_count          = 0
  name                   = local.ecs_service_name
  propagate_tags         = "TASK_DEFINITION"
  task_definition        = aws_ecs_task_definition.task-definition.arn

  # Stop the current world writer before starting its replacement.
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  lifecycle {
    # The lazymc wrapper controls scaling after creation.
    ignore_changes = [desired_count]
  }

  capacity_provider_strategy {
    base              = 1
    capacity_provider = var.fargate_spot_pricing ? "FARGATE_SPOT" : "FARGATE"
    weight            = 1
  }

  network_configuration {
    assign_public_ip = true
    security_groups  = [aws_security_group.service-security-group.id]
    subnets          = module.vpc.public_subnet_ids
  }
}

resource "aws_ecs_task_definition" "task-definition" {
  container_definitions = jsonencode([
    {
      environment = [
        for name, value in local.server_environment_variables : { name = name, value = value }
      ]
      essential       = true
      linuxParameters = { initProcessEnabled = true }
      stopTimeout     = 120
      image           = var.minecraft_image
      logConfiguration = var.server_debug ? {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.server-log-group.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = local.minecraft_server_container_name
        }
      } : null
      mountPoints = [
        {
          containerPath = "/data"
          readOnly      = false
          sourceVolume  = local.ecs_volume_name,
        }
      ]
      name = local.minecraft_server_container_name
      portMappings = [
        {
          containerPort = local.minecraft_port
          protocol      = "tcp"
        }
      ]
    }
  ])

  execution_role_arn       = aws_iam_role.task-execution-role.arn
  family                   = random_id.task-definition-family.dec
  cpu                      = var.server_cpu_units
  memory                   = var.server_memory
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  task_role_arn            = aws_iam_role.task-definition-role.arn

  volume {
    name = local.ecs_volume_name

    efs_volume_configuration {
      file_system_id     = aws_efs_file_system.file-system.id
      transit_encryption = "ENABLED"

      authorization_config {
        access_point_id = aws_efs_access_point.file-system-access-point.id
        iam             = "ENABLED"
      }
    }
  }
}

resource "aws_efs_access_point" "file-system-access-point" {
  file_system_id = aws_efs_file_system.file-system.id

  posix_user {
    gid = local.efs_gid
    uid = local.efs_uid
  }

  root_directory {
    creation_info {
      owner_gid   = local.efs_gid
      owner_uid   = local.efs_uid
      permissions = "0755"
    }

    path = "/minecraft"
  }

  tags = {
    Name = random_id.file-system-access-point-name.dec
  }
}

resource "aws_efs_file_system" "file-system" {
  encrypted = true

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    Name = random_id.file-system-name.dec
  }
}

resource "aws_efs_backup_policy" "world" {
  file_system_id = aws_efs_file_system.file-system.id

  backup_policy {
    status = "ENABLED"
  }
}

resource "aws_efs_mount_target" "file-system-mount-target" {
  count           = length(module.vpc.isolated_subnet_ids)
  file_system_id  = aws_efs_file_system.file-system.id
  security_groups = [aws_security_group.file-system-security-group.id]
  subnet_id       = module.vpc.isolated_subnet_ids[count.index]
}

resource "aws_iam_policy" "file-system-policy" {
  name_prefix = "mod-file-system-policy-"
  policy      = data.aws_iam_policy_document.file-system-policy-document.json
}

resource "aws_iam_role" "task-definition-role" {
  assume_role_policy = data.aws_iam_policy_document.task-definition-assume-role-policy-document.json
  name_prefix        = "mod-task-definition-role-"
}

resource "aws_iam_role" "task-execution-role" {
  assume_role_policy = data.aws_iam_policy_document.task-definition-assume-role-policy-document.json
  name_prefix        = "mod-task-execution-role-"
}

resource "aws_iam_role_policy_attachment" "task-definition-role-file-system-policy-attachment" {
  policy_arn = aws_iam_policy.file-system-policy.arn
  role       = aws_iam_role.task-definition-role.name
}

resource "aws_iam_policy" "exec" {
  name_prefix = "mod-ecs-exec-"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssmmessages:CreateControlChannel", "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel", "ssmmessages:OpenDataChannel"
      ]
      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "exec" {
  policy_arn = aws_iam_policy.exec.arn
  role       = aws_iam_role.task-definition-role.name
}

resource "aws_iam_role_policy_attachment" "task-execution-policy-attachment" {
  policy_arn = data.aws_iam_policy.task-execution-policy.arn
  role       = aws_iam_role.task-execution-role.name
}

resource "aws_route53_record" "hosted-zone-a-record" {
  depends_on = [aws_lightsail_static_ip_attachment.proxy]
  name       = local.subdomain
  provider   = aws.us-east-1
  records    = [aws_lightsail_static_ip.proxy.ip_address]
  ttl        = 30
  type       = "A"
  zone_id    = aws_route53_zone.hosted-zone.zone_id

}

resource "aws_route53_record" "root-hosted-zone-ns-record" {
  count    = var.manage_parent_ns_record ? 1 : 0
  name     = local.subdomain
  provider = aws.us-east-1
  records  = aws_route53_zone.hosted-zone.name_servers
  ttl      = 172800
  type     = "NS"
  zone_id  = data.aws_route53_zone.root-hosted-zone[0].zone_id
}

resource "aws_route53_zone" "hosted-zone" {
  name     = local.subdomain
  provider = aws.us-east-1
}

resource "aws_security_group" "file-system-security-group" {
  name_prefix = "mod-file-system-security-group-"

  ingress {
    security_groups = [aws_security_group.service-security-group.id]
    from_port       = 2049
    protocol        = "TCP"
    to_port         = 2049
  }

  egress {
    cidr_blocks = ["0.0.0.0/0"]
    from_port   = 0
    protocol    = "-1"
    to_port     = 0
  }

  vpc_id = module.vpc.vpc_id
}

resource "aws_security_group" "service-security-group" {
  name_prefix = "mod-service-security-group-"

  ingress {
    cidr_blocks = [local.proxy_cidr]
    from_port   = local.minecraft_port
    protocol    = "tcp"
    to_port     = local.minecraft_port
  }

  egress {
    cidr_blocks = ["0.0.0.0/0"]
    from_port   = 0
    protocol    = "-1"
    to_port     = 0
  }

  vpc_id = module.vpc.vpc_id
}

resource "aws_sns_topic" "server-notifications" {
  name_prefix  = "mod-server-notifications-topic-"
  display_name = "MOD Server Notifications"
}

resource "aws_sns_topic_subscription" "server-notifications-email-subscription" {
  count     = length(var.server_notifications_email_addresses)
  endpoint  = var.server_notifications_email_addresses[count.index]
  protocol  = "email"
  topic_arn = aws_sns_topic.server-notifications.arn
}

resource "random_id" "cluster-name" {
  byte_length = 5
  prefix      = "mod-cluster-"
}

resource "random_id" "file-system-name" {
  byte_length = 5
  prefix      = "mod-file-system-"
}

resource "random_id" "file-system-access-point-name" {
  byte_length = 5
  prefix      = "mod-file-system-access-point-"
}

resource "random_id" "service-name" {
  byte_length = 5
  prefix      = "mod-service-"
}

resource "random_id" "task-definition-family" {
  byte_length = 5
  prefix      = "mod-task-definition-"
}

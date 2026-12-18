locals {
  proxy_name = "mod-proxy-${random_id.service-name.hex}"
  proxy_cidr = "${aws_lightsail_static_ip.proxy.ip_address}/32"
  proxy_files = {
    "wrapper.py"        = replace(file("${path.module}/../proxy/wrapper.py"), local.source_comment, "")
    "server.properties" = "white-list=true"
    "whitelist.json"    = jsonencode([for name in sort(tolist(setunion(var.allowed_players, values(local.bedrock_names)))) : { name = name }])
    "lazymc.toml" = templatefile("${path.module}/../proxy/lazymc.toml.tftpl", {
      server_name = var.server_name
      minimum     = var.server_startup_time * 60
      idle        = var.server_shutdown_time * 60
      version     = var.minecraft_version
      protocol    = var.minecraft_protocol
      target      = "${local.subdomain}:${local.minecraft_port}"
    })
  }
}

resource "aws_lightsail_static_ip" "proxy" {
  name = local.proxy_name
}

# Lightsail does not support instance profiles. Bind the proxy key to its static IP.
resource "aws_iam_user" "proxy" {
  name = local.proxy_name
}

resource "aws_iam_access_key" "proxy" {
  user = aws_iam_user.proxy.name
}

locals {
  # Group distinct services to share conditions within the IAM user size limit.
  # Isolate wildcard discovery and keep login-code writes off the Floodgate key.
  proxy_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [for rule in concat([
      { Action = ["ec2:DescribeInstances"], Resource = "*" },
      {
        Action = concat(
          ["ec2:StartInstances", "ec2:StopInstances", "sns:Publish", "s3:GetObject"],
          var.enable_bedrock ? ["ssm:GetParameter"] : [],
          var.enable_xbox_broadcast ? ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"] : []
        )
        Resource = concat(
          [aws_instance.minecraft.arn, aws_sns_topic.server-notifications.arn, aws_s3_object.lazymc.arn],
          aws_ssm_parameter.floodgate[*].arn, aws_secretsmanager_secret.xbox[*].arn
        )
      }
      ], [for topic in aws_sns_topic.xbox_auth : {
        Action   = ["sns:GetTopicAttributes", "sns:Publish", "ssm:PutParameter", "ssm:DeleteParameter"]
        Resource = [topic.arn, replace(aws_ssm_parameter.floodgate[0].arn, "/floodgate", "/xbox-login")]
      }]) : merge(rule, {
      Effect = "Allow"
      Condition = {
        IpAddress    = { "aws:SourceIp" = local.proxy_cidr }
        StringEquals = { "aws:RequestedRegion" = var.aws_region }
      }
    })]
  })
}

resource "aws_iam_user_policy" "proxy" {
  user   = aws_iam_user.proxy.name
  name   = "minecraft"
  policy = local.proxy_policy

  lifecycle {
    precondition {
      condition     = length(local.proxy_policy) <= 2048
      error_message = "Proxy policy exceeds the IAM user inline policy limit of 2048 characters."
    }
  }
}

resource "aws_lightsail_instance" "proxy" {
  depends_on        = [aws_iam_user_policy.proxy]
  name              = "${local.proxy_name}-vm"
  availability_zone = "${var.aws_region}a"
  blueprint_id      = "ubuntu_24_04"
  bundle_id         = var.enable_bedrock ? "micro_3_0" : "nano_3_0"
  ip_address_type   = "dualstack"
  user_data = templatefile("${path.module}/bootstrap.sh.tftpl", {
    geyser = var.enable_bedrock ? templatefile("${path.module}/geyser.sh.tftpl", {
      server_name        = var.server_name
      server_description = var.server_description
      parameter          = aws_ssm_parameter.floodgate[0].name
      version            = aws_ssm_parameter.floodgate[0].version
      address            = aws_lightsail_static_ip.proxy.ip_address
      broadcast = var.enable_xbox_broadcast ? templatefile("${path.module}/broadcast.sh.tftpl", {
        secret = aws_secretsmanager_secret.xbox[0].arn
        alerts = local.xbox_alerts ? templatefile("${path.module}/xbox-alerts.sh.tftpl", {
          topic     = aws_sns_topic.xbox_auth[0].arn
          parameter = local.xbox_parameter
          script    = base64gzip(file("${path.module}/../proxy/xbox_alerts.py"))
        }) : ""
      }) : ""
    }) : ""
    files  = local.proxy_files
    bucket = aws_s3_object.lazymc.bucket
    sha256 = aws_s3_object.lazymc.source_hash
    env = {
      AWS_ACCESS_KEY_ID     = aws_iam_access_key.proxy.id
      AWS_SECRET_ACCESS_KEY = aws_iam_access_key.proxy.secret
      AWS_DEFAULT_REGION    = var.aws_region
      INSTANCE_ID           = aws_instance.minecraft.id
      TOPIC                 = aws_sns_topic.server-notifications.arn
    }
  })
}

resource "aws_lightsail_static_ip_attachment" "proxy" {
  static_ip_name = aws_lightsail_static_ip.proxy.name
  instance_name  = aws_lightsail_instance.proxy.name
  lifecycle {
    replace_triggered_by = [aws_lightsail_instance.proxy]
  }
}

resource "aws_lightsail_instance_public_ports" "proxy" {
  instance_name = aws_lightsail_instance.proxy.name
  port_info {
    protocol  = "tcp"
    from_port = local.minecraft_port
    to_port   = local.minecraft_port
    cidrs     = ["0.0.0.0/0"]
  }
  dynamic "port_info" {
    for_each = var.enable_bedrock ? ["tcp", "udp"] : []
    content {
      protocol  = port_info.value
      from_port = 19132
      to_port   = 19132
      cidrs     = ["0.0.0.0/0"]
    }
  }
  dynamic "port_info" {
    for_each = var.proxy_ssh_cidr == null ? [] : [var.proxy_ssh_cidr]
    content {
      protocol  = "tcp"
      from_port = 22
      to_port   = 22
      cidrs     = [port_info.value]
    }
  }
  lifecycle {
    replace_triggered_by = [aws_lightsail_instance.proxy]
  }
}

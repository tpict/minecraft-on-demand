locals {
  proxy_name = "mod-proxy-${random_id.service-name.hex}"
  proxy_cidr = "${aws_lightsail_static_ip.proxy.ip_address}/32"
  proxy_files = {
    "wrapper.py"        = file("${path.module}/../proxy/wrapper.py")
    "server.properties" = "white-list=true"
    "whitelist.json"    = jsonencode([for name in sort(tolist(var.allowed_players)) : { name = name }])
    "lazymc.toml" = templatefile("${path.module}/../proxy/lazymc.toml.tftpl", {
      minimum  = var.server_startup_time * 60
      idle     = var.server_shutdown_time * 60
      version  = var.minecraft_version
      protocol = var.minecraft_protocol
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

resource "aws_iam_user_policy" "proxy" {
  user = aws_iam_user.proxy.name
  name = "minecraft"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [for rule in [
      { actions = ["ecs:DescribeServices", "ecs:UpdateService"], resource = aws_ecs_service.service.id, extra = {} },
      { actions = ["ecs:ListTasks"], resource = "*", extra = { ArnEquals = { "ecs:cluster" = aws_ecs_cluster.cluster.arn } } },
      { actions = ["ecs:DescribeTasks"], resource = "arn:aws:ecs:${var.aws_region}:${local.aws_account_id}:task/${local.ecs_cluster_name}/*", extra = {} },
      { actions = ["ec2:DescribeNetworkInterfaces"], resource = "*", extra = {} },
      { actions = ["sns:Publish"], resource = aws_sns_topic.server-notifications.arn, extra = {} },
      ] : {
      Effect = "Allow", Action = rule.actions, Resource = rule.resource
      Condition = merge(rule.extra, {
        IpAddress    = { "aws:SourceIp" = local.proxy_cidr }
        StringEquals = { "aws:RequestedRegion" = var.aws_region }
      })
    }]
  })
}

resource "aws_lightsail_instance" "proxy" {
  depends_on        = [aws_iam_user_policy.proxy]
  name              = "${local.proxy_name}-vm"
  availability_zone = "${var.aws_region}a"
  blueprint_id      = "ubuntu_24_04"
  bundle_id         = "nano_3_0"
  ip_address_type   = "dualstack"
  user_data = templatefile("${path.module}/bootstrap.sh.tftpl", {
    files   = local.proxy_files
    install = file("${path.module}/../proxy/install.sh")
    env = {
      AWS_ACCESS_KEY_ID     = aws_iam_access_key.proxy.id
      AWS_SECRET_ACCESS_KEY = aws_iam_access_key.proxy.secret
      AWS_DEFAULT_REGION    = var.aws_region
      CLUSTER               = local.ecs_cluster_name
      SERVICE               = local.ecs_service_name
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

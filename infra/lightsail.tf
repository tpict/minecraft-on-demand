locals {
  proxy_name = "mod-proxy-${random_id.service-name.hex}"
  proxy_cidr = "${aws_lightsail_static_ip.proxy.ip_address}/32"
  proxy_files = {
    "wrapper.py"        = replace(file("${path.module}/../proxy/wrapper.py"), local.source_comment, "")
    "server.properties" = "white-list=true"
    "whitelist.json"    = jsonencode([for name in sort(tolist(var.allowed_players)) : { name = name }])
    "lazymc.toml" = templatefile("${path.module}/../proxy/lazymc.toml.tftpl", {
      minimum  = var.server_startup_time * 60
      idle     = var.server_shutdown_time * 60
      version  = var.minecraft_version
      protocol = var.minecraft_protocol
      target   = "${local.subdomain}:${local.minecraft_port}"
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
      { actions = ["ec2:StartInstances", "ec2:StopInstances"], resource = aws_instance.minecraft.arn, extra = {} },
      { actions = ["ec2:DescribeInstances"], resource = "*", extra = {} },
      { actions = ["sns:Publish"], resource = aws_sns_topic.server-notifications.arn, extra = {} },
      { actions = ["s3:GetObject"], resource = aws_s3_object.lazymc.arn, extra = {} },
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

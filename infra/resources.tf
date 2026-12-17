resource "aws_cloudwatch_log_group" "server-log-group" {
  name_prefix       = "mod-server-logs-"
  retention_in_days = 3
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

resource "random_id" "service-name" {
  byte_length = 5
  prefix      = "mod-service-"
}

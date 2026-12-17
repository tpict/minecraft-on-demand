data "aws_route53_zone" "root-hosted-zone" {
  count        = var.manage_parent_ns_record ? 1 : 0
  name         = var.domain_name
  private_zone = false
}

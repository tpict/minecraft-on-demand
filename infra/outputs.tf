output "minecraft_dns_delegation" {
  description = "For external DNS, add these NS records at the parent DNS provider."
  value = {
    name         = local.subdomain
    type         = "NS"
    nameservers  = aws_route53_zone.hosted-zone.name_servers
  }
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

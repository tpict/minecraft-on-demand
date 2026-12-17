output "mc" {
  description = "SSM target for the Minecraft console and operator policy."
  value = {
    region       = var.aws_region
    instance_id  = aws_instance.minecraft.id
    instance_arn = aws_instance.minecraft.arn
  }
}

output "minecraft_dns_delegation" {
  description = "For external DNS, add these NS records at the parent DNS provider."
  value = {
    name        = local.subdomain
    type        = "NS"
    nameservers = aws_route53_zone.hosted-zone.name_servers
  }
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "public_subnet_ids" {
  value = module.vpc.public_subnet_ids
}

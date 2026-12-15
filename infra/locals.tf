locals {
  aws_account_id = data.aws_caller_identity.current.account_id

  server_environment_variables = merge({
    EULA        = "TRUE"
    TYPE        = "VANILLA"
    VERSION     = var.minecraft_version
    MEMORY      = var.minecraft_memory
    ENABLE_RCON = "FALSE"
    }, var.server_environment_variables, {
    ONLINE_MODE             = "TRUE"
    ENABLE_WHITELIST        = "TRUE"
    ENFORCE_WHITELIST       = "TRUE"
    WHITELIST               = join(",", sort(tolist(var.allowed_players)))
    EXISTING_WHITELIST_FILE = "SYNCHRONIZE"
    ENABLE_STATUS           = "TRUE"
  })

  ecs_cluster_name = random_id.cluster-name.dec
  ecs_service_name = random_id.service-name.dec
  ecs_volume_name  = "data"

  efs_gid = 1000
  efs_uid = 1000

  minecraft_port                  = 25565
  minecraft_server_container_name = "minecraft-server"

  provisioned_vpc_enabled = var.vpc_id != null
  subdomain               = "${var.subdomain_part}.${var.domain_name}"

  tags = merge(var.tags, {
    "project-id" = local.subdomain
  })
}

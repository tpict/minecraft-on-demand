locals {
  # Keep ## notes out of startup scripts. Editing them would replace the machines.
  source_comment = "/(?m)^[ \\t]*## [^\\n]*\\n/"

  # Docker's env file needs a literal backslash-n between MOTD lines.
  motd_lines       = compact([var.server_name, var.server_description])
  motd_environment = length(local.motd_lines) > 0 ? { MOTD = join("\\n", local.motd_lines) } : {}

  # Operators can override the defaults. The final block enforces login and whitelist checks.
  server_environment_variables = merge({
    EULA        = "TRUE"
    TYPE        = "FABRIC"
    VERSION     = var.minecraft_version
    MEMORY      = var.minecraft_memory
    ENABLE_RCON = "TRUE"
    }, local.motd_environment, var.server_environment_variables, {
    ONLINE_MODE             = "TRUE"
    ENABLE_WHITELIST        = "TRUE"
    ENFORCE_WHITELIST       = "TRUE"
    WHITELIST               = join(",", sort(tolist(var.allowed_players)))
    EXISTING_WHITELIST_FILE = "SYNCHRONIZE"
    ENABLE_STATUS           = "TRUE"
    ACCEPTS_TRANSFERS       = "TRUE"
  }, var.enable_bedrock ? local.bedrock_environment : {})

  minecraft_port = 25565
  subdomain      = "${var.subdomain_part}.${var.domain_name}"

  tags = merge(var.tags, {
    "project-id" = local.subdomain
  })
}

locals {
  pack_dir = var.packwiz_dir
  # Read the two version strings written by packwiz before the image starts.
  pack_versions = local.pack_dir == null ? {} : { for pair in regexall("(?m)^\\s*(minecraft|fabric)\\s*=\\s*\"([^\"]+)\"", file("${local.pack_dir}/pack.toml")) : pair[0] => pair[1] }
  game          = local.pack_dir == null ? coalesce(var.minecraft_version, "26.4") : local.pack_versions.minecraft
  protocols     = { "26.4" = 778, "26.4.1" = 779 }
  protocol      = var.minecraft_protocol != null ? var.minecraft_protocol : local.protocols[local.game]
  pack_files = local.pack_dir != null ? {
    for name in setunion(["pack.toml", "index.toml"], fileset(local.pack_dir, "mods/*.pw.toml")) :
    name => filebase64("${local.pack_dir}/${name}")
  } : {}
  pack_environment = local.pack_dir != null ? {
    FABRIC_LOADER_VERSION = local.pack_versions.fabric
    PACKWIZ_URL           = "file:///pack/pack.toml"
  } : {}
  # Keep ## notes out of startup scripts. Editing them would replace the machines.
  source_comment = "/(?m)^[ \\t]*## [^\\n]*\\n/"

  # Docker's env file needs a literal backslash-n between MOTD lines.
  motd_lines       = compact([var.server_name, var.server_description])
  motd_environment = length(local.motd_lines) > 0 ? { MOTD = join("\\n", local.motd_lines) } : {}

  # Operators can override the defaults. The final block enforces login and whitelist checks.
  server_environment_variables = merge({
    EULA        = "TRUE"
    TYPE        = "FABRIC"
    VERSION     = local.game
    MEMORY      = var.minecraft_memory
    ENABLE_RCON = "TRUE"
    }, local.motd_environment, local.pack_environment, var.server_environment_variables, {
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

variable "enable_bedrock" {
  description = "Run Geyser Standalone on Lightsail and Floodgate on Fabric."
  type        = bool
  default     = false
  nullable    = false
  validation {
    condition     = !var.enable_bedrock || (contains(["26.4", "26.4.1"], local.game) && lookup(var.server_environment_variables, "VERSION", local.game) == local.game && lookup(var.server_environment_variables, "TYPE", "FABRIC") == "FABRIC")
    error_message = "The pinned Floodgate builds require Fabric 26.4 or 26.4.1."
  }
}

variable "enable_xbox_broadcast" {
  description = "Advertise Geyser to friends of a dedicated Xbox account."
  type        = bool
  nullable    = false
  default     = false
  validation {
    condition     = !var.enable_xbox_broadcast || var.enable_bedrock
    error_message = "Xbox broadcasting requires enable_bedrock = true."
  }
}

variable "xbox_auth_notification_email_addresses" {
  description = "Administrators to email when MCXboxBroadcast needs Microsoft sign-in."
  type        = set(string)
  default     = []
  nullable    = false
  validation {
    condition     = var.enable_xbox_broadcast || length(var.xbox_auth_notification_email_addresses) == 0
    error_message = "Xbox authentication emails require enable_xbox_broadcast = true."
  }
}

locals {
  xbox_alerts    = var.enable_xbox_broadcast && length(var.xbox_auth_notification_email_addresses) > 0
  xbox_parameter = "/${local.proxy_name}/xbox-login"
}

resource "aws_sns_topic" "xbox_auth" {
  count        = local.xbox_alerts ? 1 : 0
  name_prefix  = "mod-xbox-auth-"
  display_name = "Minecraft Xbox sign-in"
}

resource "aws_sns_topic_subscription" "xbox_auth" {
  for_each  = local.xbox_alerts ? var.xbox_auth_notification_email_addresses : toset([])
  endpoint  = each.value
  protocol  = "email"
  topic_arn = aws_sns_topic.xbox_auth[0].arn
}

# Only manage the container. The extension's refresh tokens never enter state.
resource "aws_secretsmanager_secret" "xbox" {
  count       = var.enable_xbox_broadcast ? 1 : 0
  name_prefix = "${local.proxy_name}-xbox-"
}

variable "allowed_bedrock_players" {
  description = "Exact Xbox gamertags, optionally followed by = and the player's 16-digit hexadecimal XUID."
  type        = set(string)
  default     = []
  nullable    = false
  validation {
    condition     = var.enable_bedrock || length(var.allowed_bedrock_players) == 0
    error_message = "Set enable_bedrock before adding Bedrock players."
  }
  validation {
    condition = alltrue([for entry in var.allowed_bedrock_players :
      can(regex("^[A-Za-z0-9]([A-Za-z0-9 ]{0,13}[A-Za-z0-9])?(=[0-9a-fA-F]{16})?$", entry)) &&
      !endswith(entry, "=0000000000000000")
    ])
    error_message = "Use 1–15 letters, numbers or internal spaces per gamertag, optionally followed by = and a nonzero 16-digit hexadecimal XUID."
  }
  validation {
    condition     = length(distinct([for entry in var.allowed_bedrock_players : lower(split("=", entry)[0])])) == length(var.allowed_bedrock_players)
    error_message = "List each Bedrock gamertag only once."
  }
}

locals {
  bedrock_xuids = { for entry in var.allowed_bedrock_players : split("=", entry)[0] => try(lower(split("=", entry)[1]), null) }
}

variable "bedrock_links" {
  description = "Verified whitelist XUIDs mapped to Java identities. Grants the Java player's inventory and permissions."
  type        = map(object({ name = string, uuid = string }))
  default     = {}
  nullable    = false
  validation {
    condition = alltrue([for xuid, java in var.bedrock_links : try(
      contains(values(local.bedrock_xuids), lower(xuid)) &&
      contains(var.allowed_players, java.name) &&
      can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", lower(java.uuid))), false
    )])
    error_message = "Each link needs an explicit whitelisted XUID, whitelisted Java name and online Java UUID."
  }
  validation {
    condition = alltrue([for ids in [
      keys(var.bedrock_links), values(var.bedrock_links)[*].name, values(var.bedrock_links)[*].uuid
    ] : length(distinct([for id in ids : lower(id)])) == length(ids)])
    error_message = "Each XUID, Java name and Java UUID may appear in only one link."
  }
}

data "external" "xbox" {
  for_each = var.enable_bedrock ? toset([for name, xuid in local.bedrock_xuids : name if xuid == null]) : toset([])
  program  = ["python3", "${path.module}/xbox.py", each.key]
}

resource "random_id" "floodgate" {
  count       = var.enable_bedrock ? 1 : 0
  byte_length = 16
}

# AmazonSSMManagedInstanceCore already grants the EC2 role GetParameter.
resource "aws_ssm_parameter" "floodgate" {
  count = var.enable_bedrock ? 1 : 0
  name  = "/${local.proxy_name}/floodgate"
  type  = "SecureString"
  value = random_id.floodgate[0].b64_std
}

locals {
  # Geyser sends an unprefixed Login Start. Floodgate adds the dot on EC2.
  bedrock_names = { for name in keys(local.bedrock_xuids) : name => replace(name, " ", "_") }
  bedrock_whitelist = [for name, xuid in local.bedrock_xuids : {
    name = ".${local.bedrock_names[name]}"
    uuid = xuid == null ? data.external.xbox[name].result.uuid : "00000000-0000-0000-${substr(xuid, 0, 4)}-${substr(xuid, 4, 12)}"
  }]
  projects = lookup(var.server_environment_variables, "MODRINTH_PROJECTS", "")
  bedrock_environment = merge(local.pack_dir != null ? {} : {
    MODRINTH_PROJECTS = can(regex("(^|[,\\s])fabric-api([:,\\s]|$)", local.projects)) ? local.projects : join(",", compact([local.projects, "fabric-api:7GNp109z"]))
    }, {
    JVM_OPTS                = trimspace("${lookup(var.server_environment_variables, "JVM_OPTS", "")} -Dfabric.addMods=/bedrock/floodgate.jar:/bedrock/viafabric.jar:/bedrock/backwards.jar")
    ENFORCE_SECURE_PROFILE  = "FALSE"
    WHITELIST_FILE          = "/bedrock/whitelist.json"
    EXISTING_WHITELIST_FILE = "SYNC_FILE_MERGE_LIST"
  })
}

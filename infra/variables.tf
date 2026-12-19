variable "server_availability_zone" {
  type    = string
  default = "us-east-1a"
}

variable "server_instance_type" {
  type    = string
  default = "c8a.xlarge"
}

variable "server_storage_size" {
  description = "Persistent data disk size in GiB. Grow the filesystem separately."
  type        = number
  default     = 20
}

variable "aws_region" {
  default     = "us-east-1"
  description = "The AWS region."
  nullable    = false
  type        = string
}

variable "domain_name" {
  description = "The domain name."
  type        = string
}

variable "manage_parent_ns_record" {
  description = "Create the subdomain delegation in an existing Route 53 parent zone. Leave false for external DNS."
  type        = bool
  default     = false
}

variable "minecraft_image" {
  default = "itzg/minecraft-server:java25"
  type    = string
  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_./:@-]+$", var.minecraft_image))
    error_message = "Expected a Docker image reference."
  }
}

variable "minecraft_version" {
  default = null
  type    = string
}

variable "minecraft_protocol" {
  description = "Java protocol for the sleeping MOTD. Defaults to the protocol for the pack's Minecraft version."
  default     = null
  type        = number
}

variable "packwiz_dir" {
  description = "Optional local Fabric pack directory, absolute or relative to infra/."
  type        = string
  default     = null
  validation {
    condition = var.packwiz_dir == null || (
      var.minecraft_version == null && lookup(var.server_environment_variables, "TYPE", "FABRIC") == "FABRIC" &&
      length(setintersection(keys(var.server_environment_variables), ["VERSION", "MODRINTH_PROJECTS", "FABRIC_LOADER_VERSION", "PACKWIZ_URL"])) == 0
    )
    error_message = "Packwiz requires Fabric. Remove minecraft_version and manual VERSION, MODRINTH_PROJECTS, FABRIC_LOADER_VERSION and PACKWIZ_URL overrides."
  }
}

variable "minecraft_memory" {
  default     = "5G"
  description = "JVM heap size. Leave room on the host for native memory."
  type        = string
}

variable "server_name" {
  type        = string
  default     = null
  description = "First MOTD line, proxy status heading and Bedrock pause menu name."
  validation {
    condition     = var.server_name == null || can(regex("^[^\r\n]*\\S[^\r\n]*$", var.server_name))
    error_message = "Use a non-blank, single-line server name."
  }
}

variable "server_description" {
  type        = string
  default     = null
  description = "Online MOTD line below the server name."
  validation {
    condition     = var.server_description == null || can(regex("^[^\r\n]*\\S[^\r\n]*$", var.server_description))
    error_message = "Use a non-blank, single-line server description."
  }
}

variable "server_environment_variables" {
  default     = {}
  description = "Minecraft container environment overrides by name."
  nullable    = false
  type        = map(string)
  validation {
    condition     = alltrue([for k, v in var.server_environment_variables : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k)) && can(regex("^[^\r\n]*$", v))])
    error_message = "Use valid environment names and single-line values."
  }
}

variable "server_shutdown_time" {
  default     = 20
  description = "Number of minutes to wait after the last client disconnects before terminating."
  type        = number
}

variable "server_startup_time" {
  default     = 10
  description = "Minimum minutes to stay online after Minecraft becomes ready."
  type        = number
}

variable "server_notifications_email_addresses" {
  default     = []
  description = "Email addresses to send server notifications to."
  type        = list(string)
}

variable "allowed_players" {
  description = "Case-sensitive Java usernames permitted to wake and join the server."
  type        = set(string)
  nullable    = false
  validation {
    condition     = length(var.allowed_players) > 0 && alltrue([for name in var.allowed_players : can(regex("^[A-Za-z0-9_]{1,16}$", name))])
    error_message = "Supply at least one valid Minecraft username."
  }
}

variable "proxy_ssh_cidr" {
  description = "Optional IPv4 admin network for Lightsail SSH. Closed by default."
  type        = string
  default     = null
  validation {
    condition     = var.proxy_ssh_cidr == null || (can(cidrnetmask(var.proxy_ssh_cidr)) && !can(regex("/0$", var.proxy_ssh_cidr)))
    error_message = "Provide a restricted IPv4 CIDR."
  }
}

variable "subdomain_part" {
  default     = "minecraft"
  description = "The subdomain part."
  type        = string
}

variable "tags" {
  default     = {}
  description = "The resource tags."
  nullable    = false
  type        = map(string)
}

variable "vpc_id" {
  default     = null
  description = "The VPC id."
  type        = string
}

variable "vpc_public_subnet_tag_name" {
  default     = "tier"
  description = "The name/key of the tag to be used for searching for public subnets for the VPC."
  type        = string
}

variable "vpc_public_subnet_tag_value" {
  default     = "public"
  description = "The value of the tag to be used for searching for public subnets for the VPC."
  type        = string
}

variable "vpc_isolated_subnet_tag_name" {
  default     = "tier"
  description = "The name/key of the tag to be used for searching for isolated subnets for the VPC."
  type        = string
}

variable "vpc_isolated_subnet_tag_value" {
  default     = "isolated"
  description = "The value of the tag to be used for searching for isolated subnets for the VPC."
  type        = string
}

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

variable "fargate_spot_pricing" {
  default     = false
  description = "Use Fargate Spot pricing if set to true."
  type        = bool
}

variable "minecraft_image" {
  default = "itzg/minecraft-server:java25"
  type    = string
}

variable "minecraft_version" {
  default = "26.4"
  type    = string
}

variable "minecraft_protocol" {
  description = "Java protocol number shown by lazymc while sleeping (778 for 26.4)."
  default     = 778
  type        = number
}

variable "minecraft_memory" {
  default     = "3G"
  description = "JVM heap size. Leave room in server_memory for native memory."
  type        = string
}

variable "server_debug" {
  default     = true
  description = "Setting to `true` enables debug mode, which enables cloudwatch logs for the server containers."
  type        = bool
}

variable "server_cpu_units" {
  default     = 1024
  description = "The number of cpu units used by the task running the Minecraft server."
  type        = number
}

variable "server_environment_variables" {
  default     = {}
  description = "Minecraft container environment overrides by name."
  nullable    = false
  type        = map(string)
}

variable "server_memory" {
  default     = 4096
  description = "The amount (in MiB) of memory used by the task running the Minecraft server."
  type        = number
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

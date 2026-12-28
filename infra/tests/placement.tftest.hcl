mock_provider "external" {
  mock_data "external" {
    defaults = { result = { sha256 = "abc", commit = "def" } }
  }
}

mock_provider "aws" {
  mock_data "aws_ec2_instance_type_offerings" {
    defaults = { locations = ["us-east-1a", "us-east-1d"] }
  }
  mock_data "aws_subnet" {
    defaults = { availability_zone = "us-east-1a" }
  }
}

mock_provider "aws" {
  alias = "us-east-1"
}

override_module {
  target = module.vpc
  outputs = {
    public_subnet_ids = ["subnet-1234567890abcdef0"]
    vpc_id            = "vpc-1234567890abcdef0"
  }
}

variables {
  packwiz_dir                            = null
  allowed_players                        = ["Notch"]
  domain_name                            = "example.org"
  server_availability_zone               = "us-east-1a"
  enable_bedrock                         = false
  allowed_bedrock_players                = []
  bedrock_links                          = {}
  enable_xbox_broadcast                  = false
  xbox_auth_notification_email_addresses = []
}

run "matching_public_zone" {
  command = plan
  assert {
    condition     = length(aws_ssm_parameter.floodgate) == 0 && aws_lightsail_instance.proxy.bundle_id == "nano_3_0" && !contains(keys(local.server_environment_variables), "WHITELIST_FILE")
    error_message = "Default deployment should be Java-only."
  }
  assert {
    condition     = aws_instance.minecraft.availability_zone == aws_ebs_volume.world.availability_zone && aws_instance.minecraft.subnet_id != null
    error_message = "Host must use a public subnet in the data disk AZ."
  }
}

run "custom_listing" {
  command = plan
  variables {
    server_name                  = "Sam's \"Realm\""
    server_description           = "Survival with friends"
    server_environment_variables = {}
  }
  assert {
    condition     = local.server_environment_variables.MOTD == "Sam's \"Realm\"\\nSurvival with friends"
    error_message = "Docker should receive two MOTD lines in one environment value."
  }
  assert {
    condition     = strcontains(local.proxy_files["lazymc.toml"], "sleeping = \"Sam's \\\"Realm\\\"\\nSleeping - join to wake up\"")
    error_message = "The sleeping status must retain the escaped server name."
  }
  assert {
    condition = strcontains(templatefile("${path.module}/geyser.sh.tftpl", {
      server_name        = var.server_name
      server_description = var.server_description
      parameter          = "/test/key"
      version            = 1
      address            = "192.0.2.1"
      broadcast          = ""
    }), "primary-motd: \"Sam's \\\"Realm\\\"\"\n  secondary-motd: \"Survival with friends\"\n  passthrough-motd: true")
    error_message = "Xbox discovery needs both Geyser MOTD lines before the first Bedrock ping."
  }
}

run "packwiz_bedrock" {
  command = plan
  variables {
    packwiz_dir                  = "tests/fixtures/empty-pack"
    enable_bedrock               = true
    allowed_bedrock_players      = ["Cached=000900000000000A"]
    server_environment_variables = {}
  }
  assert {
    condition = (
      local.server_environment_variables.VERSION == local.pack_versions.minecraft &&
      local.server_environment_variables.FABRIC_LOADER_VERSION == local.pack_versions.fabric &&
      local.server_environment_variables.PACKWIZ_URL == "file:///pack/pack.toml" &&
      !contains(keys(local.server_environment_variables), "MODRINTH_PROJECTS") &&
      contains(keys(local.pack_files), "index.toml") &&
      strcontains(local.proxy_files["lazymc.toml"], tostring(local.protocol))
    )
    error_message = "Use the local pack and avoid a second Fabric API installation for Bedrock."
  }
}

run "reject_stale_pins" {
  command = plan
  variables {
    packwiz_dir                  = "tests/fixtures/empty-pack"
    server_environment_variables = { MODRINTH_PROJECTS = "fabric-api:stale" }
  }
  expect_failures = [var.packwiz_dir]
}

run "bedrock" {
  command = plan
  assert {
    condition     = length(aws_secretsmanager_secret.xbox) == 0
    error_message = "Bedrock alone should not provision Xbox broadcasting."
  }
  variables {
    enable_bedrock          = true
    server_name             = "Test Server"
    allowed_bedrock_players = ["Test Player"]
    server_environment_variables = {
      MODRINTH_PROJECTS = "fabric-api:7GNp109z,lithium:TeGISspc"
      MOTD              = "Custom online listing"
    }
  }
  override_data {
    target = data.external.xbox
    values = { result = { uuid = "00000000-0000-0000-0009-000000000001" } }
  }
  assert {
    condition     = local.server_environment_variables.MOTD == "Custom online listing"
    error_message = "An explicit MOTD should override the generated online listing."
  }
  assert {
    condition     = jsondecode(local.proxy_files["whitelist.json"])[1].name == "Test_Player" && local.bedrock_whitelist[0].name == ".Test_Player" && local.bedrock_whitelist[0].uuid == "00000000-0000-0000-0009-000000000001"
    error_message = "Use the login name at wake and Floodgate identity on the server."
  }
  assert {
    condition     = local.server_environment_variables.MODRINTH_PROJECTS == var.server_environment_variables.MODRINTH_PROJECTS && local.server_environment_variables.ONLINE_MODE == "TRUE" && local.server_environment_variables.WHITELIST == "Notch" && length(aws_ssm_parameter.floodgate) == 1
    error_message = "Preserve existing Java identities, online authentication and Fabric mods."
  }
}

run "bedrock_inline_xuid" {
  command = plan
  variables {
    enable_bedrock          = true
    allowed_bedrock_players = ["Cached", "New Player=000900000000000A"]
  }
  override_data {
    target = data.external.xbox
    values = { result = { uuid = "00000000-0000-0000-0009-000000000001" } }
  }
  assert {
    condition     = length(data.external.xbox) == 1 && local.bedrock_whitelist[0].uuid == data.external.xbox["Cached"].result.uuid && local.bedrock_whitelist[1].name == ".New_Player" && local.bedrock_whitelist[1].uuid == "00000000-0000-0000-0009-00000000000a"
    error_message = "Skip lookup only for players with a supplied XUID."
  }
  assert {
    condition     = jsondecode(local.proxy_files["whitelist.json"])[1].name == "New_Player"
    error_message = "The proxy login name must exclude the XUID."
  }
}

run "reject_invalid_xuid" {
  command = plan
  variables {
    enable_bedrock          = true
    allowed_bedrock_players = ["Player=0000000000000000"]
  }
  expect_failures = [var.allowed_bedrock_players]
}

run "xbox_broadcast" {
  command = plan
  variables {
    enable_bedrock        = true
    enable_xbox_broadcast = true
  }
  assert {
    condition     = length(aws_secretsmanager_secret.xbox) == 1 && length(aws_sns_topic.xbox_auth) == 0
    error_message = "The Xbox sign-in cache must outlive proxy replacements."
  }
}

run "xbox_only_notifications" {
  command = plan
  variables {
    enable_bedrock                         = true
    enable_xbox_broadcast                  = true
    xbox_auth_notification_email_addresses = ["admin@example.org"]
    server_notifications_email_addresses   = []
  }
  assert {
    condition     = aws_sns_topic_subscription.xbox_auth["admin@example.org"].protocol == "email" && length(aws_sns_topic_subscription.server-notifications-email-subscription) == 0
    error_message = "Xbox authentication recipients must not receive start/stop notifications."
  }
}

run "xbox_emails_require_broadcast" {
  command = plan
  variables {
    xbox_auth_notification_email_addresses = ["admin@example.org"]
  }
  expect_failures = [var.xbox_auth_notification_email_addresses]
}

run "broadcast_requires_bedrock" {
  command = plan
  variables {
    enable_xbox_broadcast = true
  }
  expect_failures = [var.enable_xbox_broadcast]
}

run "bedrock_requires_opt_in" {
  command = plan
  variables {
    allowed_bedrock_players = ["Steve"]
  }
  expect_failures = [var.allowed_bedrock_players]
}

run "unsupported_instance_zone" {
  command = plan
  override_data {
    target = data.aws_ec2_instance_type_offerings.server
    values = { locations = ["us-east-1b"] }
  }
  expect_failures = [aws_ebs_volume.world]
}

run "no_public_subnet" {
  command = plan
  variables {
    server_availability_zone = "us-east-1d"
  }
  expect_failures = [aws_ebs_volume.world]
}

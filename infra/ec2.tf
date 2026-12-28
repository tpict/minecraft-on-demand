data "aws_ami" "al2023" {
  owners      = ["amazon"]
  most_recent = true
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-6.1-x86_64"]
  }
}

data "aws_ec2_instance_type_offerings" "server" {
  location_type = "availability-zone"
  filter {
    name   = "instance-type"
    values = [var.server_instance_type]
  }
}

data "aws_subnet" "public" {
  count = length(module.vpc.public_subnet_ids)
  id    = module.vpc.public_subnet_ids[count.index]
}

locals {
  # The host and its disk must share a zone. Sort so the subnet choice stays stable.
  server_subnets = sort([for subnet in data.aws_subnet.public : subnet.id if subnet.availability_zone == var.server_availability_zone])

  bootstrap = templatefile("${path.module}/ec2-bootstrap.sh.tftpl", {
    pack_files = local.pack_files
    floodgate = var.enable_bedrock ? templatefile("${path.module}/floodgate.sh.tftpl", {
      game      = local.game
      parameter = aws_ssm_parameter.floodgate[0].name
      version   = aws_ssm_parameter.floodgate[0].version
      region    = var.aws_region
      whitelist = jsonencode(local.bedrock_whitelist)
      links     = jsonencode(var.bedrock_links)
      sync      = file("${path.module}/sync-links.py")
    }) : ""
    volume       = aws_ebs_volume.world.id
    created      = aws_ebs_volume.world.create_time
    from_scratch = aws_ebs_volume.world.snapshot_id == "" && aws_ebs_volume.world.encrypted
    environment  = join("\n", [for k, v in local.server_environment_variables : "${k}=${v}"])
    unit = templatefile("${path.module}/minecraft.service.tftpl", {
      packwiz = local.pack_dir != null
      bedrock = var.enable_bedrock
      image   = var.minecraft_image
      group   = aws_cloudwatch_log_group.server-log-group.name
      region  = var.aws_region
    })
  })
}

resource "aws_instance" "minecraft" {
  depends_on                  = [module.vpc, aws_iam_role_policy.logs, aws_iam_role_policy_attachment.ssm]
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.server_instance_type
  subnet_id                   = try(local.server_subnets[0], null)
  availability_zone           = aws_ebs_volume.world.availability_zone
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.service-security-group.id]
  iam_instance_profile        = aws_iam_instance_profile.minecraft.name
  tags                        = { Name = local.subdomain }

  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
  root_block_device {
    volume_size = 10
    volume_type = "gp3"
    encrypted   = true
  }
  # EC2 runs this script only on first boot. A changed script needs a new host.
  user_data_replace_on_change = true
  user_data_base64            = base64gzip(replace(local.bootstrap, local.source_comment, ""))
  lifecycle {
    precondition {
      condition     = alltrue([for name in keys(local.pack_files) : can(regex("^[A-Za-z0-9_./+-]+$", name))])
      error_message = "Packwiz metadata filenames must be safe shell paths."
    }
    precondition {
      condition     = length(base64gzip(replace(local.bootstrap, local.source_comment, ""))) <= 21844
      error_message = "Compressed Minecraft bootstrap exceeds the EC2 user data limit (16 KiB)."
    }
    # Pick up the latest OS image on replacement, not every time Amazon publishes one.
    ignore_changes = [ami]
  }
}

# Keep the world on a separate disk so it survives host replacement.
resource "aws_ebs_volume" "world" {
  availability_zone = var.server_availability_zone
  type              = "gp3"
  size              = var.server_storage_size
  encrypted         = true
  tags              = { MinecraftWorld = local.subdomain }
  lifecycle {
    prevent_destroy = true
    precondition {
      condition     = contains(data.aws_ec2_instance_type_offerings.server.locations, var.server_availability_zone) && length(local.server_subnets) > 0
      error_message = "Select a public subnet AZ offering the configured instance type before creating storage."
    }
  }
}

resource "aws_volume_attachment" "world" {
  # AWS requires a device name. Linux finds the disk by volume ID instead.
  device_name                    = "/dev/sdf"
  volume_id                      = aws_ebs_volume.world.id
  instance_id                    = aws_instance.minecraft.id
  stop_instance_before_detaching = true
}

resource "aws_dlm_lifecycle_policy" "world" {
  depends_on         = [aws_iam_role_policy_attachment.snapshots]
  description        = "Daily Minecraft data snapshots"
  execution_role_arn = aws_iam_role.snapshots.arn
  policy_details {
    resource_types = ["VOLUME"]
    target_tags    = { MinecraftWorld = local.subdomain }
    schedule {
      name = "daily"
      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["07:00"]
      }
      retain_rule {
        count = 7
      }
    }
  }
}

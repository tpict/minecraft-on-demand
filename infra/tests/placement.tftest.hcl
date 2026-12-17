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
  allowed_players          = ["Notch"]
  domain_name              = "example.org"
  server_availability_zone = "us-east-1a"
}

run "matching_public_zone" {
  command = plan
  assert {
    condition     = aws_instance.minecraft.availability_zone == aws_ebs_volume.world.availability_zone && aws_instance.minecraft.subnet_id != null
    error_message = "Host must use a public subnet in the data disk AZ."
  }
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

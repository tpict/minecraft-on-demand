terraform {
  backend "s3" {
    region               = "us-east-1"
    key                  = "mod/terraform.tfstate"
    workspace_key_prefix = "mod/workspaces"
    encrypt              = true
    use_lockfile         = true
  }
}

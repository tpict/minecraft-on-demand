variable "lazymc_repository" {
  type        = string
  default     = "tpict/lazymc"
  description = "Public GitHub repository (owner/repo) containing lazymc."
}

variable "lazymc_branch" {
  type        = string
  default     = "with-stop-and-transfer"
  description = "Branch to build locally with Docker at plan time."
}

data "external" "lazymc" {
  program = ["bash", "${path.module}/../proxy/build.sh", var.lazymc_repository, var.lazymc_branch]
}

resource "aws_s3_bucket" "lazymc" {
  bucket_prefix = "mod-lazymc-"
}

resource "aws_s3_object" "lazymc" {
  bucket      = aws_s3_bucket.lazymc.id
  key         = "lazymc/${data.external.lazymc.result.sha256}"
  source      = "${path.module}/../proxy/dist/${data.external.lazymc.result.sha256}/lazymc"
  source_hash = data.external.lazymc.result.sha256
  metadata    = { repository = var.lazymc_repository, commit = data.external.lazymc.result.commit }
}

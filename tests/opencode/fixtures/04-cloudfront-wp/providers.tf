terraform {
  required_version = ">= 1.5"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "enable_waf" {
  description = "Create and attach the optional WAF Web ACL"
  type        = bool
  default     = true
}

locals {
  site_inputs             = jsondecode(file("${path.module}/site-inputs.json"))
  policy_key_prefix       = local.site_inputs.policy_key_prefix
  waf_rate_limit          = local.site_inputs.waf_rate_limit
  waf_managed_rule_groups = local.site_inputs.waf_managed_rule_groups
}
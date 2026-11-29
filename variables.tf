variable "public_access_cidrs" {
  description = "Administrator IPv4 /32 addresses allowed to reach the public Kubernetes API. Empty disables public access; private access always stays enabled."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([
      for cidr in var.public_access_cidrs : can(cidrnetmask(cidr)) && endswith(cidr, "/32")
    ])
    error_message = "Specify individual IPv4 addresses with /32, or an empty set for private-only access. Wider networks are not allowed."
  }
}

variable "aws_account_id" {
  description = "AWS account ID in which to create the cluster."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Use the 12-digit AWS account ID."
  }
}

variable "region" {
  description = "Commercial AWS Region in which to create the cluster."
  type        = string
  nullable    = false
}

variable "cluster_name" {
  description = "EKS cluster name. This also prefixes IAM role names."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$", var.cluster_name))
    error_message = "Use 1 to 48 letters, digits, hyphens or underscores, starting with a letter or digit."
  }
}

variable "kubernetes_version" {
  description = "EKS Kubernetes minor version supported in the selected Region."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^1[.][0-9]+$", var.kubernetes_version))
    error_message = "Use a Kubernetes minor version such as 1.37."
  }
}

variable "admin_role_arn" {
  description = "Existing IAM role in this account for the initial Kubernetes administrator."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws:iam::${var.aws_account_id}:role/.+$", var.admin_role_arn))
    error_message = "Use an IAM role ARN in the target account, including its path if present."
  }
}

variable "vpc_cidr" {
  description = "IPv4 CIDR for the cluster VPC."
  type        = string
  nullable    = false

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "Use an IPv4 CIDR such as 10.40.0.0/20."
  }
}

variable "private_subnets" {
  description = "IPv4 subnet CIDRs keyed by availability zone, with at least two distinct AZs."
  type        = map(string)
  nullable    = false

  validation {
    condition = length(var.private_subnets) >= 2 && alltrue([
      for cidr in values(var.private_subnets) : can(cidrnetmask(cidr))
    ])
    error_message = "Provide IPv4 CIDRs for at least two private subnets in distinct availability zones."
  }
}

variable "cloudwatch_observability_addon_version" {
  description = "Pinned CloudWatch Observability v8 add-on release. Verify Kubernetes/Auto Mode compatibility and its configuration schema before upgrading."
  type        = string
  default     = "v8.0.1-eksbuild.1"
  nullable    = false

  validation {
    condition     = can(regex("^v8[.][0-9]+[.][0-9]+-eksbuild[.][0-9]+$", var.cloudwatch_observability_addon_version))
    error_message = "Use an exact v8 add-on version, such as v8.0.1-eksbuild.1. Other major versions require a configuration schema review."
  }
}

variable "cloudwatch_log_retention_days" {
  description = "Retention for Fluent Bit application, dataplane, and host log groups; excludes OTel metric retention."
  type        = number
  default     = 7
  nullable    = false

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.cloudwatch_log_retention_days)
    error_message = "Use a supported CloudWatch Logs retention period in days; unlimited retention is not enabled by this configuration."
  }
}

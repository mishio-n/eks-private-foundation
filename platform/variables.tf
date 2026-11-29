variable "aws_account_id" {
  description = "AWS account containing the existing EKS cluster and Identity Center account instance."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Use the 12-digit AWS account ID."
  }
}

variable "region" {
  description = "Region shared by EKS and the Identity Center account instance."
  type        = string
  default     = "ap-northeast-1"
}

variable "cluster_name" {
  description = "Existing EKS cluster managed by the foundation state."
  type        = string
  default     = "agent-platform-dev"
}

variable "gitops_repository" {
  description = "GitHub owner/repository connected through CodeConnections (without .git)."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.gitops_repository))
    error_message = "Use owner/repository without a URL or credentials."
  }
}

variable "gitops_path" {
  description = "Kustomize overlay path inside the GitOps repository."
  type        = string
  default     = "apps/gitops-demo/overlays/dev"
}

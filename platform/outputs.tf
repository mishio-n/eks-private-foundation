output "argocd_url" {
  description = "Public Argo CD endpoint protected by Identity Center authentication."
  value       = aws_eks_capability.argocd.configuration[0].argo_cd[0].server_url
}

output "argocd_capability_arn" {
  value = aws_eks_capability.argocd.arn
}

output "identity_center_instance_arn" {
  value = one(data.aws_ssoadmin_instances.this.arns)
}

output "identity_store_id" {
  value = one(data.aws_ssoadmin_instances.this.identity_store_ids)
}

output "argocd_admin_group_id" {
  value = aws_identitystore_group.argocd_admins.group_id
}

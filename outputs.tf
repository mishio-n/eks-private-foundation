output "cluster_name" {
  description = "Name of the EKS cluster."
  value       = aws_eks_cluster.this.name
}

output "region" {
  description = "AWS Region of the cluster."
  value       = var.region
}

output "vpc_id" {
  description = "VPC to select when creating the administrator CloudShell VPC environment."
  value       = aws_vpc.cluster.id
}

output "private_subnet_ids_by_az" {
  description = "Private subnet to select when creating the CloudShell VPC environment."
  value       = { for az, subnet in aws_subnet.private : az => subnet.id }
}

output "cloudshell_security_group_id" {
  description = "Security group to select when creating the CloudShell VPC environment."
  value       = aws_security_group.cloudshell.id
}

output "auto_mode_node_pools" {
  description = "Built-in EKS Auto Mode NodePools enabled for the cluster."
  value       = aws_eks_cluster.this.compute_config[0].node_pools
}

output "node_role_arn" {
  description = "IAM role used by EKS Auto Mode nodes."
  value       = aws_iam_role.node.arn
}

output "cloudwatch_observability_addon_version" {
  description = "Pinned CloudWatch Observability add-on version installed in the cluster."
  value       = aws_eks_addon.cloudwatch_observability.addon_version
}

output "container_insights_log_groups" {
  description = "Container Insights log groups keyed by log category."
  value       = { for category, group in aws_cloudwatch_log_group.container_insights : category => group.name }
}

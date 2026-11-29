output "gitops_bootstrap_yaml" {
  description = "Initial AppProject, credential-free cluster registration and Application. Save only to an ignored local file."
  value = templatefile("${path.module}/templates/gitops-bootstrap.yaml.tftpl", {
    repository_url = local.gitops_repository_url
    cluster_arn    = data.aws_eks_cluster.this.arn
    cluster_name   = var.cluster_name
    gitops_path    = var.gitops_path
  })
}

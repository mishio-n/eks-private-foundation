resource "aws_codeconnections_connection" "gitops" {
  name          = "${substr(var.cluster_name, 0, 25)}-github"
  provider_type = "GitHub"
}

resource "aws_iam_role_policy" "argocd_gitops" {
  name = "gitops-repository-connection"
  role = aws_iam_role.argocd.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["codeconnections:UseConnection", "codeconnections:GetConnection"]
      Resource = aws_codeconnections_connection.gitops.arn
    }]
  })
}

# The capability's built-in policies manage Argo CD itself. These associations
# add discovery permissions and write access only to the demo namespace.
resource "aws_eks_access_policy_association" "argocd_discovery" {
  cluster_name  = data.aws_eks_cluster.this.name
  principal_arn = aws_iam_role.argocd.arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSAdminViewPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_capability.argocd]
}

resource "aws_eks_access_policy_association" "argocd_demo" {
  cluster_name  = data.aws_eks_cluster.this.name
  principal_arn = aws_iam_role.argocd.arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"

  access_scope {
    type       = "namespace"
    namespaces = ["gitops-demo"]
  }

  depends_on = [aws_eks_capability.argocd]
}

resource "aws_ecr_repository" "gitops_demo" {
  name                 = "${var.cluster_name}/gitops-demo"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  encryption_configuration {
    encryption_type = "AES256"
  }

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "gitops_demo" {
  repository = aws_ecr_repository.gitops_demo.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Remove untagged demo images after seven days; retain versioned releases."
      selection = {
        tagStatus   = "untagged"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = 7
      }
      action = { type = "expire" }
    }]
  })
}

output "gitops_connection_arn" {
  value = aws_codeconnections_connection.gitops.arn
}

locals {
  gitops_repository_url = "https://codeconnections.${var.region}.amazonaws.com/git-http/${var.aws_account_id}/${var.region}/${split("/", aws_codeconnections_connection.gitops.arn)[1]}/${var.gitops_repository}.git"
}

output "gitops_repository_url" {
  value = local.gitops_repository_url
}

output "gitops_demo_ecr_url" {
  value = aws_ecr_repository.gitops_demo.repository_url
}

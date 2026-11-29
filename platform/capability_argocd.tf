data "aws_eks_cluster" "this" {
  name = var.cluster_name
}

resource "aws_iam_role" "argocd" {
  name        = "${var.cluster_name}-argocd"
  description = "EKS Argo CD capability role; repository integrations are added separately."

  # Use the documented capability service trust. Cluster-role SourceArn rules
  # for eks.amazonaws.com must not be assumed to apply to this principal.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "capabilities.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
    }]
  })
}

# EKS creates the capability's cluster access entry and baseline access policy.
# No AWS permissions policy is needed before adding repository integrations.
resource "aws_eks_capability" "argocd" {
  cluster_name              = data.aws_eks_cluster.this.name
  capability_name           = "argocd"
  type                      = "ARGOCD"
  role_arn                  = aws_iam_role.argocd.arn
  delete_propagation_policy = "RETAIN"

  configuration {
    argo_cd {
      namespace = "argocd"

      aws_idc {
        idc_instance_arn = one(data.aws_ssoadmin_instances.this.arns)
        idc_region       = var.region
      }

      rbac_role_mapping {
        role = "ADMIN"

        identity {
          id   = aws_identitystore_group.argocd_admins.group_id
          type = "SSO_GROUP"
        }
      }

      # Public UI/API with Identity Center authentication, as selected for this
      # demo. No network_access block or extra interface endpoint is required.
    }
  }

  lifecycle {
    precondition {
      condition     = data.aws_eks_cluster.this.status == "ACTIVE"
      error_message = "The foundation EKS cluster must be ACTIVE before creating Argo CD."
    }
  }
}

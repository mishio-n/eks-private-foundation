mock_provider "aws" {
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/example-argocd"
    }
  }

  mock_data "aws_eks_cluster" {
    defaults = {
      name   = "agent-platform-dev"
      arn    = "arn:aws:eks:ap-northeast-1:123456789012:cluster/agent-platform-dev"
      status = "ACTIVE"
    }
  }

  mock_data "aws_ssoadmin_instances" {
    defaults = {
      arns               = ["arn:aws:sso:::instance/example"]
      identity_store_ids = ["example-store"]
    }
  }

  mock_resource "aws_codeconnections_connection" {
    defaults = {
      arn = "arn:aws:codeconnections:ap-northeast-1:123456789012:connection/example-connection"
    }
  }
}

variables {
  aws_account_id    = "123456789012"
  gitops_repository = "example-owner/example-repository"
}

run "bootstrap_uses_environment_outputs" {
  command = apply

  assert {
    condition = (
      length(split("\n---\n", output.gitops_bootstrap_yaml)) == 3 &&
      yamldecode(split("\n---\n", output.gitops_bootstrap_yaml)[0]).spec.sourceNamespaces == ["argocd"] &&
      yamldecode(split("\n---\n", output.gitops_bootstrap_yaml)[2]).spec.source.repoURL == output.gitops_repository_url &&
      yamldecode(split("\n---\n", output.gitops_bootstrap_yaml)[2]).spec.source.path == var.gitops_path &&
      yamldecode(split("\n---\n", output.gitops_bootstrap_yaml)[2]).spec.destination.server == data.aws_eks_cluster.this.arn &&
      toset(keys(yamldecode(split("\n---\n", output.gitops_bootstrap_yaml)[1]).stringData)) == toset(["name", "server", "project"])
    )
    error_message = "Bootstrap must use the selected repository and cluster, allow the Argo namespace, and contain no credentials."
  }
}

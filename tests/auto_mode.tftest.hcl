mock_provider "aws" {}

variables {
  aws_account_id      = "123456789012"
  region              = "ap-northeast-1"
  cluster_name        = "auto-mode-test"
  kubernetes_version  = "1.37"
  admin_role_arn      = "arn:aws:iam::123456789012:role/PlatformEksAdmin"
  vpc_cidr            = "10.40.0.0/20"
  public_access_cidrs = []
  private_subnets = {
    ap-northeast-1a = "10.40.0.0/22"
    ap-northeast-1c = "10.40.4.0/22"
  }
}

# Mocked planning exercises the full dependency graph without AWS credentials.
run "private_auto_mode" {
  command = plan

  assert {
    condition = (
      aws_eks_cluster.this.compute_config[0].enabled &&
      aws_eks_cluster.this.kubernetes_network_config[0].elastic_load_balancing[0].enabled &&
      aws_eks_cluster.this.storage_config[0].block_storage[0].enabled &&
      !aws_eks_cluster.this.bootstrap_self_managed_addons
    )
    error_message = "Auto Mode requires compute, load balancing, and storage together, without unmanaged add-ons."
  }

  assert {
    condition = (
      aws_eks_cluster.this.vpc_config[0].endpoint_private_access &&
      !aws_eks_cluster.this.vpc_config[0].endpoint_public_access &&
      aws_eks_cluster.this.access_config[0].authentication_mode == "API" &&
      !aws_eks_cluster.this.access_config[0].bootstrap_cluster_creator_admin_permissions
    )
    error_message = "The cluster must stay private and use explicit access entries."
  }

  assert {
    condition = (
      toset(aws_eks_cluster.this.compute_config[0].node_pools) == toset(["general-purpose"]) &&
      toset(keys(aws_iam_role_policy_attachment.node)) == toset([
        "AmazonEKSWorkerNodeMinimalPolicy", "AmazonEC2ContainerRegistryPullOnly"
      ]) &&
      contains(jsondecode(aws_iam_role.cluster.assume_role_policy).Statement[0].Action, "sts:TagSession") &&
      toset(keys(aws_iam_role_policy_attachment.cluster)) == toset([
        "AmazonEKSClusterPolicy", "AmazonEKSComputePolicy", "AmazonEKSBlockStoragePolicyV2",
        "AmazonEKSLoadBalancingPolicy", "AmazonEKSNetworkingPolicy"
      ])
    )
    error_message = "Auto Mode must use its minimal node permissions and complete cluster permissions."
  }

  assert {
    condition = (
      length(aws_subnet.private) == 2 &&
      alltrue([for subnet in aws_subnet.private : !subnet.map_public_ip_on_launch]) &&
      toset([for subnet in aws_subnet.private : subnet.cidr_block]) == toset([
        "10.40.0.0/22", "10.40.4.0/22"
      ]) &&
      alltrue([for endpoint in aws_vpc_endpoint.interface : endpoint.private_dns_enabled]) &&
      alltrue([for service in ["ecr.api", "ecr.dkr", "eks", "eks-auth"] : contains(keys(aws_vpc_endpoint.interface), service)]) &&
      aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    )
    error_message = "Keep private AWS API access and leave the third-AZ and DB CIDRs unallocated."
  }

  assert {
    condition = (
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).containerInsights.enabled &&
      jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).containerLogs.enabled &&
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).applicationSignals.enabled &&
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).manager.applicationSignals.autoMonitor.monitorAllServices &&
      jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).otelContainerInsights.enabled &&
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).otelContainerInsights.logs.enabled &&
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).otelContainerInsights.solutions.enabled &&
      jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).kubeStateMetrics.enabled &&
      jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).nodeExporter.enabled &&
      contains([for agent in jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).agents : agent.name], "cloudwatch-agent-cluster-scraper") &&
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).otlp.enabled &&
      !jsondecode(aws_eks_addon.cloudwatch_observability.configuration_values).otelPrometheusMonitor.enabled &&
      alltrue([for service in ["logs", "monitoring", "eks-auth", "ec2"] : contains(keys(aws_vpc_endpoint.interface), service)])
    )
    error_message = "Collect OTel infrastructure metrics and Fluent Bit logs privately, without duplicate Classic metrics or OTel logs."
  }

  assert {
    condition = (
      length(aws_eks_addon.cloudwatch_observability.pod_identity_association) == 1 &&
      one(aws_eks_addon.cloudwatch_observability.pod_identity_association).service_account == "cloudwatch-agent" &&
      aws_iam_role_policy_attachment.cloudwatch_observability.policy_arn == "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy" &&
      !contains(keys(aws_iam_role_policy_attachment.node), "CloudWatchAgentServerPolicy") &&
      alltrue([for group in aws_cloudwatch_log_group.container_insights : group.retention_in_days == 7]) &&
      toset(keys(aws_cloudwatch_log_group.container_insights)) == toset(["application", "dataplane", "host"])
    )
    error_message = "Use the collector service account's Pod Identity rather than node permissions, and bound retention on all log groups."
  }
}

run "custom_log_retention" {
  command = plan

  variables {
    cloudwatch_log_retention_days = 14
  }

  assert {
    condition     = alltrue([for group in aws_cloudwatch_log_group.container_insights : group.retention_in_days == 14])
    error_message = "A retention override must apply to every Container Insights log category."
  }
}

run "restricted_public_api" {
  command = plan

  variables {
    public_access_cidrs = ["203.0.113.42/32"]
  }

  assert {
    condition = (
      aws_eks_cluster.this.vpc_config[0].endpoint_private_access &&
      aws_eks_cluster.this.vpc_config[0].endpoint_public_access &&
      toset(aws_eks_cluster.this.vpc_config[0].public_access_cidrs) == toset(["203.0.113.42/32"])
    )
    error_message = "Public access must be restricted to the specified address while retaining private access."
  }
}

run "reject_unrestricted_public_api" {
  command = plan

  variables {
    public_access_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.public_access_cidrs]
}

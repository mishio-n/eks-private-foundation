# Verified against the EKS configuration schema for v8.0.1-eksbuild.1.
# Keep this add-on's release, configuration, identity, and dependencies explicit.
resource "aws_eks_addon" "cloudwatch_observability" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "amazon-cloudwatch-observability"
  addon_version               = var.cloudwatch_observability_addon_version
  resolve_conflicts_on_create = "NONE"
  resolve_conflicts_on_update = "OVERWRITE"

  configuration_values = jsonencode({
    containerInsights  = { enabled = false }
    containerLogs      = { enabled = true }
    applicationSignals = { enabled = false }
    otelContainerInsights = {
      enabled = true
      # Fluent Bit owns log collection; avoid sending the same logs twice.
      logs = { enabled = false }
      # Enable optional application/component scrapers when they are needed.
      solutions = { enabled = false }
    }
    # Explicitly include the cluster collector for API server / KSM metrics.
    agents = [
      { name = "cloudwatch-agent" },
      { name = "cloudwatch-agent-cluster-scraper", mode = "deployment", config = "default" },
    ]
    otelPrometheusMonitor = { enabled = false }
    otlp                  = { enabled = false }
    kubeStateMetrics      = { enabled = true }
    nodeExporter          = { enabled = true }
    dcgmExporter          = { enabled = false }
    neuronMonitor         = { enabled = false }
    manager = {
      applicationSignals = {
        autoMonitor = { monitorAllServices = false }
      }
    }
  })

  # Both agent workloads and Fluent Bit use this service account.
  pod_identity_association {
    role_arn        = aws_iam_role.cloudwatch_observability.arn
    service_account = "cloudwatch-agent"
  }

  depends_on = [
    aws_iam_role_policy_attachment.cloudwatch_observability,
    aws_cloudwatch_log_group.container_insights,
    aws_vpc_endpoint.interface,
    aws_vpc_security_group_ingress_rule.endpoints_from_cluster,
  ]
}

resource "aws_iam_role" "cloudwatch_observability" {
  name = "${var.cluster_name}-cloudwatch"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
      Condition = {
        StringEquals = {
          "aws:RequestTag/eks-cluster-arn"            = aws_eks_cluster.this.arn
          "aws:RequestTag/kubernetes-namespace"       = "amazon-cloudwatch"
          "aws:RequestTag/kubernetes-service-account" = "cloudwatch-agent"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cloudwatch_observability" {
  role       = aws_iam_role.cloudwatch_observability.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# Create groups before the agents start, so the default unlimited retention
# is never used. This controls raw logs; CloudWatch metric retention is separate.
resource "aws_cloudwatch_log_group" "container_insights" {
  for_each = toset(["application", "dataplane", "host"])

  name              = "/aws/containerinsights/${var.cluster_name}/${each.key}"
  retention_in_days = var.cloudwatch_log_retention_days
}

# The account instance is bootstrapped with the official SSO Admin CLI.
# AWS provider 6.74.0 does not have a resource for creating the instance itself.
# Keep the instance and personal users outside this cluster platform lifecycle.
data "aws_ssoadmin_instances" "this" {
  lifecycle {
    postcondition {
      condition     = length(self.arns) == 1 && length(self.identity_store_ids) == 1
      error_message = "Create one Identity Center account instance in the configured region before planning the platform."
    }
  }
}

resource "aws_identitystore_group" "argocd_admins" {
  identity_store_id = one(data.aws_ssoadmin_instances.this.identity_store_ids)
  display_name      = "argocd-admins"
  description       = "Administrators of the ${var.cluster_name} Argo CD capability."
}

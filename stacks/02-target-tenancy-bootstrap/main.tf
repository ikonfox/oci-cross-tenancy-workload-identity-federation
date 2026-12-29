# The target tenancy trusts JWTs from the source identity domain, and exchanges them for a
# Resource Principal Session Token (RPST): an ephemeral principal (type identityfederateddomainapp)
# that is created at the exchange. No user or group of the target tenancy is involved.
# Requests with the RPST are authorized by ordinary IAM policies of the target tenancy, which match
# the claims of the token: no cross-tenancy policy is involved.
#
# All identity resources are in a dedicated identity domain, away from the Default domain and its users.

locals {
  compartment_ocid = var.compartment_ocid != "" ? var.compartment_ocid : var.tenancy_ocid
}

resource "oci_identity_domain" "target" {
  compartment_id = local.compartment_ocid
  display_name   = var.domain_name
  description    = "Exchanges tokens of the source tenancy's workload for RPSTs (Workload Identity Federation)."
  home_region    = var.region
  license_type   = "free"

  # No administrator user and no emails: the domain is managed with Terraform.
  is_hidden_on_login       = true
  is_notification_bypassed = true
}

locals {
  domain_url = oci_identity_domain.target.url
}

locals {
  # Customer-defined label of the workload (not an OCID). The workload passes it as res_type in the token exchange.
  resource_type     = "${var.name_prefix}-orm-runner"
  stack_compartment = var.stack_compartment_ocid != "" ? var.stack_compartment_ocid : var.tenancy_ocid
}

# --- Permissions of the workload -------------------------------------------------

# The ephemeral principal of the workload: RPSTs of this identity domain whose subject is the workload
# application of the source tenancy (the `sub` of its JWT is the client ID).
# For the verification, the broadest form: every resource in the tenancy. Narrow it down for real use
# (see the README): the Resource Manager jobs run with these same permissions.
resource "oci_identity_policy" "workload" {
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-workload"
  description    = "Permissions of the workload of the source tenancy (ephemeral principal of its RPSTs)."
  statements = [
    "Allow any-user to manage all-resources in tenancy where all { request.principal.type = 'identityfederateddomainapp', request.principal.name = '${var.source_workload_client_id}', request.principal.domain.id = '${oci_identity_domain.target.id}' }",
  ]
}

# --- Token exchange -----------------------------------------------------------

# OAuth client that calls the token exchange endpoint. It has no admin roles.
resource "oci_identity_domains_app" "exchange" {
  idcs_endpoint = local.domain_url
  schemas       = ["urn:ietf:params:scim:schemas:oracle:idcs:App"]
  display_name  = "${var.name_prefix}-token-exchange"
  description   = "Exchanges JWTs of the source tenancy for RPSTs (Workload Identity Federation)."
  active        = true

  based_on_template {
    value = "CustomWebAppTemplateId"
  }

  client_type     = "confidential"
  is_oauth_client = true
  allowed_grants  = ["client_credentials"]

  lifecycle {
    # The service adds extension schemas (for example, OCITags) to `schemas`.
    ignore_changes = [schemas]
  }
}

# Trusts JWTs that are signed by the source identity domain, from the token exchange application only,
# and issues RPSTs for them. An identity domain accepts only one trust per issuer.
resource "oci_identity_domains_identity_propagation_trust" "source" {
  idcs_endpoint = local.domain_url
  schemas       = ["urn:ietf:params:scim:schemas:oracle:idcs:IdentityPropagationTrust"]
  name          = "${var.name_prefix}-source-tenancy"
  description   = "JWTs of the workload of the source tenancy, exchanged for RPSTs."
  type          = "JWT"

  attribute_sets = ["all"]
  issuer         = var.source_issuer
  active         = true

  public_key_endpoint = var.source_jwks_url
  oauth_clients       = [oci_identity_domains_app.exchange.name]

  allow_impersonation    = true
  subject_type           = "Resource"
  impersonating_resource = local.resource_type
  # Copied into the RPST (var_ext_iss, var_ext_aud), for the Audit logs and policy conditions.
  claim_propagations = ["ext_iss", "ext_aud"]

  lifecycle {
    # The service adds extension schemas (for example, OCITags) to `schemas`.
    ignore_changes = [schemas]
  }
}

# A dedicated identity domain of the source tenancy issues the JWT for the workload
# (OAuth client credentials). The target tenancy trusts this domain: it validates the JWT with the
# domain's signing certificate and exchanges it for a token of a user in the target tenancy.
#
#   workload ──client credentials──▶ [wif-source domain] ──JWT (sub = workload client ID, aud = audience)──▶ workload
#   workload ──token exchange (JWT)──▶ [target domain]  (stack 02)
#
# A dedicated domain keeps the setting below (public access to the signing certificate) and the
# applications away from the Default domain and its users.

locals {
  compartment_ocid = var.compartment_ocid != "" ? var.compartment_ocid : var.tenancy_ocid

  # Audience of the JWT. It names what the token is for, not a real URL.
  audience = "urn:${var.name_prefix}:target-tenancy:"
  scope    = "token-exchange"
}

resource "oci_identity_domain" "source" {
  compartment_id = local.compartment_ocid
  display_name   = var.domain_name
  description    = "Issues tokens for the workload that manages IAM resources in the target tenancy (Workload Identity Federation)."
  home_region    = var.region
  license_type   = "free"

  # No administrator user and no emails: the domain is managed with Terraform.
  is_hidden_on_login       = true
  is_notification_bypassed = true
}

locals {
  domain_url = oci_identity_domain.source.url
}

# The target tenancy reads the signing certificates (<domain URL>/admin/v1/SigningCert/jwk) without
# authentication, to validate the JWT. Only the public keys are published.
# This resource replaces all settings of the domain (PUT), and destroying it does not change the domain:
# use it only for a domain that this stack creates.
resource "oci_identity_domains_setting" "source" {
  idcs_endpoint = local.domain_url
  schemas       = ["urn:ietf:params:scim:schemas:oracle:idcs:Settings"]
  setting_id    = "Settings"

  csr_access                 = "none"
  signing_cert_public_access = true
}

# Resource server: defines the audience and the scope that the workload requests.
# Without a scope, the client credentials grant has nothing to issue a token for.
resource "oci_identity_domains_app" "audience" {
  idcs_endpoint = local.domain_url
  schemas       = ["urn:ietf:params:scim:schemas:oracle:idcs:App"]
  display_name  = "${var.name_prefix}-target-tenancy-audience"
  description   = "Audience of the tokens that are exchanged at the target tenancy (Workload Identity Federation)."
  active        = true

  based_on_template {
    value = "CustomWebAppTemplateId"
  }

  is_oauth_resource   = true
  audience            = local.audience
  access_token_expiry = var.access_token_expiry_seconds

  scopes {
    value       = local.scope
    description = "Exchange the token at the target tenancy."
  }

  lifecycle {
    # The service adds extension schemas (for example, OCITags) to `schemas`.
    ignore_changes = [schemas]
  }
}

# The workload's identity in the source tenancy. Its client ID is the `sub` of the JWT,
# and the policies of the target tenancy match that subject (request.principal.name of the RPST).
resource "oci_identity_domains_app" "workload" {
  idcs_endpoint = local.domain_url
  schemas       = ["urn:ietf:params:scim:schemas:oracle:idcs:App"]
  display_name  = "${var.name_prefix}-workload"
  description   = "Workload that manages IAM resources in the target tenancy (Workload Identity Federation)."
  active        = true

  based_on_template {
    value = "CustomWebAppTemplateId"
  }

  client_type     = "confidential"
  is_oauth_client = true
  allowed_grants  = ["client_credentials"]

  allowed_scopes {
    fqs = "${local.audience}${local.scope}"
  }

  depends_on = [oci_identity_domains_app.audience]

  lifecycle {
    # The service adds extension schemas (for example, OCITags) to `schemas`.
    ignore_changes = [schemas]
  }
}

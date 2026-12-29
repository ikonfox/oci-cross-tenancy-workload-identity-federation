# The settings that the function of the source tenancy needs for the token exchange, including the
# client secret of the token exchange application, stay in this tenancy: they are stored as one secret
# in the root compartment, and the function finds it by name and reads it across tenancies. The
# function therefore needs no output of this stack, and stack 01 is applied only once.
# This is the only cross-tenancy permission of this setup: list the secrets of the root compartment
# (metadata only) and read this one secret. The IAM resources are managed with the RPST.
# A vault and its key are not deleted at once: `terraform destroy` schedules the deletion (7 days at the earliest).

resource "oci_kms_vault" "this" {
  compartment_id = local.compartment_ocid
  display_name   = "${var.name_prefix}-vault"
  vault_type     = "DEFAULT"
}

resource "oci_kms_key" "this" {
  compartment_id      = local.compartment_ocid
  display_name        = "${var.name_prefix}-key"
  management_endpoint = oci_kms_vault.this.management_endpoint
  protection_mode     = "HSM"

  key_shape {
    algorithm = "AES"
    length    = 32
  }
}

locals {
  config_secret_name = "${var.name_prefix}-target-config"
}

# Read by the function of the source tenancy on every invocation (functions/wif-orm-runner/func.py).
resource "oci_vault_secret" "target_config" {
  # The function lists the secrets of the root compartment to find this one by name.
  compartment_id = var.tenancy_ocid
  vault_id       = oci_kms_vault.this.id
  key_id         = oci_kms_key.this.id
  secret_name    = local.config_secret_name
  description    = "Settings of the token exchange for the function of the source tenancy, including the client secret of the token exchange application."

  secret_content {
    content_type = "BASE64"
    content = base64encode(jsonencode({
      domain_url             = local.domain_url
      exchange_client_id     = oci_identity_domains_app.exchange.name
      exchange_client_secret = oci_identity_domains_app.exchange.client_secret
      resource_type          = local.resource_type
      stack_compartment_ocid = local.stack_compartment
    }))
  }
}

# Cross-tenancy policies must be in the root compartment. The source tenancy needs the matching
# Endorse statements (stack 01).
resource "oci_identity_policy" "source_secret_reader" {
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-source-secret-reader"
  description    = "Lets the function of the source tenancy find and read the settings of the token exchange."
  statements = [
    "Define tenancy Source as ${var.source_tenancy_ocid}",
    "Define dynamic-group SourceFunction as ${var.source_dynamic_group_ocid}",
    "Admit dynamic-group SourceFunction of tenancy Source to inspect secrets in tenancy",
    "Admit dynamic-group SourceFunction of tenancy Source to read secret-bundles in tenancy where target.secret.name = '${local.config_secret_name}'",
  ]
}

# Client secret of the workload application, which the function needs to get the JWT. The function
# reads it with its resource principal: it is not in the function configuration. The client secret of
# the token exchange application is in the vault of the target tenancy (stack 02); the function reads
# it across tenancies (policy target_secret_reader in iam.tf).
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
  workload_secret_name = "${var.name_prefix}-workload-client-secret"
}

# Client secret of the workload application in the source domain (this stack).
resource "oci_vault_secret" "workload_client_secret" {
  compartment_id = local.compartment_ocid
  vault_id       = oci_kms_vault.this.id
  key_id         = oci_kms_key.this.id
  secret_name    = local.workload_secret_name
  description    = "Client secret of the workload application (source identity domain)."

  secret_content {
    content_type = "BASE64"
    content      = base64encode(oci_identity_domains_app.workload.client_secret)
  }
}

# Permissions inside the source tenancy, scoped to the function.
# The function needs no permission for Resource Manager here: it calls Resource Manager of the target
# tenancy with the RPST, as an ephemeral principal of the target tenancy.

locals {
  policy_location = local.compartment_ocid == var.tenancy_ocid ? "tenancy" : "compartment id ${local.compartment_ocid}"
}

resource "oci_identity_dynamic_group" "wif_orm_runner" {
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-orm-runner"
  description    = "The wif-orm-runner function (Workload Identity Federation)."
  matching_rule  = "ALL {resource.type = 'fnfunc', resource.id = '${oci_functions_function.wif_orm_runner.id}'}"
}

resource "oci_identity_policy" "wif_orm_runner" {
  compartment_id = local.compartment_ocid
  name           = "${var.name_prefix}-orm-runner"
  description    = "Allows the wif-orm-runner function to read the client secret of the workload application and the configuration of stack 03."
  statements = [
    "Allow dynamic-group id ${oci_identity_dynamic_group.wif_orm_runner.id} to read secret-bundles in ${local.policy_location} where target.secret.name = '${local.workload_secret_name}'",
    "Allow dynamic-group id ${oci_identity_dynamic_group.wif_orm_runner.id} to read buckets in ${local.policy_location} where target.bucket.name = '${oci_objectstorage_bucket.iam_config.name}'",
    "Allow dynamic-group id ${oci_identity_dynamic_group.wif_orm_runner.id} to read objects in ${local.policy_location} where target.bucket.name = '${oci_objectstorage_bucket.iam_config.name}'",
  ]
}

resource "oci_identity_policy" "functions_service" {
  compartment_id = local.compartment_ocid
  name           = "${var.name_prefix}-functions-service"
  description    = "Allows the Functions service to use the network for the wif-orm-runner function."
  statements = [
    "Allow service faas to use virtual-network-family in ${local.policy_location}",
  ]
}

resource "oci_identity_policy" "function_archive" {
  compartment_id = local.compartment_ocid
  name           = "${var.name_prefix}-function-archive"
  description    = "Allows the Functions application to read the code archive of the wif-orm-runner function."
  statements = [
    "Allow any-user to read objects in ${local.policy_location} where all {request.principal.type = 'fnapp', request.principal.compartment.id = '${local.compartment_ocid}', target.bucket.name = '${oci_objectstorage_bucket.function_archive.name}'}",
  ]
}

# Cross-tenancy policy (root compartment): lets the function find (list the secrets, metadata only) and
# read the secret of the target tenancy with the settings of the token exchange. The target tenancy
# admits only that one secret to be read (stack 02). This is the only cross-tenancy permission of this setup.
resource "oci_identity_policy" "target_secret_reader" {
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-target-secret-reader"
  description    = "Lets the wif-orm-runner function find and read the settings of the token exchange in the target tenancy."
  statements = [
    "Define tenancy Target as ${var.target_tenancy_ocid}",
    "Endorse dynamic-group ${oci_identity_dynamic_group.wif_orm_runner.name} to inspect secrets in tenancy Target",
    "Endorse dynamic-group ${oci_identity_dynamic_group.wif_orm_runner.name} to read secret-bundles in tenancy Target",
  ]
}

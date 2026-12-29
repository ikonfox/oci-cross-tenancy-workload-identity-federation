# IAM resources in the target tenancy: the kind of resources that cannot be created through
# cross-tenancy policies (see docs/cross-tenancy-policy-limitation.md). Here they are created by a principal of the target tenancy.

resource "oci_identity_compartment" "this" {
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-compartment"
  description    = "Created by the workload of the source tenancy (Workload Identity Federation)."
  enable_delete  = true
}

resource "oci_identity_group" "this" {
  compartment_id = var.tenancy_ocid
  name           = "${var.name_prefix}-readers"
  description    = "Created by the workload of the source tenancy (Workload Identity Federation)."
}

resource "oci_identity_policy" "this" {
  compartment_id = oci_identity_compartment.this.id
  name           = "${var.name_prefix}-readers"
  description    = "Created by the workload of the source tenancy (Workload Identity Federation)."
  statements = [
    "Allow group id ${oci_identity_group.this.id} to read all-resources in compartment id ${oci_identity_compartment.this.id}",
  ]
}

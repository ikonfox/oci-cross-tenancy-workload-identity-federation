# Terraform configuration of stack 03, which the function uploads to the Resource Manager stack in the
# target tenancy as a zip file. (A stack in the target tenancy cannot read this bucket: the job runs as
# a principal of the target tenancy, and there is no cross-tenancy policy.)

data "oci_objectstorage_namespace" "this" {
  compartment_id = var.tenancy_ocid
}

resource "oci_objectstorage_bucket" "iam_config" {
  compartment_id = local.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.this.namespace
  name           = "${var.name_prefix}-iam-config"
  access_type    = "NoPublicAccess"
  versioning     = "Disabled"
}

resource "oci_objectstorage_object" "iam_config" {
  for_each = fileset("${path.module}/../03-cross-tenancy-iam-resources", "*.tf")

  namespace    = data.oci_objectstorage_namespace.this.namespace
  bucket       = oci_objectstorage_bucket.iam_config.name
  object       = each.value
  content      = file("${path.module}/../03-cross-tenancy-iam-resources/${each.value}")
  content_type = "text/plain"
}

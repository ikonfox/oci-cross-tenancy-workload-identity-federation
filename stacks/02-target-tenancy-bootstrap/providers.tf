# Applied by an administrator of the target tenancy, with an OCI CLI profile of that tenancy.
provider "oci" {
  config_file_profile = var.oci_config_profile
  region              = var.region
}

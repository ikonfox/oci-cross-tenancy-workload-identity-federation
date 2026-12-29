variable "oci_config_profile" {
  description = "Profile in ~/.oci/config for the source tenancy."
  type        = string
  default     = "DEFAULT"
}

variable "region" {
  description = "Home region of the source tenancy."
  type        = string
}

variable "tenancy_ocid" {
  description = "OCID of the source tenancy."
  type        = string
}

variable "compartment_ocid" {
  description = "Compartment for the identity domain. Empty means the root compartment."
  type        = string
  default     = ""
}

variable "domain_name" {
  description = "Display name of the identity domain that this stack creates for the workload."
  type        = string
  default     = "wif-source"
}

variable "name_prefix" {
  description = "Prefix for the application names."
  type        = string
  default     = "wif"
}

variable "access_token_expiry_seconds" {
  description = "Lifetime of the access token (the JWT that is exchanged at the target tenancy)."
  type        = number
  default     = 300
}

# --- Function -----------------------------------------------------------------

variable "vcn_cidr" {
  description = "CIDR block of the VCN for the function."
  type        = string
  default     = "10.2.0.0/16"
}

variable "function_shape" {
  description = "Shape of the Functions application. GENERIC_ARM did not start code-only functions in the tests."
  type        = string
  default     = "GENERIC_X86"
}

variable "functions_runtime_name" {
  description = "Runtime of the code-only function."
  type        = string
  default     = "python312.ol9"
}

variable "function_memory_in_mbs" {
  description = "Memory of the function. Importing the OCI Python SDK needs more than the minimum."
  type        = number
  default     = 1024
}

variable "orm_terraform_version" {
  description = "Terraform version of the Resource Manager stacks."
  type        = string
  default     = "1.5.x"
}

# --- Target tenancy -------------------------------------------------------------
# Known before stack 02 is applied. The other settings of the token exchange are read by the function
# from a secret of the target tenancy (stack 02), so this stack is applied once.

variable "target_tenancy_ocid" {
  description = "OCID of the target tenancy."
  type        = string
}

variable "target_region" {
  description = "Region of the target tenancy (Resource Manager endpoint)."
  type        = string
}

variable "target_config_secret_name" {
  description = "Name of the secret in the root compartment of the target tenancy with the settings of the token exchange. Output config_secret_name of stack 02."
  type        = string
  default     = "wif-target-config"
}

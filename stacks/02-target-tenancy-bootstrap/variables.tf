variable "oci_config_profile" {
  description = "Profile in ~/.oci/config for the target tenancy."
  type        = string
}

variable "region" {
  description = "Home region of the target tenancy."
  type        = string
}

variable "tenancy_ocid" {
  description = "OCID of the target tenancy."
  type        = string
}

variable "compartment_ocid" {
  description = "Compartment for the identity domain. Empty means the root compartment."
  type        = string
  default     = ""
}

variable "domain_name" {
  description = "Display name of the identity domain that this stack creates. It exchanges the token for RPSTs."
  type        = string
  default     = "wif-target"
}

variable "name_prefix" {
  description = "Prefix for the resource names."
  type        = string
  default     = "wif"
}

# --- From stack 01 (source tenancy) -------------------------------------------

variable "source_issuer" {
  description = "Issuer (iss) of the JWT. Output issuer of stack 01."
  type        = string
  default     = "https://identity.oraclecloud.com/"
}

variable "source_jwks_url" {
  description = "Signing certificates of the source identity domain. Output jwks_url of stack 01. Must be readable without authentication."
  type        = string
}

variable "source_workload_client_id" {
  description = "Client ID of the workload application in the source tenancy (the sub of the JWT). Output workload_client_id of stack 01."
  type        = string
}

# --- Resource Manager ----------------------------------------------------------

variable "stack_compartment_ocid" {
  description = "Compartment for the Resource Manager stacks that the workload creates. Empty means the root compartment."
  type        = string
  default     = ""
}

# --- Client secret of the token exchange application (vault of this tenancy) ---

variable "source_tenancy_ocid" {
  description = "OCID of the source tenancy, for the cross-tenancy policy that lets the function read the client secret."
  type        = string
}

variable "source_dynamic_group_ocid" {
  description = "OCID of the dynamic group of the function in the source tenancy. Output dynamic_group_ocid of stack 01."
  type        = string
}

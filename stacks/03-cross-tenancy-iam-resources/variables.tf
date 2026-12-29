variable "region" {
  description = "Region of the target tenancy."
  type        = string
}

variable "tenancy_ocid" {
  description = "OCID of the target tenancy."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for the resource names."
  type        = string
  default     = "wif-test"
}

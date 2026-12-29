output "compartment_id" {
  value = oci_identity_compartment.this.id
}

output "group_id" {
  value = oci_identity_group.this.id
}

output "policy_id" {
  value = oci_identity_policy.this.id
}

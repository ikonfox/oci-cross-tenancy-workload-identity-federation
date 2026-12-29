output "domain_url" {
  description = "URL of the target identity domain (token endpoint: <domain_url>/oauth2/v1/token)."
  value       = local.domain_url
}

output "domain_ocid" {
  description = "OCID of the target identity domain (request.principal.domain.id in the policies)."
  value       = oci_identity_domain.target.id
}

output "config_secret_name" {
  description = "Name of the secret with the settings of the token exchange, in the root compartment. The function of stack 01 finds it by this name (variable target_config_secret_name of stack 01)."
  value       = local.config_secret_name
}

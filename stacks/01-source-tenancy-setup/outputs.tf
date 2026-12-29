output "domain_url" {
  description = "URL of the source identity domain (token endpoint: <domain_url>/oauth2/v1/token)."
  value       = local.domain_url
}

output "jwks_url" {
  description = "Signing certificates of the source identity domain. The target tenancy reads them to validate the JWT."
  value       = "${local.domain_url}/admin/v1/SigningCert/jwk"
}

output "issuer" {
  description = "Issuer (iss) of the tokens of OCI identity domains."
  value       = "https://identity.oraclecloud.com/"
}

output "audience" {
  description = "Audience (aud) of the JWT."
  value       = local.audience
}

output "scope" {
  description = "Scope that the workload requests."
  value       = "${local.audience}${local.scope}"
}

output "workload_client_id" {
  description = "Client ID of the workload application (the sub of the JWT)."
  value       = oci_identity_domains_app.workload.name
}

output "dynamic_group_ocid" {
  description = "OCID of the dynamic group of the function. Stack 02 (cross-tenancy policy for the client secret)."
  value       = oci_identity_dynamic_group.wif_orm_runner.id
}

output "function_id" {
  description = "OCID of the wif-orm-runner function."
  value       = oci_functions_function.wif_orm_runner.id
}

output "invoke_examples" {
  description = "Examples of invoking the function with the OCI CLI."
  value = {
    whoami       = "oci fn function invoke --function-id ${oci_functions_function.wif_orm_runner.id} --file - --body '{\"action\":\"whoami\"}'"
    create_stack = "oci fn function invoke --function-id ${oci_functions_function.wif_orm_runner.id} --file - --body '{\"action\":\"create_stack\"}'"
    create_job   = "oci fn function invoke --function-id ${oci_functions_function.wif_orm_runner.id} --file - --body '{\"action\":\"create_job\",\"stack_id\":\"<stack OCID>\",\"operation\":\"APPLY\"}'"
    get_job      = "oci fn function invoke --function-id ${oci_functions_function.wif_orm_runner.id} --file - --body '{\"action\":\"get_job\",\"job_id\":\"<job OCID>\"}'"
    delete_stack = "oci fn function invoke --function-id ${oci_functions_function.wif_orm_runner.id} --file - --body '{\"action\":\"delete_stack\",\"stack_id\":\"<stack OCID>\"}'"
  }
}

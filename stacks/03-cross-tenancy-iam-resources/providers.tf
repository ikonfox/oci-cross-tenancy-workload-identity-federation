# Runs in Resource Manager of the target tenancy, as the principal that created the job:
# the ephemeral principal of the RPST (the function of stack 01 creates the job with the RPST of stack 02).
# No credentials are configured: Resource Manager sets up the authentication.
provider "oci" {
  region = var.region
}

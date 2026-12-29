# 01-source-tenancy-setup

| | |
|---|---|
| Applied in | Source tenancy |
| Applied by | Source tenancy administrator |
| Depends on | None |

## Purpose

Create a dedicated identity domain in the source tenancy, and the identity of the workload in it. The domain issues a JWT for the workload (OAuth client credentials), and the target tenancy exchanges the JWT for a Resource Principal Session Token (RPST) of an ephemeral principal of its own (stack 02).

A dedicated domain keeps the settings and the applications for Workload Identity Federation away from the Default domain and its users.

## Resources

| Resource | Purpose |
|---|---|
| Identity domain `wif-source` (free) | Issues the JWT. No administrator user, hidden on the sign-in page |
| Settings of the domain | `signing_cert_public_access = true`: the target tenancy reads the signing certificates (`<domain URL>/admin/v1/SigningCert/jwk`) without authentication to validate the JWT. Only the public keys are published |
| Application `<prefix>-target-tenancy-audience` | Resource server that defines the audience (`aud`) and the scope of the JWT |
| Application `<prefix>-workload` | Confidential application (client credentials) that represents the workload. Its client ID is the subject (`sub`) of the JWT |
| Function `wif-orm-runner` and its application, network, logs | The workload: exchanges the token and manages Resource Manager stacks in the target tenancy as an ephemeral principal of the target tenancy (see [the function](#the-function)) |
| Vault, key, and a secret | Client secret of the workload application. The function reads it with its resource principal |
| Bucket `<prefix>-iam-config` | The Terraform configuration of stack 03, uploaded as objects |
| Bucket `<prefix>-function-archive` | The code archive of the function |
| Dynamic group and policies | Only for the function: read its secret and the configuration bucket. No permission for Resource Manager is needed in this tenancy |
| Policy `<prefix>-target-secret-reader` (root compartment) | Cross-tenancy policy (`Endorse`): the function lists the secrets of the target tenancy (`inspect secrets`) to find the settings of the token exchange, and reads them (`read secret-bundles`). Stack 02 admits reading only that secret |

## Notes

- The settings resource (`oci_identity_domains_setting`) replaces all settings of the domain, and destroying it does not change the domain. Use it only for a domain that this stack creates, never for the Default domain.
- Creating the identity domain takes a few minutes.
- The vault and its key are not deleted at once by `terraform destroy`: they are scheduled for deletion (7 days at the earliest).

## The Function

The function exchanges the token and calls Resource Manager of the target tenancy: see [the token flow](../../docs/architecture.md#token-flow). It is invoked with an action:

| Action | Parameters | Returns |
|---|---|---|
| `whoami` | — | Claims of the JWT and of the RPST (creates nothing) |
| `create_stack` | `name_prefix` (default `wif-test`), `display_name` (optional) | Stack OCID. The stack is created in the target tenancy, with the configuration of stack 03 uploaded as a zip file |
| `create_job` | `stack_id`, `operation` (`PLAN`, `APPLY`, or `DESTROY`) | Job OCID (apply and destroy are approved automatically) |
| `get_job` | `job_id`, `include_logs` (optional) | Job state, failure details, error logs |
| `delete_stack` | `stack_id` | — |

The function exchanges a new token on every invocation. The commands are printed by `terraform output invoke_examples`.

## Usage

Apply this stack once, before stack 02. It needs only values known in advance: the target tenancy and its region.

```sh
cp terraform.tfvars.example terraform.tfvars   # Fill in your values, including target_tenancy_ocid and target_region
./functions/wif-orm-runner/build.sh            # Build the code archive (run again after changing the code)
terraform init
terraform apply
```

The function needs no output of stack 02: on every invocation, it finds the secret `<prefix>-target-config` of stack 02 by its name in the root compartment of the target tenancy (`target_config_secret_name`), and reads the settings of the token exchange from it (the URL of the target identity domain, the client ID and the client secret of the token exchange application, the resource type, and the compartment for the stacks). Until stack 02 is applied, the function fails with "Secret ... not found". The cross-tenancy policies (`Endorse` here, `Admit` in stack 02) take effect within minutes.

The client secrets are stored in the Terraform state of each stack (as attributes of the applications, and as the content of the vault secrets): keep the state files private.

## Outputs

| Output | Used by |
|---|---|
| `jwks_url`, `issuer`, `workload_client_id` | Stack 02 (variables of the trust) |
| `dynamic_group_ocid` | Stack 02 (cross-tenancy policy for the settings of the token exchange) |
| `function_id`, `invoke_examples` | Invoking the function |

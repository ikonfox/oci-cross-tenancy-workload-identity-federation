# 02-target-tenancy-bootstrap

| | |
|---|---|
| Applied in | Target tenancy |
| Applied by | Target tenancy administrator |
| Depends on | 01-source-tenancy-setup |

## Purpose

Create a dedicated identity domain in the target tenancy, and set up in it the trust that exchanges the JWTs of the source tenancy's workload for Resource Principal Session Tokens (RPSTs). After this stack is applied, the workload can manage IAM resources in the target tenancy without an administrator of the target tenancy.

An RPST represents an **ephemeral principal** of the target tenancy (type `identityfederateddomainapp`) that is created at the exchange. No user or group of the target tenancy is involved: the policies of the target tenancy match the claims of the token.

## Resources

| Resource | Purpose |
|---|---|
| Identity domain `wif-target` (free) | Holds the identity resources below, away from the Default domain. No administrator user, hidden on the sign-in page |
| Application `<prefix>-token-exchange` | Confidential application without admin roles that calls the token exchange endpoint |
| Identity propagation trust `<prefix>-source-tenancy` | Trusts JWTs signed by the source identity domain (`public_key_endpoint`) from the token exchange application only, and issues RPSTs (`subject_type = "Resource"`, `impersonating_resource = "<prefix>-orm-runner"`). The claims `iss` and `aud` of the JWT are copied into the RPST |
| Vault, key, and secret `<prefix>-target-config` (root compartment) | The settings of the token exchange for the function of stack 01, as JSON: the URL of this identity domain, the client ID and the client secret of the token exchange application, the resource type of the trust, and the compartment for the Resource Manager stacks. The function finds the secret by its name, so it needs no output of this stack |
| Policy `<prefix>-source-secret-reader` (root compartment) | Cross-tenancy policy (`Admit`): the function of stack 01 (its dynamic group in the source tenancy) lists the secrets of the root compartment (`inspect secrets`: metadata only, not their contents), and reads this secret only (`read secret-bundles where target.secret.name = ...`). Endorsed by stack 01 |
| Policy `<prefix>-workload` | Permissions of the ephemeral principal of the workload (see below). **For the verification only, the broadest form.** The Resource Manager jobs run with these same permissions |

The policy matches the principal type, the subject of the JWT (the client ID of the workload application of stack 01), and this identity domain:

```
Allow any-user to manage all-resources in tenancy where all {
  request.principal.type = 'identityfederateddomainapp',
  request.principal.name = '<client ID of the workload application>',
  request.principal.domain.id = '<OCID of the wif-target domain>'
}
```

> [!WARNING]
> The workload has administrator-level permissions in the target tenancy (`manage all-resources in tenancy`), for the verification. For real use, narrow them down to what stack 03 manages. Note that a condition on the name (`where target.compartment.name = /wif-test-*/`) did not allow creating a compartment under the root compartment in the test, probably because the permission is checked on the parent compartment: grant `manage compartments` in a dedicated parent compartment instead.

## Notes

- An identity domain accepts only one identity propagation trust per issuer (a second one fails with `409`). All OCI identity domains issue JWTs as `https://identity.oraclecloud.com/`, so a domain can trust only one source identity domain.
- The vault and its key are not deleted at once by `terraform destroy`: they are scheduled for deletion (7 days at the earliest).
- Applications of an identity domain must be deactivated before they are deleted, and an identity domain must be deactivated before it is deleted: `terraform destroy` does neither. See [troubleshooting](../../docs/troubleshooting.md#deleting-an-identity-domain-application-fails-with-400).

## Usage

```sh
cp terraform.tfvars.example terraform.tfvars   # Fill in your values and the outputs of stack 01 (including dynamic_group_ocid)
terraform init
terraform plan
terraform apply
```

## Outputs

| Output | Used by |
|---|---|
| `config_secret_name` | Stack 01 (`target_config_secret_name`; the default matches the default prefix) |
| `domain_url` | Reference (token endpoint) |
| `domain_ocid` | Policies (`request.principal.domain.id`) |

## Verification

After stacks 01 and 02 are applied, the function of stack 01 exchanges a token and returns the claims of the JWT and of the RPST, without creating anything:

```sh
cd ../01-source-tenancy-setup
oci fn function invoke --function-id "$(terraform output -raw function_id)" --file - --body '{"action":"whoami"}'
```

The RPST has `ptype` = `resource`, an `identityfederateddomainapp` as `sub`, and the target tenancy as `tenant`. To manage IAM resources with it, see [stack 03](../03-cross-tenancy-iam-resources/).

### Results

Tested on 2026-12-29, with the parent tenancy as the source and the child tenancy as the target (ap-tokyo-1). The only cross-tenancy policies were those for finding and reading the settings of the token exchange (a secret of the target tenancy).

**Tokens**

| Token | Claim | Value |
|---|---|---|
| JWT from the source domain | `iss` | `https://identity.oraclecloud.com/` |
| | `sub`, `client_id` | Client ID of the workload application |
| | `aud`, `scope` | `urn:wif:target-tenancy:`, `token-exchange` |
| | Lifetime | 300 seconds (`access_token_expiry` of the audience application) |
| RPST from the target domain | `iss` | `authService.oracle.com` |
| | `sub`, `res_id` | OCID of an `identityfederateddomainapp` |
| | `ptype`, `ttype` | `resource`, `res_sp` |
| | `res_type`, `resource_sub_type` | `identityfederateddomainapp`, `wif-orm-runner` (the `impersonating_resource` of the trust) |
| | `tenant`, `res_tenant`, `res_compartment` | OCID of the **target** tenancy (the compartment is its root) |
| | `var_name`, `var_domain.id` | Subject of the JWT, OCID of the identity domain (matched by `request.principal.name` and `request.principal.domain.id`) |
| | `var_ext_iss`, `var_ext_aud` | The claims copied from the JWT (`claim_propagations`) |
| | Lifetime | 20 minutes by default; `rpst_exp` of the exchange sets it **in minutes** (`60` gave 3600 seconds), at most 720 minutes (12 hours) |

**Requests with the RPST**

| Request | Result |
|---|---|
| List compartments, list users (OCI CLI, `--auth security_token`) | Succeeded |
| Create and delete group `wif-rpst-test-group` (OCI CLI) | **Created**, deleted |

**Settings of the token exchange**: the function of the source tenancy found the secret `<prefix>-target-config` by its name and read it on every invocation. The audit log of the target tenancy recorded `ListSecrets` and `GetSecretBundle` with the resource principal of the function (`auth-type` `resource`, tenant: the source tenancy), status 200. The first `whoami` right after stack 02 was applied succeeded.

**Audit logs of the target tenancy**: the requests of the OCI CLI were recorded with an `identityfederateddomainapp` of the **target tenancy** as the principal. For Resource Manager, see the [results of stack 03](../03-cross-tenancy-iam-resources/#results).

**Findings**

1. A workload of the source tenancy can create IAM resources in the target tenancy (here a group, with the OCI CLI) without any cross-tenancy policy for IAM, which [the tests with cross-tenancy policies](../../docs/cross-tenancy-policy-limitation.md) showed to be impossible.
2. The target tenancy sees a principal of its own (an ephemeral principal of its identity domain): permissions come from ordinary policies of the target tenancy, and they match the claims of the token.
3. Free identity domains support the identity propagation trust and the RPST.
4. Cross-tenancy policies work for finding and reading a vault secret (`inspect secrets`, `read secret-bundles`), unlike for managing IAM resources: the settings and the client secret can stay in the tenancy that owns them, and stack 01 needs no output of stack 02.

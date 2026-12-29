# Troubleshooting

## 404-NotAuthorizedOrNotFound when creating IAM resources in another tenancy

### Symptom

Creating IAM resources (compartments, groups, dynamic groups, policies, users) in another tenancy fails, even though cross-tenancy policies are in place and other resources in the same tenancy are created without problems.

```
Error: 404-NotAuthorizedOrNotFound, Authorization failed or requested resource not found.
Suggestion: Either the resource has been deleted or service Identity Group need policy to access this resource.
Request Target: POST https://identity.ap-tokyo-1.oci.oraclecloud.com/20160918/groups
Operation Name: CreateGroup
```

### Cause

IAM resources cannot be created through cross-tenancy policies, even the broadest ones. The error message is misleading: OCI returns `404` instead of `403` for authorization failures, and the suggestion points to a missing policy. Adding or broadening policies does not help.

See [cross-tenancy-policy-limitation.md](cross-tenancy-policy-limitation.md#test-c-broad-test-of-resource-types) for which resource types are affected (including network sources, identity domains, and the identity domains API, which returns `401`).

### Fix

Authenticate as a principal of the target tenancy instead of relying on cross-tenancy policies. This repository uses Workload Identity Federation for that: see the [README](../README.md#solution).

## Terraform data sources for IAM in another tenancy return nothing

### Symptom

Data sources such as `oci_identity_users`, `oci_identity_groups`, `oci_identity_dynamic_groups`, `oci_identity_policies`, and `oci_identity_domains`, pointed at another tenancy, return empty lists. Terraform shows no error, and the plan or the apply job succeeds.

### Cause

The list APIs fail with `404-NotAuthorizedOrNotFound` across tenancies (this is recorded in the Audit logs of the target tenancy), and the OCI Terraform provider treats the 404 of a list call as "no results". Listing compartments, availability domains, and tag namespaces works across tenancies.

### Fix

Do not rely on these data sources across tenancies, and check the Audit logs of the target tenancy when a list is unexpectedly empty. To read IAM information of the target tenancy, authenticate as a principal of the target tenancy.

## 404-NotAuthorizedOrNotFound when launching a compute instance in another tenancy

### Symptom

`LaunchInstance` fails with `404-NotAuthorizedOrNotFound` across tenancies, even though other resources in the same compartment (including the subnet that the instance uses, container instances, and OKE clusters) are created without problems. The same launch succeeds when run by the target tenancy administrator.

### Cause

Not identified. The Audit logs of the target tenancy record only `LaunchInstance` with 404. One possible cause is the platform image, which is not a resource of the target tenancy.

If the shape is an Always Free shape, also check the service limits: a child tenancy in an organization may have no Always Free limits (`vm-standard-e2-1-micro-count` and `adb-free-count` were 0 in the test). In the test, a paid shape failed in the same way.

### Fix

None found yet. Launch instances as a principal of the target tenancy.

## Code-only function does not start on GENERIC_ARM (503 Timed out - server too busy)

### Symptom

Every invocation of a code-only function (`source_type = "ARCHIVE"`, runtime `python312.ol9`) in a `GENERIC_ARM` application fails after 180 seconds. The invocation logs show no container (`containerId: n/a`) and no output from the function code. With the default read timeout of the OCI CLI (60 seconds), the CLI gives up first and retries, and the logs show `444 - Client request aborted`.

```
Served function invocation request in 180.011 seconds with error code 503 - FunctionInvokeServiceUnavailable (503): Timed out - server too busy
```

### Cause

Not identified. The same functions started without problems after changing the application shape to `GENERIC_X86` (first invocation: about 40 seconds). Network, service limits, and the function code were ruled out with a function that only returns a fixed string.

### Fix

Use `GENERIC_X86` for the Functions application. The `python312.ol9` runtime supports both architectures.

## Token exchange: the signing certificate of the source identity domain returns 401

### Symptom

`<source domain URL>/admin/v1/SigningCert/jwk` returns `401` without authentication, so the target identity domain cannot read the public keys to validate the JWT.

### Cause

Public access to the signing certificate is disabled by default.

### Fix

Enable it for the source domain (`signing_cert_public_access = true` of `oci_identity_domains_setting`, or **Configure client access** in the domain settings of the console). The settings resource replaces all settings of the domain: use it only for a domain that you create for this purpose, as stack 01 does.

## OCI CLI fails with "DecodeError: Invalid crypto padding" with a security token

### Symptom

Every OCI CLI command with `--auth security_token` fails with `DecodeError: Invalid crypto padding`.

### Cause

The token file ends with a newline (for example, written with `jq -r`). The OCI CLI reads the file as is, and the newline becomes part of the token signature.

### Fix

Write the token without a trailing newline (for example, `jq -j`).

## The plan always shows changes for identity domain resources

### Symptom

Right after `terraform apply`, the plan shows in-place updates: `schemas` of applications and of the identity propagation trust lose an extension schema (for example, `urn:ietf:params:scim:schemas:oracle:idcs:extension:OCITags`), and attributes of the identity propagation trust are added again.

### Cause

The service adds extension schemas to `schemas`, and some attributes of an identity propagation trust are not returned by default, so Terraform reads them as empty.

### Fix

Ignore changes of `schemas` (`lifecycle { ignore_changes = [schemas] }`), and read all attributes of the identity propagation trust (`attribute_sets = ["all"]`), as stack 02 does.

## Creating a compartment fails with a condition on the compartment name

### Symptom

With a policy such as `manage compartments in tenancy where target.compartment.name = /wif-test-*/`, creating a compartment `wif-test-compartment` under the root compartment fails, while a group with a similar condition (`target.group.name`) is created:

```
Error: 404-NotAuthorizedOrNotFound, Authorization failed or requested resource not found.
Operation Name: CreateCompartment
```

### Cause

Not confirmed. The permission to create a compartment is probably checked on the parent compartment (here, the root compartment), whose name does not match the condition.

### Fix

Grant `manage compartments` without a name condition, in a dedicated parent compartment (`manage compartments in compartment <parent>`), and create the managed compartments under it. In the test, `manage all-resources in tenancy` also worked, but it is too broad for real use.

## Creating a second identity propagation trust fails with 409

### Symptom

```
Error: 409-BadErrorResponse,
Suggestion: The resource is in a conflicted state.
Operation Name: CreateIdentityPropagationTrust
```

The identity domain already has a trust with the same issuer.

### Cause

An identity domain accepts only one identity propagation trust per issuer. All OCI identity domains issue JWTs as `https://identity.oraclecloud.com/`, so two trusts for OCI identity domains always have the same issuer.

### Fix

Change the existing trust instead, or create the second trust in another identity domain.

## Deleting an identity domain application fails with 400

### Symptom

`terraform destroy`, or a replacement of an `oci_identity_domains_app`, fails:

```
Error: 400-BadErrorResponse,
Request Target: DELETE https://idcs-....identity.oraclecloud.com:443/admin/v1/Apps/<id>
Operation Name: DeleteApp
```

### Cause

An active application cannot be deleted, and the provider does not deactivate it first.

### Fix

Deactivate the application, then run Terraform again:

```sh
oci identity-domains app-status-changer put --endpoint <domain URL> --app-status-changer-id <app id> \
  --active false --schemas '["urn:ietf:params:scim:schemas:oracle:idcs:AppStatusChanger"]' --force
```

The app ID is the `id` of the resource in the Terraform state.

## Deleting an identity domain fails

### Symptom

`terraform destroy` of an `oci_identity_domain` fails while deleting the domain.

### Cause

Only an inactive identity domain can be deleted, and the provider does not deactivate it first.

### Fix

Delete the resources in the domain first (applications must be deactivated, see above), deactivate the domain, then run Terraform again:

```sh
oci iam domain deactivate --domain-id <domain OCID>
```

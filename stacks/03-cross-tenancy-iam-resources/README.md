# 03-cross-tenancy-iam-resources

| | |
|---|---|
| Applied in | Target tenancy (Resource Manager) |
| Applied by | The function of stack 01, as an ephemeral principal of the target tenancy (RPST, stack 02) |
| Depends on | 01-source-tenancy-setup, 02-target-tenancy-bootstrap |

## Purpose

Manage IAM resources in the target tenancy: the kind of resources that cannot be created through cross-tenancy policies (see [the limitation](../../docs/cross-tenancy-policy-limitation.md)).

This directory is the Terraform configuration of a Resource Manager stack. It is not applied locally: stack 01 uploads the `*.tf` files to a bucket, and the function `wif-orm-runner` creates the stack in the target tenancy with them and runs the jobs. Resource Manager runs the jobs as the principal that created them, which is the ephemeral principal (`identityfederateddomainapp`) of the RPST that the function got from the target tenancy.

## Resources

| Resource | Name |
|---|---|
| Compartment (under the root compartment) | `<prefix>-compartment` |
| Group | `<prefix>-readers` |
| Policy in the compartment | `<prefix>-readers`: `Allow group id <group> to read all-resources in compartment id <compartment>` |

The prefix is `wif-test` by default. What the stack may create depends on the policy of the workload (stack 02).

## Usage

After stack 01 (both applies) and stack 02, once the token exchange works (`whoami`, see [stack 02](../02-target-tenancy-bootstrap/#verification)):

```sh
cd ../01-source-tenancy-setup
terraform output invoke_examples

oci fn function invoke --function-id <function OCID> --file - --body '{"action":"create_stack"}'
oci fn function invoke --function-id <function OCID> --file - --body '{"action":"create_job","stack_id":"<stack OCID>","operation":"APPLY"}'
oci fn function invoke --function-id <function OCID> --file - --body '{"action":"get_job","job_id":"<job OCID>"}'
```

To change the configuration, edit the files here and apply stack 01 again (the objects in the bucket are updated); the function uploads the current files when it creates a stack.

## Results

Tested on 2026-12-29 with the parent tenancy as the source and the child tenancy as the target (ap-tokyo-1), without any cross-tenancy policy for IAM, through the function:

| Step | Result |
|---|---|
| `create_stack` | Stack `wif-test-iam-resources` created in the root compartment of the target tenancy, with the 5 files of this directory |
| `create_job` APPLY | **Succeeded: compartment, group, and policy created** |
| `create_job` DESTROY, `delete_stack` | Succeeded |

```
Plan: 3 to add, 0 to change, 0 to destroy.
oci_identity_group.this: Creation complete after 2s
oci_identity_compartment.this: Creation complete after 7s
oci_identity_policy.this: Creation complete after 0s
Apply complete! Resources: 3 added, 0 changed, 0 destroyed.
```

The Audit log of the target tenancy records `CreateStack` and `CreateJob` (from the function) and `CreateCompartment`, `CreateGroup`, and `CreatePolicy` (from the Resource Manager job) with an `identityfederateddomainapp` of the **target tenancy** as the principal. There is no user of the target tenancy behind it.

## Clean up

```sh
oci fn function invoke --function-id <function OCID> --file - --body '{"action":"create_job","stack_id":"<stack OCID>","operation":"DESTROY"}'
oci fn function invoke --function-id <function OCID> --file - --body '{"action":"delete_stack","stack_id":"<stack OCID>"}'
```

A deleted compartment stays in the list of compartments in the `DELETED` state, renamed with a suffix (for example `wif-test-compartment.<random>`), so the same name can be used again.

## Inputs (stack variables, set by the function)

| Variable | Value |
|---|---|
| `region` | Region of the target tenancy |
| `tenancy_ocid` | OCID of the target tenancy |
| `name_prefix` | `name_prefix` of the `create_stack` request (default `wif-test`) |

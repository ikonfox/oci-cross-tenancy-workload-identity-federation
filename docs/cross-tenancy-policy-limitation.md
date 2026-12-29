# Cross-Tenancy Policy Limitation

Through cross-tenancy policies, Resource Manager in one tenancy can create non-IAM resources in another tenancy, but **cannot create IAM resources**. This document records how the limitation was tested and what was found. The test code is not part of this repository.

## Test Environment

| Item | Value |
|---|---|
| Tenancies | Parent and child tenancies (Organization Management). Source: parent, target: child |
| Region | ap-tokyo-1 (home region of both tenancies) |
| Resource Manager Terraform version | 1.5.x |
| OCI Terraform provider | 10.1.0 |
| Dates | 2026-12-27 and 2026-12-28 |

## Cross-Tenancy Policies

To rule out mistakes in narrowing the scope, the policies used the broadest form: `any-user`, `manage all-resources`, and `in tenancy`.

**Parent tenancy** (root compartment):

```
Define tenancy Child as <child tenancy OCID>
Endorse any-user to manage all-resources in tenancy Child
```

**Child tenancy** (root compartment):

```
Define tenancy Parent as <parent tenancy OCID>
Admit any-user of tenancy Parent to manage all-resources in tenancy
```

> [!WARNING]
> These policies give every principal in the parent tenancy administrator-level access to the child tenancy. Use them only in test tenancies and delete them right after the test.

## Tests

| Test | Who creates the stack and the jobs | Where the stack is | What is tested |
|---|---|---|---|
| [A](#test-a-jobs-run-by-a-user) | A user of the parent tenancy | Parent tenancy | Control resources (VCN, bucket) and IAM resources (compartment, group, dynamic group, policy, user) |
| [B](#test-b-jobs-run-by-a-function) | A function in the parent tenancy (resource principal) | Parent tenancy | The same as A |
| [C](#test-c-broad-test-of-resource-types) | The same function | Parent tenancy | About 50 resource types of many services, and reading IAM information |
| [D](#test-d-stack-in-the-child-tenancy) | The same function | **Child** tenancy | The same as A |

In every test, Terraform ran in Resource Manager and created the resources in the child tenancy (`region` and the child tenancy's compartment as stack variables, no credentials in the provider block).

## Test A: Jobs Run by a User

A user of the parent tenancy created two stacks from the console, with the same configuration and different variables, and ran a plan job and an apply job on each:

| Stack | Resources | Plan job | Apply job |
|---|---|---|---|
| Control | VCN, Object Storage bucket | Succeeded | **Succeeded** |
| Mixed | VCN, Object Storage bucket, and the IAM resources | Succeeded | **Failed** |

The plan jobs succeed because Terraform does not call the create APIs during planning. The problem appears only at apply.

**Resources (apply job of the mixed stack)**

All resources were created in parallel in the same job, with the same principal and the same policies.

| Resource | Result | API |
|---|---|---|
| VCN | Created | — |
| Object Storage bucket | Created | — |
| Compartment | `404-NotAuthorizedOrNotFound` | `POST /20160918/compartments` (CreateCompartment) |
| Group | `404-NotAuthorizedOrNotFound` | `POST /20160918/groups` (CreateGroup) |
| Dynamic group | `404-NotAuthorizedOrNotFound` | `POST /20160918/dynamicGroups` (CreateDynamicGroup) |
| Policy | `404-NotAuthorizedOrNotFound` | `POST /20160918/policies` (CreatePolicy) |
| User | `404-NotAuthorizedOrNotFound` | `POST /20160918/users` (CreateUser) |

Error (the same for every IAM resource, except the resource name):

```
Error: 404-NotAuthorizedOrNotFound, Authorization failed or requested resource not found.
Suggestion: Either the resource has been deleted or service Identity Compartment need policy to access this resource. Policy reference: https://docs.oracle.com/en-us/iaas/Content/Identity/Reference/policyreference.htm
Request Target: POST https://identity.ap-tokyo-1.oci.oraclecloud.com/20160918/compartments
Provider version: 10.1.0, released on 2026-12-22.
Operation Name: CreateCompartment
```

OCI returns `404` rather than `403` for authorization failures, and the suggestion points to a missing policy. Neither tells you that the operation is not possible across tenancies at all.

**Audit logs of the child tenancy**

| Field | Value |
|---|---|
| Principal | The parent tenancy user who created the job |
| Tenant ID | Parent tenancy |
| Caller | An instance of the Resource Manager runner |
| Events | `CreateVcn` and `CreateBucket`: 200. `CreateCompartment`, `CreateGroup`, `CreateDynamicGroup`, `CreatePolicy`, `CreateUser`: 404 |

Resource Manager runs the job with the permissions of the principal that created the job, and the operations are recorded in the target tenancy as that principal.

## Test B: Jobs Run by a Function

A function in the parent tenancy created the stack and the apply job, authenticated as its resource principal. This is closer to the target architecture, and shows which principal Resource Manager uses when a function creates the job.

```
[Parent tenancy]
  Function (resource principal) ── create stack, create apply job, get job
          │
          ▼
  Resource Manager ◀── reads the configuration ── Object Storage bucket
          │
          └── Terraform ──▶ [Child tenancy] VCN, bucket, IAM resources
```

The function's permissions in the parent tenancy were scoped to it (a dynamic group that matches only the function, with `manage orm-stacks`, `manage orm-jobs`, and reading the configuration bucket). The cross-tenancy policies were kept in the broadest form (`any-user`), so whichever principal Resource Manager uses for the job is covered.

**Function runtime**

| Item | Value |
|---|---|
| Deployment | Code archive (`source_type = "ARCHIVE"`) from Object Storage, no container image |
| Application shape | `GENERIC_X86` (`GENERIC_ARM` did not start the function: see [troubleshooting](troubleshooting.md#code-only-function-does-not-start-on-generic_arm-503-timed-out---server-too-busy)) |
| Runtime | `python312.ol9` (Python 3.12.16, x86_64) |
| Provided by the runtime | `fdk` 0.1.134 and its dependencies only. **The OCI Python SDK is not provided**: it was bundled in the archive (`oci` 2.195.1) |

**Results**

| Step | Result |
|---|---|
| Create the stack | Succeeded (configuration source: the bucket) |
| Create the apply job | Succeeded |
| Apply job | **Failed** after about 50 seconds (`TERRAFORM_EXECUTION_ERROR`) |
| VCN, Object Storage bucket | Created |
| Compartment, group, dynamic group, policy, user | `404-NotAuthorizedOrNotFound`, the same errors as in Test A |

**Audit logs**

| Tenancy | Events | Principal |
|---|---|---|
| Parent | `CreateStack`, `CreateJob`, `GetJob`, `GetJobLogs` | The function's resource principal (`authType: resource`, principal: the function OCID) |
| Child | `CreateVcn`, `CreateBucket`: 200. `CreateCompartment`, `CreateGroup`, `CreateDynamicGroup`, `CreatePolicy`, `CreateUser`: 404 | The function's resource principal, recorded with the parent tenancy as its tenant. The caller is an instance of the Resource Manager runner |

**Findings**

1. **A Resource Manager job runs with the permissions of the principal that created the job.** In Test A, the operations in the child tenancy were recorded as the user who created the job. In Test B, they were recorded as the function that created the job.
2. Whether the principal is a user or a resource principal, cross-tenancy policies allow non-IAM resources to be created in the other tenancy, but **not IAM resources**.

Not confirmed: which principal Resource Manager uses to read the configuration bucket. Reading object contents (`GetObject`) is not recorded in the Audit logs; it would need Object Storage service logs.

## Test C: Broad Test of Resource Types

Tests A and B show that IAM resources cannot be created. Test C checked **which other resource types can or cannot be used** across tenancies: about 50 resource types of many services, created in one stack by the same function as in Test B.

The resources were grouped, and each group was turned on by a stack variable:

| Group | Resources |
|---|---|
| A: general resources | VCN, subnet, internet gateway, NSG, DRG, reserved public IP, block volume, log group, custom log, notification topic, events rule, alarm, service connector, vault, key, secret, bastion, Functions application, container repository, DNS private view and zone |
| B: resources that take longer or cost a little | NAT gateway, route table, subnet, compute instance, Autonomous Database, OKE basic cluster (no node pool), load balancer, network load balancer, container instance, file system, mount target |
| C: tenancy-level resources and resources close to IAM | Tag namespace, tag, tag default, compartment quota, budget, Cloud Guard managed list, security recipe, security zone |
| D: reading IAM information | Data sources: availability domains, compartments, users, groups, dynamic groups, policies, tag namespaces, identity domains |
| E: IAM resources | Compartment, user, group, dynamic group, policy, network source, identity domain (free), group in the Default identity domain (identity domains API) |

Design points:

- Each resource depended only on what it needs, so that one failure did not keep independent resources from being created: Terraform goes on with independent resources after an error.
- Data sources are normally read during `plan`, and one failure stops the whole plan. Here, every data source depended on a `terraform_data` resource whose input is `timestamp()`, so they were read during `apply`, where a failure affects only the resources that depend on them.
- The test resources went into a compartment of the child tenancy that the child tenancy administrator created in advance (a compartment cannot be created across tenancies, and a security zone cannot be created for the root compartment). The quota and the budget were created in the root compartment.
- Every group E resource was harmless if created: the policy only let the existing Administrators group inspect compartments, the dynamic group and the network source were not used by any policy, and the group and the user had no members or credentials. The authentication policy was not tested, because it is a tenancy-wide setting that is updated, not created, and a destroy does not restore it.
- The identity domain group needed the URL of the Default identity domain, given by the child tenancy administrator: listing identity domains does not work across tenancies.
- Cloud Guard was enabled in the child tenancy for the Cloud Guard resources.

Groups A, C, and D ran in the first apply job (succeeded, about 3 minutes); group B was added to the same stack and ran in later apply jobs. Group E ran alone after the other groups were destroyed.

**Group A: all created**

VCN, subnet, internet gateway, NSG, DRG, reserved public IP, block volume, log group, custom log, notification topic, events rule, alarm, service connector, vault, key, secret, bastion, Functions application, container repository, DNS private view, DNS private zone.

**Group B**

| Resource | Result |
|---|---|
| NAT gateway, route table, subnet | Created |
| Load balancer (flexible, 10 Mbps), network load balancer | Created |
| Container instance | Created |
| OKE basic cluster | Created (about 7 minutes) |
| File system, mount target | Created |
| Autonomous Database | Created (paid configuration: 2 ECPUs, 20 GB). The Always Free configuration failed with `400-QuotaExceeded` (`adb-free-count`), because the child tenancy had no Always Free limits |
| **Compute instance** | **`404-NotAuthorizedOrNotFound` (LaunchInstance)**, with the Always Free shape and with a paid shape (`VM.Standard.E4.Flex`) |

The child tenancy administrator launched an instance with the same shape, subnet, and platform image without problems, so the failure happens only across tenancies. The calls before `LaunchInstance` (such as `ListImages` and reading the subnet) succeeded. The cause is not identified. One possible cause is the platform image, which is not a resource of the child tenancy. A paid shape failed in the same way as the Always Free shape, so the service limits of the child tenancy (it had no Always Free limits) are not the cause.

**Group C: all created**

| Resource | Service | Result |
|---|---|---|
| Tag namespace, tag, tag default | **Identity** | Created |
| Compartment quota (root compartment) | Limits | Created |
| Budget (root compartment) | Budgets | Created |
| Managed list, security recipe, security zone | Cloud Guard | Created |

**Group D: reading IAM information**

| Data source | API result in the child tenancy | Result in Terraform |
|---|---|---|
| Availability domains | 200 | Correct |
| Compartments | 200 | Correct |
| Tag namespaces | 200 | Correct |
| Users | **404** (ListUsers) | **Empty, without an error** |
| Groups | **404** (ListGroups) | **Empty, without an error** |
| Dynamic groups | **404** (ListDynamicGroups) | **Empty, without an error** |
| Policies | **404** (ListPolicies) | **Empty, without an error** |
| Identity domains | **404** (ListDomains) | **Empty, without an error** |

The API results are from the Audit logs of the child tenancy. The child tenancy has users, groups, policies, and an identity domain, but the data sources returned nothing and the job succeeded. The OCI Terraform provider treats the 404 of a list call as "no results": do not rely on these data sources across tenancies, and check the Audit logs of the target tenancy when a list is unexpectedly empty.

**Group E: none created**

| Resource | Result | API |
|---|---|---|
| Compartment | `404-NotAuthorizedOrNotFound` | `POST /20160918/compartments` (CreateCompartment) |
| User | `404-NotAuthorizedOrNotFound` | `POST /20160918/users` (CreateUser) |
| Group | `404-NotAuthorizedOrNotFound` | `POST /20160918/groups` (CreateGroup) |
| Dynamic group | `404-NotAuthorizedOrNotFound` | `POST /20160918/dynamicGroups` (CreateDynamicGroup) |
| Policy | `404-NotAuthorizedOrNotFound` | `POST /20160918/policies` (CreatePolicy) |
| Network source | `404-NotAuthorizedOrNotFound` | `POST /20160918/networkSources` (CreateNetworkSource) |
| Identity domain | `404-NotAuthorizedOrNotFound` | `POST /20160918/domains` (CreateDomain) |
| Group in the Default identity domain | **`401`** (`BadErrorResponse`, empty message) | `POST <identity domain URL>/admin/v1/Groups` (identity domains API) |

The results of Tests A and B are reproduced, and network sources and identity domains behave in the same way. The identity domains API rejects the request with `401` (not authenticated) instead of `404`: the identity domain does not accept a principal of another tenancy at all.

All operations in the child tenancy were recorded as the function's resource principal, as in Test B.

**Findings**

1. What cannot be used across tenancies is not "the Identity service" as a whole. **Compartments, users, groups, dynamic groups, policies, network sources, and identity domains cannot be created, and users, groups, dynamic groups, policies, and identity domains cannot even be listed.** The identity domains API rejects a principal of another tenancy with `401`. Tags, tag defaults, listing compartments, and availability domains, which are also Identity service APIs, work.
2. **Launching a compute instance fails across tenancies**, while other resources that run on compute (container instance, OKE cluster, load balancers) are created.
3. All other tested resource types, including tenancy-level ones (quota, budget) and Cloud Guard, can be created across tenancies.

Not tested: the authentication policy (a tenancy-wide setting), and resources of the identity domains API other than groups (users, applications, and so on), which are expected to fail with `401` like groups.

## Test D: Stack in the Child Tenancy

In Tests A to C, the stack is in the parent tenancy. Test D checked whether it makes a difference when the parent tenancy's function creates the stack **in a compartment of the child tenancy**, through the cross-tenancy policies, and runs the job there.

| Item | Result |
|---|---|
| Creating the stack in the child tenancy | Succeeded |
| Configuration source | The stack in the child tenancy read the configuration from the bucket in the **parent** tenancy (`OBJECT_STORAGE_CONFIG_SOURCE`) without problems |
| Apply job | **Failed** after about 70 seconds (`TERRAFORM_EXECUTION_ERROR`) |
| VCN, Object Storage bucket | Created |
| Compartment, group, dynamic group, policy, user | `404-NotAuthorizedOrNotFound`, the same as in Tests A and B |

**Audit logs of the child tenancy**

| Events | Principal |
|---|---|
| `CreateStack`, `CreateJob`: 200 | The function's resource principal, recorded with the parent tenancy as its tenant |
| `CreateVcn`, `CreateBucket`: 200. `CreateCompartment`, `CreateGroup`, `CreateDynamicGroup`, `CreatePolicy`, `CreateUser`: 404 | The same |

**Findings**

1. Where the stack is does not matter. The job runs with the permissions of the principal that created the job, and that principal is still a principal of the parent tenancy, so the IAM resources cannot be created.
2. A stack in another tenancy can use an Object Storage bucket in the parent tenancy as its configuration source.

# OCI Cross-Tenancy IAM Management with Workload Identity Federation

A Terraform reference implementation for managing IAM resources (users, groups, policies, and so on) in another OCI tenancy, a task that cross-tenancy policies alone cannot do.

> [!NOTE]
> This project is not affiliated with or endorsed by Oracle.

## Problem

In a multi-tenancy OCI setup, a principal in one tenancy (the **source tenancy**) can operate resources in another tenancy (the **target tenancy**) through cross-tenancy policies (`Define` / `Endorse` / `Admit` statements).

However, **IAM resources cannot be created through cross-tenancy policies** (tested on 2026-12-27 and 2026-12-28; OCI may change this behavior). Creating compartments, groups, dynamic groups, policies, or users in the target tenancy from the source tenancy fails, while other resources such as VCNs and buckets are created without problems.

In the test, with the broadest cross-tenancy policies (`Endorse any-user to manage all-resources` and `Admit any-user ... to manage all-resources in tenancy`), one Terraform apply run by Resource Manager in the source tenancy gave:

| Resource in the target tenancy | Result |
|---|---|
| VCN | Created |
| Object Storage bucket | Created |
| Compartment | `404-NotAuthorizedOrNotFound` |
| Group | `404-NotAuthorizedOrNotFound` |
| Dynamic group | `404-NotAuthorizedOrNotFound` |
| Policy | `404-NotAuthorizedOrNotFound` |
| User | `404-NotAuthorizedOrNotFound` |

The error is misleading: it suggests that a policy is missing, but no policy can grant this permission across tenancies (see [the error message](docs/cross-tenancy-policy-limitation.md#test-a-jobs-run-by-a-user)).

The result is the same whether the job is run by a user or by a function with its resource principal, and whether the stack is in the source or the target tenancy: Resource Manager runs the job with the permissions of the principal that created it, and that principal cannot create IAM resources in the other tenancy.

See [docs/cross-tenancy-policy-limitation.md](docs/cross-tenancy-policy-limitation.md) for the policies, the tests, and the boundary between what works across tenancies and what does not (about 50 resource types).

## Solution

### Overview

Instead of relying on cross-tenancy policies, this implementation uses **Workload Identity Federation** in OCI Identity Domains. A function in the source tenancy gets a JWT from a dedicated identity domain, exchanges it at a dedicated identity domain of the target tenancy for a token of the target tenancy, and runs Resource Manager jobs in the target tenancy with that token (steps 1 to 8 in the diagram):

![Architecture: the function of the source tenancy exchanges a JWT for an RPST of the target tenancy and creates IAM resources through Resource Manager](docs/images/architecture.png)

### How It Works

1. A workload on the source side obtains a token (JWT) from a trusted identity provider.
2. The token is exchanged at the target tenancy's Identity Domain for a **Resource Principal Session Token (RPST)**: an ephemeral principal of the target tenancy, created at the exchange, with no standing user.
3. The workload calls the target tenancy with that token, and manages IAM resources **as a principal of the target tenancy**, with permissions granted by ordinary (non-cross-tenancy) IAM policies.

In the test, the Resource Manager jobs created a compartment, a group, and a policy in the target tenancy, which all fail through cross-tenancy policies: see the [results](stacks/03-cross-tenancy-iam-resources/#results).

See [docs/architecture.md](docs/architecture.md) for the components and the token flow in detail.

## Repository Structure

```
.
├── docs/                 # Architecture, cross-tenancy policy limitation, troubleshooting
└── stacks/               # Root modules, applied in numbered order
    ├── 01-source-tenancy-setup/
    ├── 02-target-tenancy-bootstrap/
    └── 03-cross-tenancy-iam-resources/
```

| Stack | Applied in | Applied by | Purpose |
|---|---|---|---|
| [01-source-tenancy-setup](stacks/01-source-tenancy-setup/) | Source tenancy | Source tenancy administrator | Create an identity domain that issues the JWT, and the function (the workload) with its vault, buckets, network, and policies |
| [02-target-tenancy-bootstrap](stacks/02-target-tenancy-bootstrap/) | Target tenancy | Target tenancy administrator | Create an identity domain with the trust that issues the RPST, the policy of the ephemeral principal, and the secret with the settings of the token exchange for the function |
| [03-cross-tenancy-iam-resources](stacks/03-cross-tenancy-iam-resources/) | Target tenancy (Resource Manager) | The function of stack 01, as an ephemeral principal of the target tenancy | Manage IAM resources in the target tenancy |

## Prerequisites

- Two OCI tenancies (source and target), with administrator access to each for the bootstrap steps
- Terraform `>= 1.5.0`
- OCI Terraform provider `>= 10.1.0`
- An OCI CLI configuration with a profile for each tenancy (used by Terraform for stacks 01 and 02), and the OCI CLI for invoking the function
- Python 3 and pip (for building the code archive of the function, `build.sh`; no Docker is needed)

## Usage

Apply the stacks in this order. Each stack README has the commands, the variables, and the outputs.

1. [Stack 01](stacks/01-source-tenancy-setup/#usage) in the source tenancy: the identity domain, the applications, and the function.
2. [Stack 02](stacks/02-target-tenancy-bootstrap/#usage) in the target tenancy, with the outputs of stack 01: the function can now exchange tokens. Check it with `whoami` ([verification](stacks/02-target-tenancy-bootstrap/#verification)).
3. [Stack 03](stacks/03-cross-tenancy-iam-resources/#usage): the function creates a Resource Manager stack in the target tenancy and runs its jobs as an ephemeral principal of the target tenancy.

To clean up, run a destroy job for the stack of 03 and delete it ([clean up](stacks/03-cross-tenancy-iam-resources/#clean-up)), then destroy stack 02 and stack 01.

## Security Considerations

This implementation lets a workload outside the target tenancy act as an ephemeral principal of the target tenancy. Before using it:

- **Least privilege**: the policy of the ephemeral principal (stack 02) grants `manage all-resources in tenancy` for the verification. Narrow it down to what stack 03 manages: the Resource Manager jobs run with the same permissions.
- **Token lifetime**: keep the lifetime of the RPST short; the function exchanges a new token on every invocation. See [the two tokens](docs/architecture.md#the-two-tokens).
- **Auditing**: the operations appear in the audit logs of the target tenancy as an ephemeral principal of the target tenancy, not as the source workload. See [audit logs](docs/architecture.md#audit-logs-of-the-target-tenancy).
- **Revocation**: deactivating the identity propagation trust or the token exchange application, or deleting the policy of the ephemeral principal, stops new operations.
- **Secrets**: the client secrets are stored in the Terraform state: keep the state files private.

## Tested Environment

The behavior described in this repository was observed in this environment between 2026-12-27 and 2026-12-29. OCI may change it with later updates: if you find a difference, please open an issue.

| Component | Version |
|---|---|
| Terraform | 1.15.7 (local, stacks 01 and 02), 1.5.x (Resource Manager, stack 03) |
| OCI Terraform provider | 10.1.0 |
| OCI CLI | 3.89.0 |
| Functions runtime | `python312.ol9`, `GENERIC_X86`, with the OCI Python SDK 2.195.1 bundled |
| Region | ap-tokyo-1 (source and target tenancies in one organization) |
| Dates | 2026-12-27 to 2026-12-29 |

## References

- [Cross-Tenancy Access Policies](https://docs.oracle.com/iaas/Content/Identity/policieshow/iam-cross-domain.htm) (OCI Documentation)
- [Token Exchange Grant Type: Exchanging a JSON Web Token for a UPST](https://docs.oracle.com/iaas/Content/Identity/api-getstarted/json_web_token_exchange.htm) (OCI Documentation): the identity propagation trust
- [Zero-footprint access for external workloads and AI agents without standing users or standing credentials](https://blogs.oracle.com/cloud-infrastructure/wif-with-ephemeral-rpst) (Oracle Cloud Infrastructure Blog): the exchange for an ephemeral RPST
- [OCI Workload Identity Federation using ephemeral RPST](https://www.ateam-oracle.com/oci-workload-identity-federation-using-ephemeral-rpst) (Oracle A-Team)
- [Resource Manager](https://docs.oracle.com/iaas/Content/ResourceManager/home.htm) (OCI Documentation)

## License

This project is licensed under the [Apache License 2.0](LICENSE).

This code is provided "as is", without warranty of any kind. You are responsible for reviewing the IAM permissions it creates before applying it to your environment.

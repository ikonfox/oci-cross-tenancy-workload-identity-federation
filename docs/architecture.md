# Architecture

## Overview

A function in the source tenancy obtains a JWT from an identity domain of the source tenancy, exchanges it at an identity domain of the target tenancy for a Resource Principal Session Token (RPST), and creates Resource Manager stacks and jobs in the target tenancy with that token. The jobs create the IAM resources of stack 03.

![Architecture: the function of the source tenancy exchanges a JWT for an RPST of the target tenancy and creates IAM resources through Resource Manager](images/architecture.png)

Only one pair of cross-tenancy policies exists: the function finds and reads one vault secret of the target tenancy, with the settings of the token exchange. No cross-tenancy policy is used for the IAM resources (see [Why not cross-tenancy policies](#why-not-cross-tenancy-policies)).

## Components

Each stack README lists its resources and their settings.

| Tenancy | Component | Role |
|---|---|---|
| Source ([stack 01](../stacks/01-source-tenancy-setup/)) | Identity domain `wif-source` | Issues the JWT of the workload and publishes its public signing keys |
| | Function `wif-orm-runner` | The workload: exchanges the token and calls Resource Manager of the target tenancy |
| | Vault, bucket | The client secret of the workload application, and the configuration of stack 03 |
| | Dynamic group and policies | Permissions of the function, including the `Endorse` statements for the secret in the target tenancy |
| Target ([stack 02](../stacks/02-target-tenancy-bootstrap/)) | Identity domain `wif-target` | Validates the JWT (identity propagation trust) and issues the RPST |
| | Ephemeral principal | The principal of the RPST (`identityfederateddomainapp`), created at each exchange and not stored in IAM |
| | Policy `wif-workload` | Permissions of the ephemeral principal |
| | Vault, secret `wif-target-config` | The settings of the token exchange (including the client secret of the token exchange application), found by name and read by the function across tenancies (`Admit`). Stack 01 therefore needs no output of stack 02 |
| Target ([stack 03](../stacks/03-cross-tenancy-iam-resources/)) | Resource Manager stack | Plain Terraform for the IAM resources, applied by jobs that run as the ephemeral principal |

## Token Flow

The numbers are the steps of the [diagram](#overview).

```mermaid
sequenceDiagram
    participant F as Function (source tenancy)
    participant SV as Vaults (source and target tenancies)
    participant SD as wif-source domain
    participant TD as wif-target domain
    participant B as Bucket wif-iam-config
    participant RM as Resource Manager (target tenancy)

    F->>SV: 1. Read the client secret and the settings of the token exchange (resource principal)
    F->>SD: 2. Client credentials
    SD-->>F: 2. JWT
    F->>TD: 3. Token exchange (JWT, public key of a new key pair)
    TD->>SD: 4. Get the public signing keys (no authentication)
    TD-->>F: 5. RPST of an ephemeral principal of the target tenancy
    F->>B: 6. Read the configuration of stack 03
    F->>RM: 7. Create the stack and the jobs (requests signed with the RPST)
    RM->>RM: 8. The jobs create the IAM resources as the ephemeral principal
```

1. With its resource principal, the function reads the client secret of the workload application from the vault of the source tenancy, and finds the secret `wif-target-config` by its name in the root compartment of the target tenancy and reads the settings of the token exchange from it (cross-tenancy).
2. The function requests a token from `wif-source` with OAuth client credentials, and gets a JWT whose subject is the client ID of the workload application.
3. The function sends the JWT and the public key of a key pair generated for this exchange to the token exchange endpoint of `wif-target`, authenticated as the token exchange application. The request names the resource type of the trust (`res_type`).
4. `wif-target` gets the public signing keys of `wif-source` without authentication and validates the signature and the issuer of the JWT.
5. `wif-target` returns an RPST for an ephemeral principal of the target tenancy.
6. The function reads the configuration of stack 03 from the bucket.
7. The function signs its requests with the RPST and the private key, and creates a Resource Manager stack (the configuration as a zip file) and its jobs in the target tenancy.
8. A job runs with the permissions of its creator, the ephemeral principal, and creates the IAM resources within the policy `wif-workload`.

The function exchanges a new token on every invocation.

### The two tokens

| | JWT | RPST |
|---|---|---|
| Issued by | `wif-source` | `wif-target` |
| Subject | The workload application (its client ID) | An ephemeral principal (`identityfederateddomainapp`) |
| Tenancy | — | The target tenancy |
| Lifetime | 300 seconds | 20 minutes by default (`rpst_exp`, in minutes, at most 720) |

The values are as measured on 2026-12-29 and may change with later updates of OCI. The claims of both tokens are in the [results of stack 02](../stacks/02-target-tenancy-bootstrap/#results).

### Audit logs of the target tenancy

As observed on 2026-12-29:

| Operation | Principal |
|---|---|
| Resource Manager requests of the function, IAM requests of the jobs | An `identityfederateddomainapp` of the target tenancy |
| Finding and reading the settings of the token exchange (`ListSecrets`, `GetSecretBundle`) | The resource principal of the function, from the source tenancy |

## Why Not Cross-Tenancy Policies

Cross-tenancy policies (`Define`, `Endorse`, `Admit`) let a principal of the source tenancy manage most resources of the target tenancy, but not IAM resources: creating compartments, groups, dynamic groups, policies, or users fails even with the broadest policies. See [the cross-tenancy policy limitation](cross-tenancy-policy-limitation.md) for the tests.

With Workload Identity Federation, the requests to the target tenancy come from a principal of the target tenancy itself, so its ordinary policies apply. Cross-tenancy policies are still used for finding and reading one vault secret, which they support: this keeps the settings and the client secret of the token exchange in the tenancy that owns them.

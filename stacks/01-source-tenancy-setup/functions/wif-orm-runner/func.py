"""Manages Resource Manager stacks in the target tenancy as an ephemeral principal of the target tenancy.

On every invocation, the function
  1. reads with its resource principal the client secret of the workload application from the vault of
     the source tenancy, and the settings of the token exchange (including the client secret of the
     token exchange application) from a secret of the target tenancy, found by its name in the root
     compartment (cross-tenancy policy),
  2. gets a JWT for the workload from the source identity domain (OAuth client credentials),
  3. exchanges the JWT at the target identity domain for a Resource Principal Session Token (RPST),
     bound to a new RSA key pair. The RPST represents an ephemeral principal of the target tenancy
     (type identityfederateddomainapp): no user of the target tenancy is involved,
  4. calls Resource Manager of the target tenancy with the RPST.
Resource Manager runs the jobs with the permissions of the principal that created them: the ephemeral principal.

Request body (JSON), one of:
  {"action": "whoami"}                       exchange the token and return its claims (creates nothing)
  {"action": "create_stack", "name_prefix": "wif-test", "display_name": "..."}
  {"action": "create_job", "stack_id": "ocid1.ormstack...", "operation": "PLAN" | "APPLY" | "DESTROY"}
  {"action": "get_job", "job_id": "ocid1.ormjob...", "include_logs": false}
  {"action": "delete_stack", "stack_id": "ocid1.ormstack..."}

The Terraform configuration of the stacks (stack 03) is stored in a bucket of the source tenancy. The
function reads it with its resource principal and uploads it to the stack as a zip file.
"""

import base64
import importlib
import io
import json
import logging
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

logger = logging.getLogger(__name__)
_source_signer = None


def oci_module():
    return importlib.import_module("oci")


def env(name):
    value = os.environ.get(name, "")
    if not value:
        raise ValueError(f"Function configuration {name} is not set")
    return value


def source_signer():
    """Resource principal of the function, for the vault and the configuration bucket."""
    global _source_signer
    if _source_signer is None:
        _source_signer = oci_module().auth.signers.get_resource_principals_signer()
    return _source_signer


def read_secret(secret_ocid, region=None):
    oci = oci_module()
    config = {"region": region} if region else {}
    client = oci.secrets.SecretsClient(config=config, signer=source_signer())
    bundle = client.get_secret_bundle(secret_ocid).data
    return base64.b64decode(bundle.secret_bundle_content.content).decode("utf-8")


def target_config():
    """Settings of the token exchange, from the secret in the root compartment of the target tenancy (stack 02).

    The secret is found by its name, so that this function needs no output of stack 02.
    """
    oci = oci_module()
    region, name = env("TARGET_REGION"), env("TARGET_CONFIG_SECRET")
    vaults = oci.vault.VaultsClient(config={"region": region}, signer=source_signer())
    secrets = vaults.list_secrets(env("TARGET_TENANCY_OCID"), name=name, lifecycle_state="ACTIVE").data
    if not secrets:
        raise ValueError(f"Secret {name} not found in the root compartment of the target tenancy (apply stack 02)")
    return json.loads(read_secret(secrets[0].id, region))


class TokenError(Exception):
    pass


def post_token(url, client_id, client_secret, form):
    """POST to an identity domain token endpoint. The response contains tokens: never log it."""
    basic = base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
    request = urllib.request.Request(
        f"{url}/oauth2/v1/token",
        data=urllib.parse.urlencode(form).encode(),
        headers={"Authorization": f"Basic {basic}", "Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.loads(response.read())
    except urllib.error.HTTPError as error:
        try:
            detail = json.loads(error.read())
            detail = {k: detail.get(k) for k in ("error", "error_description")}
        except Exception:  # noqa: BLE001 - keep only the status
            detail = {}
        raise TokenError(f"{url}: HTTP {error.code} {detail}") from None


def jwt_claims(token):
    payload = token.split(".")[1]
    payload += "=" * (-len(payload) % 4)
    return json.loads(base64.urlsafe_b64decode(payload))


def exchange_token():
    """Returns (RPST, private key, claims of the JWT, settings of the target tenancy)."""
    jwt = post_token(
        env("SOURCE_DOMAIN_URL"),
        env("SOURCE_CLIENT_ID"),
        read_secret(env("SOURCE_SECRET_OCID")),
        {"grant_type": "client_credentials", "scope": env("SOURCE_SCOPE")},
    )["access_token"]

    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa

    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    public_key = base64.b64encode(
        private_key.public_key().public_bytes(
            serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo
        )
    ).decode()

    target = target_config()
    rpst = post_token(
        target["domain_url"],
        target["exchange_client_id"],
        target["exchange_client_secret"],
        {
            "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
            "requested_token_type": "urn:oci:token-type:oci-rpst",
            "subject_token": jwt,
            "subject_token_type": "jwt",
            "public_key": public_key,
            # Must match impersonating_resource of the trust.
            "res_type": target["resource_type"],
        },
    )["token"]
    return rpst, private_key, jwt_claims(jwt), target


def target_client():
    """Resource Manager client of the target tenancy, authenticated with the RPST."""
    oci = oci_module()
    rpst, private_key, _, target = exchange_token()
    signer = oci.auth.signers.SecurityTokenSigner(rpst, private_key)
    client = oci.resource_manager.ResourceManagerClient(config={"region": env("TARGET_REGION")}, signer=signer)
    return client, target


def whoami(_body):
    rpst, _, jwt, _ = exchange_token()
    claims = jwt_claims(rpst)
    keys = ("iss", "sub", "tenant", "ptype", "res_type", "resource_sub_type", "var_name", "var_ext_iss", "var_ext_aud", "exp")
    return {
        "jwt": {k: jwt.get(k) for k in ("iss", "sub", "aud", "scope", "exp")},
        "rpst": {k: claims.get(k) for k in keys},
        "rpst_lifetime_seconds": claims.get("exp", 0) - int(time.time()),
    }


def config_zip_base64():
    """Reads the Terraform configuration of stack 03 from the bucket, as a base64-encoded zip file."""
    oci = oci_module()
    storage = oci.object_storage.ObjectStorageClient(config={}, signer=source_signer())
    namespace, bucket = env("CONFIG_BUCKET_NAMESPACE"), env("CONFIG_BUCKET_NAME")
    names = sorted(
        o.name for o in oci.pagination.list_call_get_all_results(storage.list_objects, namespace, bucket).data.objects
    )
    if not names:
        raise ValueError(f"Bucket {bucket} has no objects")
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
        for name in names:
            archive.writestr(name, storage.get_object(namespace, bucket, name).data.content)
    return base64.b64encode(buffer.getvalue()).decode("ascii"), names


def create_stack(body):
    oci = oci_module()
    models = oci.resource_manager.models
    zip_base64, files = config_zip_base64()
    name_prefix = body.get("name_prefix", "wif-test")
    client, target = target_client()
    details = models.CreateStackDetails(
        compartment_id=target["stack_compartment_ocid"],
        display_name=body.get("display_name", f"{name_prefix}-iam-resources"),
        description="Created by the workload of the source tenancy (Workload Identity Federation).",
        config_source=models.CreateZipUploadConfigSourceDetails(zip_file_base64_encoded=zip_base64),
        variables={
            "region": env("TARGET_REGION"),
            "tenancy_ocid": env("TARGET_TENANCY_OCID"),
            "name_prefix": name_prefix,
        },
        terraform_version=env("TERRAFORM_VERSION"),
    )
    stack = client.create_stack(details).data
    return {
        "stack_id": stack.id,
        "display_name": stack.display_name,
        "lifecycle_state": stack.lifecycle_state,
        "variables": stack.variables,
        "files": files,
    }


def create_job(body):
    stack_id = body.get("stack_id")
    if not stack_id:
        raise ValueError("stack_id is required")
    operation = str(body.get("operation", "")).upper()
    models = oci_module().resource_manager.models
    if operation == "PLAN":
        operation_details = models.CreatePlanJobOperationDetails()
    elif operation == "APPLY":
        operation_details = models.CreateApplyJobOperationDetails(execution_plan_strategy="AUTO_APPROVED")
    elif operation == "DESTROY":
        operation_details = models.CreateDestroyJobOperationDetails(execution_plan_strategy="AUTO_APPROVED")
    else:
        raise ValueError("operation must be one of PLAN, APPLY, DESTROY")
    client, _ = target_client()
    job = client.create_job(
        models.CreateJobDetails(stack_id=stack_id, operation=operation, job_operation_details=operation_details)
    ).data
    return {"job_id": job.id, "operation": job.operation, "lifecycle_state": job.lifecycle_state}


def get_job(body):
    job_id = body.get("job_id")
    if not job_id:
        raise ValueError("job_id is required")
    client, _ = target_client()
    job = client.get_job(job_id).data
    result = {
        "job_id": job.id,
        "stack_id": job.stack_id,
        "operation": job.operation,
        "lifecycle_state": job.lifecycle_state,
        "time_created": job.time_created,
        "time_finished": job.time_finished,
        "failure_details": (
            {"code": job.failure_details.code, "message": job.failure_details.message}
            if job.failure_details
            else None
        ),
    }
    if str(body.get("include_logs", "")).lower() == "true" or job.lifecycle_state == "FAILED":
        logs = client.get_job_logs(job_id, level_greater_than_or_equal_to="ERROR", limit=200).data
        result["error_logs"] = [entry.message for entry in logs]
    return result


def delete_stack(body):
    stack_id = body.get("stack_id")
    if not stack_id:
        raise ValueError("stack_id is required")
    client, _ = target_client()
    client.delete_stack(stack_id)
    return {"stack_id": stack_id, "deleted": True}


ACTIONS = {
    "whoami": whoami,
    "create_stack": create_stack,
    "create_job": create_job,
    "get_job": get_job,
    "delete_stack": delete_stack,
}


def handler(ctx, data: io.BytesIO = None):
    try:
        raw = data.getvalue() if hasattr(data, "getvalue") else (data or b"")
        body = json.loads(raw) if raw else {}
        action = body.get("action")
        if action not in ACTIONS:
            raise ValueError(f"action must be one of {sorted(ACTIONS)}")
        result = {"ok": True, "action": action, "result": ACTIONS[action](body)}
    except Exception as error:  # noqa: BLE001 - always return a JSON response
        oci = sys.modules.get("oci")
        if oci is not None and isinstance(error, oci.exceptions.ServiceError):
            logger.error("OCI API error: %s %s %s", error.status, error.code, error.operation_name)
            detail = {
                "status": error.status,
                "code": error.code,
                "message": error.message,
                "operation_name": getattr(error, "operation_name", None),
                "opc_request_id": error.request_id,
            }
        else:
            logger.error("Function error: %s", type(error).__name__)
            detail = {"type": type(error).__name__, "message": str(error)}
        result = {"ok": False, "error": detail}

    body = json.dumps(result, default=str)
    if ctx is None:
        return body
    from fdk import response

    return response.Response(ctx, response_data=body, headers={"Content-Type": "application/json"})

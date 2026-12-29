# The wif-orm-runner function: exchanges its JWT for an RPST of the target tenancy (an ephemeral
# principal), and creates Resource Manager stacks and jobs in the target tenancy with that RPST.
# Deployed as a code archive (no container image):
#   function/func.py
#   python/            dependencies (oci), built by functions/wif-orm-runner/build.sh

data "archive_file" "wif_orm_runner" {
  type        = "zip"
  source_dir  = "${path.module}/.build/wif-orm-runner"
  output_path = "${path.module}/.build/wif-orm-runner.zip"
}

locals {
  # The object name changes with the archive content, so that the function is updated to the new archive.
  archive_object = "wif-orm-runner-${substr(data.archive_file.wif_orm_runner.output_sha256, 0, 12)}.zip"
}

resource "oci_objectstorage_bucket" "function_archive" {
  compartment_id = local.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.this.namespace
  name           = "${var.name_prefix}-function-archive"
  access_type    = "NoPublicAccess"
  versioning     = "Disabled"
}

# Keyed by the object name: a new archive is uploaded as a new object, and the old one is deleted after
# the function refers to the new one.
resource "oci_objectstorage_object" "function_archive" {
  for_each = toset([local.archive_object])

  namespace    = data.oci_objectstorage_namespace.this.namespace
  bucket       = oci_objectstorage_bucket.function_archive.name
  object       = each.value
  source       = data.archive_file.wif_orm_runner.output_path
  content_type = "application/zip"

  lifecycle {
    # archive_file rewrites the zip on every plan; content changes are tracked by the object name.
    ignore_changes        = [source]
    create_before_destroy = true
  }
}

resource "oci_functions_application" "this" {
  compartment_id = local.compartment_ocid
  display_name   = "${var.name_prefix}-app"
  subnet_ids     = [oci_core_subnet.functions.id]
  shape          = var.function_shape
}

resource "oci_functions_function" "wif_orm_runner" {
  application_id     = oci_functions_application.this.id
  display_name       = "wif-orm-runner"
  memory_in_mbs      = var.function_memory_in_mbs
  timeout_in_seconds = 120

  source_details {
    source_type = "ARCHIVE"
    handler     = "func.handler"

    archive_source_details {
      archive_source_type = "OBJECT_STORAGE_ARCHIVE"
      namespace           = data.oci_objectstorage_namespace.this.namespace
      bucket              = oci_objectstorage_bucket.function_archive.name
      object              = oci_objectstorage_object.function_archive[local.archive_object].object
    }

    runtime_config {
      runtime_config_type    = "FUNCTION_UPDATE"
      functions_runtime_name = var.functions_runtime_name
    }
  }

  # No secrets here: the client secrets are read from the vaults of the source and target tenancies.
  # The settings of the token exchange are read from the secret of the target tenancy (stack 02).
  config = {
    SOURCE_DOMAIN_URL       = local.domain_url
    SOURCE_CLIENT_ID        = oci_identity_domains_app.workload.name
    SOURCE_SCOPE            = "${local.audience}${local.scope}"
    SOURCE_SECRET_OCID      = oci_vault_secret.workload_client_secret.id
    TARGET_TENANCY_OCID     = var.target_tenancy_ocid
    TARGET_REGION           = var.target_region
    TARGET_CONFIG_SECRET    = var.target_config_secret_name
    TERRAFORM_VERSION       = var.orm_terraform_version
    CONFIG_BUCKET_NAMESPACE = data.oci_objectstorage_namespace.this.namespace
    CONFIG_BUCKET_NAME      = oci_objectstorage_bucket.iam_config.name
  }

  depends_on = [
    oci_objectstorage_object.iam_config,
    oci_identity_policy.function_archive,
  ]
}

resource "oci_logging_log_group" "functions" {
  compartment_id = local.compartment_ocid
  display_name   = "${var.name_prefix}-functions-logs"
}

resource "oci_logging_log" "functions_invoke" {
  display_name = "${var.name_prefix}-functions-invoke"
  log_group_id = oci_logging_log_group.functions.id
  log_type     = "SERVICE"

  configuration {
    source {
      category    = "invoke"
      resource    = oci_functions_application.this.id
      service     = "functions"
      source_type = "OCISERVICE"
    }
  }
}

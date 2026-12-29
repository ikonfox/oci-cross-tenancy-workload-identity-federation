# Private subnet for the function.
# - Service gateway: OCI APIs (Object Storage, Vault, Resource Manager) through the Oracle Services Network
# - NAT gateway: other outbound traffic (identity domain endpoints for the token exchange)

resource "oci_core_vcn" "functions" {
  compartment_id = local.compartment_ocid
  cidr_blocks    = [var.vcn_cidr]
  display_name   = "${var.name_prefix}-functions-vcn"
  dns_label      = "fnvcn"
}

data "oci_core_services" "all" {
  filter {
    name   = "name"
    values = ["All .* Services In Oracle Services Network"]
    regex  = true
  }
}

resource "oci_core_service_gateway" "functions" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.functions.id
  display_name   = "${var.name_prefix}-functions-sgw"

  services {
    service_id = data.oci_core_services.all.services[0].id
  }
}

resource "oci_core_nat_gateway" "functions" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.functions.id
  display_name   = "${var.name_prefix}-functions-natgw"
}

resource "oci_core_route_table" "functions" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.functions.id
  display_name   = "${var.name_prefix}-functions-rt"

  route_rules {
    destination       = data.oci_core_services.all.services[0].cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.functions.id
  }

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.functions.id
  }
}

resource "oci_core_security_list" "functions" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.functions.id
  display_name   = "${var.name_prefix}-functions-sl"

  # Outbound only. The function is invoked through the Functions service, not through the subnet.
  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }
}

resource "oci_core_subnet" "functions" {
  compartment_id             = local.compartment_ocid
  vcn_id                     = oci_core_vcn.functions.id
  cidr_block                 = cidrsubnet(var.vcn_cidr, 8, 1)
  display_name               = "${var.name_prefix}-functions-subnet"
  dns_label                  = "fnsubnet"
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.functions.id
  security_list_ids          = [oci_core_security_list.functions.id]
}

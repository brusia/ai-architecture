resource "yandex_vpc_network" "this" {
  name   = var.network_name
  labels = local.common_labels
}

# Ноды без публичных адресов: исходящий трафик (образы, веса) идёт через NAT-шлюз.
resource "yandex_vpc_gateway" "nat" {
  name   = "${var.network_name}-nat"
  labels = local.common_labels
  shared_egress_gateway {}
}

resource "yandex_vpc_route_table" "egress" {
  name       = "${var.network_name}-egress"
  network_id = yandex_vpc_network.this.id
  labels     = local.common_labels

  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id         = yandex_vpc_gateway.nat.id
  }
}

resource "yandex_vpc_subnet" "this" {
  for_each       = local.subnet_cidrs
  name           = "${var.network_name}-${each.key}"
  zone           = each.key
  network_id     = yandex_vpc_network.this.id
  v4_cidr_blocks = [each.value]
  route_table_id = yandex_vpc_route_table.egress.id
  labels         = local.common_labels
}

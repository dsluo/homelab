locals {
  # Storage (41) is never tagged on the uplink or towards sw-access-poe, so it is not routed.
  vlans = {
    "10" = { name = "trusted", tagged = [local.ap, local.uplink, local.access], untagged = [] }
    "20" = { name = "management", tagged = ["bridge", local.uplink, local.access], untagged = [local.ap] }
    "30" = { name = "iot", tagged = [local.ap, local.uplink, local.access], untagged = [] }
    "31" = { name = "cameras", tagged = [local.ap, local.uplink, local.access], untagged = [] }
    "40" = { name = "servers", tagged = concat(local.nas, [local.uplink, local.access]), untagged = [] }
    "41" = { name = "storage", tagged = concat(local.nas, local.nodes, local.spare_nodes), untagged = [] }
    "42" = { name = "kubernetes", tagged = concat(local.nodes, local.spare_nodes, [local.uplink]), untagged = [] }
  }
}

resource "routeros_interface_bridge_vlan" "vlan" {
  for_each = local.vlans

  bridge   = routeros_interface_bridge.bridge.name
  vlan_ids = [each.key]
  comment  = each.value.name
  tagged   = each.value.tagged
  untagged = each.value.untagged
}

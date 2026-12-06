locals {
  vlans = {
    "10" = { name = "trusted", tagged = concat([local.uplink], local.aps), untagged = local.drops }
    "20" = { name = "management", tagged = ["bridge", local.uplink], untagged = concat(local.aps, local.mgmt) }
    "30" = { name = "iot", tagged = concat([local.uplink], local.aps), untagged = local.iot }
    "31" = { name = "cameras", tagged = concat([local.uplink], local.aps), untagged = local.cameras }
    "40" = { name = "servers", tagged = [local.uplink], untagged = [] }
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

locals {
  uplink      = "sfp-sfpplus23" # to UDM Pro port 11
  access      = "sfp-sfpplus24" # to sw-access-poe sfp-sfpplus1
  nas         = ["sfp-sfpplus1", "sfp-sfpplus2"]
  nodes       = [for n in range(3, 7) : "sfp-sfpplus${n}"]  # talos0 on 3-4, talos1 on 5-6
  spare_nodes = [for n in range(7, 11) : "sfp-sfpplus${n}"] # reserved for nodes, disabled until used
  ap          = "sfp-sfpplus11"                             # U7 Pro XG
  unused = concat(
    ["ether1"],
    [for n in range(12, 23) : "sfp-sfpplus${n}"],
    flatten([for q in [1, 2] : [for lane in range(1, 5) : "qsfpplus${q}-${lane}"]]),
  )

  tagged_only = concat(local.nas, local.nodes, local.spare_nodes, [local.uplink, local.access])

  ports = merge(
    { for p in local.tagged_only : p => { pvid = 1, frame_types = "admit-only-vlan-tagged" } },
    { (local.ap) = { pvid = 20, frame_types = "admit-all" } },
    { for p in local.unused : p => { pvid = 1, frame_types = "admit-all" } },
  )

  disabled = concat(local.spare_nodes, local.unused)
}

resource "routeros_interface_bridge" "bridge" {
  name           = "bridge"
  comment        = "defconf"
  vlan_filtering = true
  priority       = "0x1000" # spanning tree root

  lifecycle {
    # the factory bridge keeps the MAC it was created with
    ignore_changes = [admin_mac, auto_mac]
  }
}

resource "routeros_interface_bridge_port" "port" {
  for_each = local.ports

  bridge      = routeros_interface_bridge.bridge.name
  interface   = each.key
  comment     = "defconf"
  pvid        = each.value.pvid
  frame_types = each.value.frame_types
}

resource "routeros_interface_ethernet" "disabled" {
  for_each = toset(local.disabled)

  factory_name = each.key
  name         = each.key
  disabled     = true
}

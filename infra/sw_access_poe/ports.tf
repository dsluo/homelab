locals {
  uplink  = "sfp-sfpplus1" # to sw-core sfp-sfpplus24
  aps     = [for n in range(1, 5) : "ether${n}"]
  cameras = [for n in range(5, 13) : "ether${n}"]
  iot     = [for n in range(13, 17) : "ether${n}"]
  drops   = [for n in range(17, 21) : "ether${n}"]
  mgmt    = [for n in range(21, 25) : "ether${n}"] # PDUs
  unused  = [for n in range(2, 5) : "sfp-sfpplus${n}"]

  # untagged VLAN of each access port
  access = merge(
    { for p in local.cameras : p => 31 },
    { for p in local.iot : p => 30 },
    { for p in local.drops : p => 10 },
    { for p in local.mgmt : p => 20 },
  )

  ports = merge(
    { for p in local.aps : p => { pvid = 20, frame_types = "admit-all", edge = "auto", bpdu_guard = false } },
    { for p, vlan in local.access : p => { pvid = vlan, frame_types = "admit-only-untagged-and-priority-tagged", edge = "yes", bpdu_guard = true } },
    { (local.uplink) = { pvid = 1, frame_types = "admit-only-vlan-tagged", edge = "auto", bpdu_guard = false } },
    { for p in local.unused : p => { pvid = 1, frame_types = "admit-all", edge = "auto", bpdu_guard = false } },
  )

  poe_off = concat(local.drops, local.mgmt)
}

resource "routeros_interface_bridge" "bridge" {
  name           = "bridge"
  comment        = "defconf"
  vlan_filtering = true
  priority       = "0x2000" # second to sw-core, the spanning tree root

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
  edge        = each.value.edge
  bpdu_guard  = each.value.bpdu_guard
}

resource "routeros_interface_ethernet" "port" {
  for_each = toset(concat(local.unused, local.poe_off))

  factory_name = each.key
  name         = each.key
  disabled     = contains(local.unused, each.key)
  poe_out      = contains(local.poe_off, each.key) ? "off" : null
}

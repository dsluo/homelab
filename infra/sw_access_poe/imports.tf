# Everything here was configured directly on the switch first (network redesign,
# phase 3) and imported afterwards. Safe to delete once applied.
import {
  to = routeros_interface_bridge.bridge
  id = "name=bridge"
}

import {
  for_each = local.ports
  to       = routeros_interface_bridge_port.port[each.key]
  id       = "interface=${each.key}"
}

import {
  for_each = toset(concat(local.unused, local.poe_off))
  to       = routeros_interface_ethernet.port[each.key]
  id       = "name=${each.key}"
}

import {
  for_each = local.vlans
  to       = routeros_interface_bridge_vlan.vlan[each.key]
  id       = "vlan-ids=${each.key}"
}

import {
  to = routeros_interface_vlan.management
  id = "name=vlan20"
}

import {
  to = routeros_ip_address.management
  id = "address=10.0.20.3/24"
}

import {
  to = routeros_ip_route.default
  id = "comment=management"
}

import {
  to = routeros_system_certificate.self_signed_root
  id = "name=self-signed-root"
}

import {
  to = routeros_system_certificate.webfig
  id = "name=webfig"
}

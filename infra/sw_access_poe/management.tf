# In-band management on VLAN 20. If this is cut off, the way back in is the serial console.
resource "routeros_interface_vlan" "management" {
  name      = "vlan20"
  interface = routeros_interface_bridge.bridge.name
  vlan_id   = 20
  comment   = "management"
}

resource "routeros_ip_address" "management" {
  address   = "10.0.20.3/24"
  interface = routeros_interface_vlan.management.name
  comment   = "management"
}

resource "routeros_ip_route" "default" {
  dst_address = "0.0.0.0/0"
  gateway     = "10.0.20.1"
  comment     = "management"
}

resource "routeros_ip_dns" "dns" {
  servers = ["10.0.20.1"]
}

resource "routeros_system_identity" "identity" {
  name = "sw-access-poe"
}

resource "routeros_system_clock" "clock" {
  time_zone_name = "America/Detroit"
}

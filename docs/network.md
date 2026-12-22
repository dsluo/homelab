# Network

The reference for how the network is laid out now. Record changes here.
[network-redesign.md](network-redesign.md) is the history of the
December 2026 restructuring: the reasoning and the bring-up steps.

## Topology

```
Internet -- UDM Pro port 10 (SFP+ WAN)
UDM Pro   router, firewall, DHCP, DNS, WireGuard, Teleport
  port 1     NAS onboard NIC        untagged 20               NAS management, 10.0.20.40
  port 2-3   disabled               reserved for the node onboard NICs, kept for a later bond fallback
  port 4     laptop port            untagged 20               wired access to Management
  port 5-6   disabled
  port 7     Home Assistant         untagged 40
  port 8     JetKVM                 untagged 20
  port 9     disabled
  port 11    10G DAC to sw-core sfp23, tagged 10,20,30,31,40,42
sw-core   CRS326-24S+2Q+, management 10.0.20.2 in band
  sfp1-2     NAS                    tagged 40,41
  sfp3-4     talos0                 tagged 41,42
  sfp5-6     talos1                 tagged 41,42
  sfp7-10    reserved for nodes     tagged 41,42, disabled until used
  sfp11      U7 Pro XG              untagged 20, tagged 10,30,31
  sfp24      10G DAC to sw-access-poe sfp1, tagged 10,20,30,31,40
sw-access-poe   CRS328-24P-4S+, management 10.0.20.3 in band
  ether1-4   APs: ap-downstairs on 1   untagged 20, tagged 10,30,31   PoE
  ether5-12  cameras                untagged 31                    PoE
  ether13-16 wired IoT              untagged 30                    PoE
  ether17-20 wall drops             untagged 10                    PoE off
  ether21-24 PDUs: backup 21, network 23, compute 24   untagged 20   PoE off
```

- Uplinks between the UDM and the switches are tagged only.
- VLAN 41 exists only on `sw-core` sfp1-10. The router has no interface in it.
- Unused ports are disabled. The `sw-access-poe` port blocks are placeholders
  until the drops and AP locations are final.

## Segments

| VLAN | Name | Subnet | Zone | Members | Internet | DHCP |
|---|---|---|---|---|---|---|
| 1 | Default | 10.0.0.0/24 | none | nothing; UniFi requires it to exist | no | off |
| 10 | Trusted | 10.0.10.0/24 | Trusted | phones, laptops, desktops | yes | on |
| 20 | Management | 10.0.20.0/24 | Management | UDM, switches, APs, PDUs, JetKVM | yes | on |
| 30 | IoT | 10.0.30.0/24 | IoT | every headless device, wired or Wi-Fi | blocked, per-device allowlist | on |
| 31 | Cameras | 10.0.31.0/24 | Cameras | IP cameras, doorbell | no | on |
| 40 | Servers | 10.0.40.0/24 | Servers | NAS (SMB, Garage, metrics), Home Assistant | yes | on |
| 41 | Storage | 10.0.41.0/24 | not routed | NAS, Talos nodes: NFS now, Ceph later | none | none |
| 42 | Kubernetes | 10.0.42.0/24 | Servers | nodes in `.0/25`, load balancer VIPs in `.128/25` | yes | off |
| - | VPN | 10.0.60.0/24 | VPN | WireGuard clients | yes | n/a |
| - | Teleport | 10.0.61.0/24 | VPN | Teleport clients | yes | n/a |

Reserved, not created: 50 (guest), 11-19, 21-29, 32-39, 43-49.

WireGuard clients dial the WAN address itself, port 10000: no DNS name follows
it, so a new WAN address breaks every client config.
The UniFi UI does not show Teleport's range; the unifi MCP reads and sets it.
That Teleport clients land in the Vpn zone is assumed, not yet seen with a
connected client.

## Fixed addresses

| Address | Host |
|---|---|
| 10.0.20.1 | UDM Pro |
| 10.0.20.2 | sw-core (VLAN 20 interface on the bridge, in band over the uplink) |
| 10.0.20.3 | sw-access-poe |
| 10.0.20.10-12 | APs: ap-upstairs on .10, ap-downstairs on .12 |
| 10.0.20.20-22 | network-pdu, compute-pdu, backup-pdu |
| 10.0.20.30 | JetKVM |
| 10.0.20.40 | NAS management: admin UI and API, on the onboard NIC |
| 10.0.30.11 | Zigbee coordinator, wired to ap-downstairs's second port |
| 10.0.40.31 | Home Assistant |
| 10.0.40.40 | NAS: SMB, Garage S3 on 3900, node exporter, default route |
| 10.0.41.40 | NAS: NFS, later Ceph clients |
| 10.0.41.3, .4 | talos0, talos1 (same host octet as on VLAN 42) |
| 10.0.42.3, .4 | talos0, talos1 |
| 10.0.42.128/25 | Cilium load balancer pool (unchanged) |

## DNS

Local domain `lan`, served by the UDM.

| Name | Value | Note |
|---|---|---|
| `sw-core.lan` | 10.0.20.2 | OpenTofu and the MikroTik MCP reach the switch by this name |
| `sw-access-poe.lan` | 10.0.20.3 | |
| `storage.lan` | 10.0.40.40 | SMB and Garage |
| `storage-mgmt.lan` | 10.0.20.40 | admin UI, and the TrueNAS OpenTofu endpoint |
| `storage-nfs.lan` | 10.0.41.40 | what the cluster mounts |
| `crayon.club` | forward to 10.0.42.128 | k8s-gateway, unchanged |
| `hass.crayon.club` | 10.0.40.31 | Home Assistant over HTTPS; overrides the forward above |
| `contabostorage.com` | forward to 1.1.1.1 | carry over as is |

## Wi-Fi

| SSID | VLAN | Bands | Security | Note |
|---|---|---|---|---|
| `hello world` | 10 Trusted | 5 GHz, plus 6 GHz on APs that have it (2.4 optional) | WPA2/WPA3 | people only |
| `thingernet` | 30 IoT, 31 Cameras | 2.4, 5 GHz | WPA2, private keys | every headless device; the camera key lands on 31 |

2.4 GHz stays pinned to Wi-Fi channel 11 on every AP. The Zigbee network runs
on Zigbee channel 11, which sits under Wi-Fi channel 1, and a scan on
2026-12-07 showed strong non-Wi-Fi interference on channel 6.

## Firewall

Zone-based on the UDM. A dash means blocked.

| From | Internet | Trusted | Management | IoT | Cameras | NAS, HA, VIPs | Node addresses |
|---|---|---|---|---|---|---|---|
| Trusted, VPN | all | self | - | all | all | all | - |
| Admin devices | all | self | all | all | all | all | 6443, 50000 |
| Servers, Kubernetes | all | - | UDP 161 to the PDUs | all | all | self | self |
| IoT | NTP, plus allowlisted devices | - | - | self | - | Home Assistant; the scanner to SMB | - |
| Cameras | NTP only | - | - | - | self | - | - |
| Management | all | - | self | - | - | Home Assistant on 8123 | - |

Exception: for traffic routed by the UDM, only admin devices and Management can
reach Home Assistant's plain HTTP port, TCP 8123 on 10.0.40.31, as a fallback for
when HTTPS is broken. The rest of Trusted, VPN, IoT and Kubernetes (VLAN 42) are
blocked from it and use `https://hass.crayon.club`; port 80 redirects there. The
NAS can still reach 8123, because traffic within VLAN 40 does not pass the router.

UniFi applies the first matching rule, so each 8123 block has to stay above the
broad allow for its zone. On Trusted the order is the admin device allow, the
block, then the broad allow; with the block first, admin devices lose access too.

The scanner reaches only TCP 445 (SMB) on 10.0.40.40, matched by MAC address.
"NAS, HA, VIPs" is `10.0.40.0/24` and `10.0.42.128/25`. "Node addresses" is
`10.0.42.0/25`. Admin devices are matched by MAC address, so an admin device
on the VPN gets only VPN access. Every zone reaches the UDM for DNS, DHCP, NTP,
mDNS and ping (VPN: DNS, NTP and ping); the rest of the UDM is for admin
devices and Management. The one exception is Home Assistant, which reaches the
controller on 10.0.40.1, TCP 443, for its UniFi integration.

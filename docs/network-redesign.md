# Network redesign plan

> **Historical.** This records the December 2026 restructuring and is not kept
> up to date. The current network is in [network.md](network.md).

Status when last updated: in progress. Phases 1 to 4 and 6 to 9 were applied on 2026-12-05 and 06, apart from
the items section 9 lists as open. The plan page renders this file with
tickable steps.

Scope: the UDM Pro, `sw-core` (CRS326-24S+2Q+), `sw-access-poe`
(CRS328-24P-4S+, replacing the USW-24-PoE), the APs, and the network
configuration of the NAS and Talos nodes, starting from where things stand
after the move (section 9). One router, two switches, seven VLANs.

## 1. Design rules

1. **Subnet follows VLAN, VLAN follows zone.** Every routed network is
   `10.0.<vlan>.0/24`. The tens digit of the VLAN ID is the firewall zone, the
   units digit is the segment inside it.
2. **A VLAN has to earn its place.** A new VLAN is justified only when the
   traffic needs a different firewall policy that an address range cannot
   express, a different MTU, or must not be routed at all. Anything else is an
   address block plus a firewall rule.
3. **The UDM Pro is the only router.** Both switches can route in hardware,
   and this plan leaves that off (section 12 says why). Heavy server-to-server
   traffic stays on a VLAN the router has no interface in.
4. **Switches are OpenTofu, UniFi is by hand.** Both MikroTiks are declared
   under `infra/`. UniFi settings are documented here. During bring-up the
   switches are configured directly, and OpenTofu catches up by import in
   phase 8.
5. **One address convention per /24:** `.1` gateway, `.2-.9` network gear,
   `.10-.99` fixed addresses, `.100-.254` DHCP pool.

## 2. Topology

```
Internet -- UDM Pro port 10 (SFP+ WAN)
UDM Pro   router, firewall, DHCP, DNS, WireGuard
  port 1     NAS onboard NIC        untagged 20               NAS management, 10.0.20.40
  port 2-3   disabled               reserved for the node onboard NICs, see section 12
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

- The NAS and both nodes bond their two ports as active-backup, as the nodes
  do today. That needs nothing on the switch: each port is a plain trunk.
- Trunks carry an explicit VLAN list. The old `sw-core` config carried 10-59
  on every trunk.
- VLAN 41 exists only on sfp1-10 of `sw-core`. It is never sent to the UDM or
  to `sw-access-poe`.
- The uplinks (UDM, `sw-access-poe`) are tagged only, with no untagged VLAN.
- AP ports are untagged on 20, so a factory-fresh AP lands on Management and
  adopts without a management VLAN override.
- Access ports are edge ports with BPDU guard. `sw-core` is the spanning tree
  root (lowest priority), `sw-access-poe` second.
- Unused ports are disabled.
- The `sw-access-poe` port blocks are placeholders. The real map depends on the
  drops and AP locations at the new place.
- The U7 Pro XG stays on `sw-core` through the 10GBASE-T module with its
  injector, because the CRS328 copper ports are 1G.
- **The NAS onboard NIC is its management port, not part of the bond.** It
  holds a static 10.0.20.40 on Management through UDM port 1, and the admin UI
  and API listen only there. A bad change to the bond, a VLAN interface or
  `sw-core` leaves that path up. The price: if `sw-core` is down or both 10G
  links drop, SMB, Garage and NFS are down too. There is no 1G fallback for
  data.
- **No out-of-band path to the nodes.** The node onboard NICs are cabled to
  UDM ports 2 and 3, and those ports are disabled, because Talos cannot make a
  bond prefer its 10G ports (section 12). Talos network patches are applied in
  try mode, so one that cuts a node off rolls back. A node in Talos maintenance mode gets no address
  from its 10G ports, because they are tagged only and VLAN 42 has no DHCP.
  The way in is the node's console, or its onboard NIC plugged into UDM port 2
  or 3 with that port enabled and set to a network that has DHCP. The
  `wakeOnLan` setting on `enp4s0` does nothing while those ports are disabled.
- Switch management is in band only, on a VLAN 20 interface on each bridge.
  If a change cuts VLAN 20 off, safe mode or the scheduler job rolls it back
  (section 10); failing that, the way back in is the serial console.

## 3. Segments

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

Reserved, not created: 50 (guest), 11-19, 21-29, 32-39, 43-49.

What changes from today (the UDM still runs the old networks):

- Cameras move from 32 to 31. Frigate reaches them by `<name>.lan`, so no repo
  change is needed. Home Assistant's Reolink doorbell entry is pinned to
  10.0.32.149 and is re-pointed in phase 5.
- Online IoT (31) is deleted. It has no clients and no SSID.
- Internode (41) becomes Storage. It stops existing on the UDM (today it has a
  gateway address of 10.0.41.100 and a DHCP pool) and lives only on `sw-core`.
- WireGuard moves from 192.168.3.0/24 to 10.0.60.0/24.
- 10, 20, 30, 40, 42 keep their numbers. They already fit rule 1, and keeping
  10.0.42.0/24 avoids re-addressing the cluster (`clusterEndpoint`, etcd, the
  load balancer VIPs in about ten manifests).

## 4. Addresses and DNS

### Fixed addresses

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

### DNS (local domain `lan`, served by the UDM)

| Name | Value | Note |
|---|---|---|
| `sw-core.lan` | 10.0.20.2 | OpenTofu and the MikroTik MCP reach the switch by this name |
| `sw-access-poe.lan` | 10.0.20.3 | |
| `storage.lan` | 10.0.40.40 | SMB and Garage |
| `storage-mgmt.lan` | 10.0.20.40 | admin UI, and the TrueNAS OpenTofu endpoint |
| `storage-nfs.lan` | 10.0.41.40 | what the cluster mounts |
| `crayon.club` | forward to 10.0.42.128 | k8s-gateway, unchanged |
| `contabostorage.com` | forward to 1.1.1.1 | carry over as is |

## 5. Wi-Fi

| SSID | VLAN | Bands | Security | Note |
|---|---|---|---|---|
| `hello world` | 10 Trusted | 5 GHz, plus 6 GHz on APs that have it (2.4 optional) | WPA2/WPA3 | people only |
| `thingernet` | 30 IoT, 31 Cameras | 2.4, 5 GHz | WPA2, private keys | every headless device; the camera key lands on 31 |

2.4 GHz stays pinned to Wi-Fi channel 11 on every AP. The Zigbee network runs
on Zigbee channel 11, which sits under Wi-Fi channel 1, and a scan on
2026-12-07 showed strong non-Wi-Fi interference on channel 6.

About 19 headless devices sit on `hello world` today and have to move to
`thingernet`:

- ESPHome devices stay on `hello world` with the credentials they already
  have. A per-device network override in UniFi (set by MAC address) places
  each one on IoT (30). That also covers devices still in moving boxes: the
  controller knows their MAC addresses, so they land on IoT the first time
  they power on. All of them are in the `ESPHome` client group, which is the
  list to check overrides against. A device the controller has never seen
  lands on Trusted until it gets an override. Reflashing them onto
  `thingernet` (phase 10) is optional; the four that were online on
  2026-12-07 have been done.
- Home Assistant stores each ESPHome device's address and does not follow a
  move by itself. Point the device's entry at `<name>.lan` once it shows up
  on IoT.
- Wi-Fi cameras leave `Cat Cam` for `thingernet` but stay on VLAN 31.
  `thingernet` uses private pre-shared keys: the main key maps to IoT (30), a
  second key used only by cameras maps to Cameras (31). Fallback if that is not
  workable: a per-client network override to Cameras on each camera. Either way
  the AP ports keep carrying 31.
- Everything else (Litter-Robot, TV, scanner, and any plug or appliance not on
  ESPHome) is re-paired through its own app.

## 6. Firewall

UniFi zones: Trusted (10), Management (20), IoT (30), Cameras (31), Servers
(40, 42), plus the built-in Vpn (WireGuard), External and Gateway. The default
between zones is block. Replies pass because every allow policy carries its
paired return rule: UniFi does not add one for custom zones by itself.

| From | Internet | Trusted | Management | IoT | Cameras | NAS, HA, VIPs | Node addresses |
|---|---|---|---|---|---|---|---|
| Trusted | all | self | - | all | all | all | - |
| Admin devices, VPN | all | self | all | all | all | all | 6443, 50000 |
| Servers, Kubernetes | all | - | UDP 161 to the PDUs | all | all | self | self |
| IoT | NTP, plus allowlisted devices | - | - | self | - | Home Assistant; the scanner to SMB | - |
| Cameras | NTP only | - | - | - | self | - | - |
| Management | all | - | self | - | - | - | - |

A dash means blocked. "NAS, HA, VIPs" is `10.0.40.0/24` and `10.0.42.128/25`.
"Node addresses" is `10.0.42.0/25`: kube API on 6443, Talos API on 50000.
Storage (41) is not in this table because the router has no interface in it.

- Every zone reaches the Gateway for DNS, DHCP, NTP, mDNS and ping (Trusted
  also for ICMPv6 and DHCPv6). Everything else on the Gateway, which is the
  controller, the UI and SSH, is blocked for Trusted, IoT, Cameras and Servers.
  Management and admin devices reach all of it. The block matches new
  connections only. Answers to connections the UDM opens itself have to pass,
  such as its forward of `crayon.club` lookups to 10.0.42.128.
- A custom zone's built-in defaults: the Gateway and the internet are allowed,
  every other zone is blocked, and so is traffic between two networks of the
  same zone. That last one is why Servers has a "Servers to Servers" policy:
  NFS and the Garage traffic cross from VLAN 42 to VLAN 40 through the router.
- The Default network (VLAN 1) stays in the old Untrusted zone with internet
  access off. Nothing is attached to it. The built-in Internal zone is empty.
- Servers reach IoT and Cameras because Home Assistant and Frigate open the
  connections.
- Today Trusted, Management, Services, Kubernetes and Internode share one zone,
  so any Trusted client and any pod (pod traffic leaves with the node's
  address) can reach the switches and the switched PDUs. Management as its own
  zone closes that, and the NAS admin UI with it. Not closed: pods can still
  reach Home Assistant, because 40 and 42 share the Servers zone.
- "Admin devices" are matched by the device itself (its MAC address), not by
  IP, so they need no reservation. Today that is one laptop, david-macbook,
  and three policies list its adapters (Wi-Fi and two USB ethernet adapters):
  to the Gateway, to Management, and to the node APIs. A new adapter is added
  to all three before it gets admin access. The match only applies to a device
  on Trusted. Plugged into UDM port 4 the laptop is in the Management zone,
  which reaches the Gateway and the internet but not Servers.
  OpenTofu runs from one of them: it needs the switches and the TrueNAS API
  (Management), and the state bucket on 10.0.40.40 (Servers).
- The NAS admin UI listens on 10.0.20.40 only, so it sits in the Management
  zone and only admin devices and Management reach it. Its replies to a
  device on Trusted leave through the NAS default route on VLAN 40, not the
  way the request came in, so the router sees them come from the Servers
  zone. Under the new zones that broke the UI until a reply-only policy was
  added: Servers to Trusted, source 10.0.20.40, established connections only.
- IoT internet allowlist to start with: Litter-Robot 4, the Sony TV (its wired
  and its Wi-Fi address) and the ecobee thermostat, matched by MAC address in
  one policy. NTP is open to all of IoT and
  Cameras. Add by device as needed. Likely additions, from Home Assistant's
  device list: the Cast devices, the Android TV and webOS TVs, HEOS and the
  Bambu printer.
- The scanner (Brother ADS-1700W) saves scans to the NAS `scans` share, so
  one policy lets it, matched by MAC address, reach 10.0.40.40 on TCP 445.
- Temporary: Home Assistant (10.0.40.31) to Trusted, for the non-ESPHome
  devices it still reaches there, such as HEOS. GaggiMate has moved to
  `thingernet`. Removed once the rest are on IoT, either re-paired onto `thingernet` or given the same
  per-device override. The ESPHome devices no longer need it.
- No port forwards. Ingress stays on the Cloudflare tunnel and towonel.

## 7. Other services

- **DHCP:** on the UDM for 10, 20, 30, 31, 40. Off for 42. Reservations for
  every address in the fixed table.
- **mDNS reflection:** Trusted, IoT, Servers. Not Cameras, Management or
  Kubernetes.
- **IPv6:** router advertisements on Trusted only. Today every VLAN, including
  Kubernetes and Management, hands out global addresses from the delegated
  prefix, and the cluster does not use them.
- **WireGuard:** server on the UDM, 10.0.60.0/24, in the VPN zone.
- **MTU:** 1500 everywhere.

## 8. Node traffic: two VLANs, not one per purpose

VLANs that share a bond share the same two 10G links, so splitting traffic into
more VLANs gives no bandwidth isolation. It only buys what rule 2 lists.

| Traffic | Where it goes | Why |
|---|---|---|
| Load balancer VIPs | VLAN 42, `10.0.42.128/25` | Cilium L2 announcements answer ARP on the node's own segment. A separate VIP VLAN would make replies leave through a different interface than requests arrived on, which a stateful firewall drops. The /25 already gives the firewall a clean target. |
| kubectl and talosctl | VLAN 42, node addresses | Separation is a firewall rule: only admin devices may reach `10.0.42.0/25`. |
| Pod-to-pod between nodes | VLAN 42 | Cilium native routing with `autoDirectNodeRoutes` needs the nodes adjacent on one segment. |
| Service traffic to Trusted, internet, other VLANs | VLAN 42, via the UDM | It has to be routed and firewalled. |
| NFS to the NAS | VLAN 41 | Must not cross the router. |
| Ceph public and cluster networks | VLAN 41, both | Not routed. Ceph's own guidance is a single network unless replication is shown to starve clients, and on a shared bond a second VLAN would not prevent that anyway. |

If Ceph recovery ever does starve service traffic, the fix is physical: one
10G port per network instead of a bond, or more ports. Not more VLANs.

### How pods reach VLAN 41

Pods reach VLAN 41 through the node. Cilium rewrites pod traffic to the node's
own address (masquerading) only on the interfaces it manages, so `bond0.41` has
to be one of them. A pod talking to 10.0.41.x then leaves as the node's storage
address and the reply comes straight back. If `bond0.41` is left out, the
packet leaves with a pod address that the other end has no route back to.

- Volumes do not depend on that. NFS today, RBD and CephFS later, are mounted
  by the node itself. The pod only sees a filesystem or a block device.
- Ceph daemons do not. Rook's host networking puts them on the node's
  addresses directly.
- Rook's control pods do (operator, CSI provisioner, toolbox), and so does any
  workload that speaks Ceph or S3 itself from inside a pod.

If pods should not be able to reach the NAS exports on their own, that is a
Cilium policy on egress to 10.0.41.0/24 per namespace, not a routing gap.

Garage stays where it is: CloudNative-PG backups and the OpenTofu state go to
10.0.40.40:3900 on the routed Servers network. That traffic is small.

### Changes this forces on the nodes

- A node with two addresses must be told which one is "the" node address: pin
  the kubelet node IP and etcd's advertised subnet to 10.0.42.0/24. Nothing
  pins them today.
- Set Cilium's `devices` to both `bond0.42` and `bond0.41`, so pod traffic is
  masqueraded on either. Restrict the `CiliumL2AnnouncementPolicy` to
  `bond0.42`, so VIPs are announced there only.

## 9. Where things stand (2026-12-06, end of day)

Phases 1 to 4 and 6 to 9 are applied. Both switches filter VLANs, and every link
between the UDM and the switches is tagged only.

| Part | Now |
|---|---|
| UDM Pro | Networks done: Online IoT and Internode deleted, Cameras on VLAN 31 and 10.0.31.0/24, Offline IoT renamed IoT, Internal Services renamed Servers, router advertisements on Trusted only. mDNS reflects Trusted, IoT and Servers. Every network is in its new firewall zone with the section 6 policies. WireGuard on 10.0.60.0/24 and Teleport on 10.0.61.0/24, both in the Vpn zone with Trusted's access. |
| UDM ports | 1 NAS management (10.0.20.40). 2-3 disabled, with the node onboard NICs cabled to them. 4 Management, active, not yet tested with a laptop. 5, 6 and 9 disabled; 6 carried ap-downstairs until it moved to `sw-access-poe`. 7 Home Assistant, which tags VLAN 40 itself. 8 JetKVM (10.0.20.30). 11 trunk to `sw-core` sfp23: tagged 10, 20, 30, 31, 40, 42, nothing untagged. |
| Switches | Both configured, with VLAN filtering on and RouterOS 7.25.2. `sw-core` is the spanning tree root, managed at 10.0.20.2; `sw-access-poe` is managed at 10.0.20.3, with the PDUs on 10.0.20.20-22. Unused ports are disabled. In RouterOS the `sw-core` ports are named `sfp-sfpplus1` to `sfp-sfpplus24`. Both are described in OpenTofu (`infra/sw_core`, `infra/sw_access_poe`), imported from the live switches, with empty plans. |
| NAS | `bond0` (failover, both 10G links), VLAN 40 with a bridge holding 10.0.40.40, VLAN 41 with 10.0.41.40. NFS on 10.0.41.40 only, exports allow 10.0.41.0/24 only. Admin UI on 10.0.20.40 only. |
| Cluster | Up. Both nodes `Ready` on 10.0.42.3 and 10.0.42.4, pinned there, with storage addresses 10.0.41.3 and 10.0.41.4 on `bond0.41`. NFS is mounted from 10.0.41.40 over the storage VLAN. Flux follows the `network-redesign` branch until the pull request merges. |
| Wi-Fi | ap-downstairs on `sw-access-poe` ether1 is the only wired AP. ap-upstairs (the U7 Pro XG) is upstairs on an injector, meshed to it over 5 GHz until ethernet reaches it. `hello world` carries people. An ESPHome device that has not been re-keyed still joins it and lands on IoT through its per-device override; none of those is online. `thingernet` (2.4 and 5 GHz, WPA2) carries the devices re-paired so far: the ecobee, the printer, the scanner, the Sony TV's Wi-Fi side, the robot vacuum, gaggimate, the BroadLink RM4 Pro, and four ESPHome devices (both desk power monitors, the Winix air purifier and the Viltrox key light). No headless device that is online is left on `hello world`; the ones still to move are powered off. |
| Dropped | `sw-util`, unused for now and removed from UniFi. |

**Deleting a network hangs ap-downstairs.** Both network deletions put the AP
into its isolated state (LED steady blue, blinking off every few seconds) with
its uplink down, and it stayed that way until it was power-cycled. Renames, a
VLAN renumber and router advertisement changes did not trigger it. No more
deletions are planned. If one is ever needed, expect to power-cycle the AP.

**Prep:**

1. UniFi backup: taken on the UDM before phase 1 (`11.1.61.unf`), not yet
   downloaded.
2. Write the repo changes in section 11 on a branch, except the switch stacks,
   which phase 8 writes from what is on the switches. Do not apply. The branch
   is `network-redesign`; the TrueNAS changes on it are already applied.
3. Put the same RouterOS version on both switches. Done: both run 7.25.2.

## 10. Bring-up

- **Flat switches pass tags.** A RouterOS bridge with VLAN filtering off
  forwards tagged frames untouched. Once UDM port 11 is a trunk, the nodes
  (which already tag 42) and a NAS that tags 40 reach the UDM through both
  wiped switches. That brings the cluster and Garage back before either switch
  is configured.
- **Access switch first.** `sw-access-poe` is configured before `sw-core`.
  While `sw-core` is still flat, it passes the access switch's tagged uplink
  straight through to the UDM trunk, so the devices behind `sw-access-poe`
  move to their VLANs without being cut off. The other order would cut off
  everything untagged behind it until both switches were done.
- **Switches directly, OpenTofu after.** Both switches are configured
  directly, through the MikroTik MCP. The MCP edits port VLANs and the VLAN
  table itself. It has no tool for VLAN filtering, spanning tree or scheduler
  jobs, so those go in as short RouterOS scripts that it uploads and runs.
  Once everything works, phase 8 writes
  OpenTofu to describe what is on the switches and imports it. The old state of
  both switches describes objects the wipe removed and is replaced.
- **Safe mode for the live changes only.** RouterOS safe mode rolls a
  session's changes back if the session drops. It gives up without reverting
  anything once the session passes 100 changes, and one switch's ports and
  VLAN table can exceed that. Port PVIDs, frame types and the bridge VLAN
  table do nothing while VLAN filtering is off, so they are staged outside
  safe mode. Safe mode covers only what takes effect at once: port disables,
  spanning tree and turning VLAN filtering on. As a second net, a scheduler
  job on the switch sets `vlan-filtering=no` five minutes after the flip. It
  is deleted once the switch still answers.
- **Converted in place, not reset.** The default bridge stays, so nothing drops
  off while the config is built. Each switch first gets a management address on
  VLAN 20 by hand; with VLAN filtering still off, it answers through the trunk
  right away. Port VLANs come next, and VLAN filtering goes on last, once the
  table is complete.
- **Firewall after connectivity.** Phases 1 to 5 run under the old zones,
  where Trusted, Management, Services and Kubernetes all reach each other. The
  new zones and policies go in as phase 6, once everything is connected, so a
  check that fails before then cannot be a new policy.

Each phase ends with a check. Do not start the next phase until it passes.

**Phase 1: UDM Pro ports and networks, in place.** No factory reset: the
household runs on it, the APs stay adopted, and the UniFi MCP keeps its login.
The zones and policies stay as they are until phase 6.

1. Ports per section 2: 2, 3, 5 and 9 disabled, 4 Management, 6 the AP profile.
   Port 1 stays on Management.
   Port 11 tagged 10, 20, 30, 31, 40, 42, with native Trusted until phase 4 so
   the devices behind the flat switches keep their leases.
   An AP that tags its own management traffic (a network override on the
   device) has that override cleared first; the port changes once the AP
   stops answering on the tagged address.
2. Networks: delete Online IoT and Internode, move Cameras to VLAN 31 and
   10.0.31.0/24, rename Offline IoT to IoT and Internal Services to Servers,
   move WireGuard to 10.0.60.0/24 and reissue the client configs. IPv6 and mDNS
   per section 7. Done.
3. DNS records and DHCP reservations, private keys on `thingernet`, bands on
   `hello world`. Forget `sw-util`. Done: the DNS records, reservations for
   the NAS, JetKVM and PDUs, and `sw-util`. Open: the Wi-Fi settings.

Check: `kubectl get nodes -o wide` answers and shows both nodes on 10.0.42.x,
`talosctl -n 10.0.42.3 etcd status` is healthy, and a laptop on port 4 gets a
10.0.20.x lease. The node addresses are part of the check because turning
router advertisements off on VLAN 42 takes the nodes' IPv6 addresses away, and
nothing pins the node IP until phase 7.

**Phase 2: NAS network.** Through the TrueNAS API on the onboard NIC's
address, 10.0.20.40. The bond and VLAN 40 were already in place. Network
changes are committed with TrueNAS's own rollback timer, which reverts them
unless they are confirmed within 60 seconds.

1. Bond the two SFP+ ports (failover). They go to `sw-core` sfp1-2.
2. VLAN 40 on the bond: 10.0.40.40, default route, SMB, Garage, node
   exporter.
3. VLAN 41 on the bond: 10.0.41.40. NFS listens on both 10.0.40.40 and
   10.0.41.40 until phase 9, because the cluster mounts `storage.lan`
   (10.0.40.40) until phase 7 and the nodes have no VLAN 41 address before
   then.
4. Apply `infra/truenas` with the exports allowing both 10.0.42.0/24 and
   10.0.41.0/24. The cluster keeps its old mounts for now.
5. Keep the admin UI on 10.0.20.40 only. Add `storage-mgmt.lan` for that
   address and point the TrueNAS endpoint in `infra/secrets.sops.yaml` at it.

Check: from an admin device, Garage answers on 10.0.40.40:3900 and
`terragrunt plan` in `infra/truenas` reads its state and reaches the NAS
through `storage-mgmt.lan`. The cluster's NFS mounts recover. SMB works from
Trusted. The admin UI answers on 10.0.20.40 and not on 10.0.40.40.

**Phase 3: sw-access-poe, directly.** `sw-core` is still flat and passes this
switch's tagged uplink through to the UDM. A device that is already plugged in
keeps its old Trusted lease until it renews. To move it at once, replug it or
power-cycle its PoE port.

1. Over SSH, WinBox or the serial console: admin password, a VLAN 20
   interface on the existing bridge with 10.0.20.3/24, a default route via
   10.0.20.1, a self-signed certificate on `www-ssl`, and remove the address
   the switch came up with (192.168.88.1, or a DHCP client on the bridge).
   Disable FTP, telnet, HTTP and the plain API. Add the switch to the
   MikroTik MCP's inventory and restart it.
2. Through the MikroTik MCP, outside safe mode: each port's PVID and frame
   types, PoE, and the bridge VLAN table per section 2, with VLAN 20 tagged on
   the bridge itself. The PVIDs, frame types and VLAN table take no effect
   while VLAN filtering is off.
3. Add a scheduler job that sets `vlan-filtering=no` five minutes out. Then in
   safe mode: disable the unused ports, set the spanning tree priority, turn
   VLAN filtering on. Commit once `sw-access-poe.lan` still answers, then
   delete the scheduler job.

Check: a laptop on a wall-drop port gets a 10.0.10.x lease, the PDUs hold
10.0.20.20-22, and the MikroTik MCP reaches `sw-access-poe` at 10.0.20.3.

**Phase 4: sw-core, directly.** No reset, so nothing drops off while the
config is built. The only untagged device left behind it is the U7 Pro XG on
sfp11.

1. By hand, the same first step as `sw-access-poe` with 10.0.20.2/24. Then
   switch the MikroTik MCP to `MIKROTIK_INVENTORY` with both switches.
2. Through the MikroTik MCP, outside safe mode: each port's PVID and frame
   types and the bridge VLAN table per section 2, with VLAN 20 tagged on the
   bridge itself and VLAN 41 on sfp1-10 only.
3. Add a scheduler job that sets `vlan-filtering=no` five minutes out. Then in
   safe mode: disable the unused ports, make `sw-core` the spanning tree root,
   turn VLAN filtering on. Commit only once `sw-core.lan`,
   `sw-access-poe.lan`, the NAS and the nodes still answer, then delete the
   scheduler job.
4. Remove the native VLAN from UDM port 11.

Check: the `sw-core` bridge VLAN table matches section 2 with VLAN 41 on
sfp1-10 only, the NAS and the nodes answer, and the MikroTik MCP lists both
switches on the same RouterOS version.

**Phase 5: APs and devices.**

1. Give the APs their fixed addresses. Nothing needs a factory reset: the
   controller kept its adoptions. ap-downstairs started on UDM port 6 and has since moved
   to `sw-access-poe` ether1.
2. Plug in cameras, wired IoT and the PDUs' network ports per the
   `sw-access-poe` map.
3. Re-pair the non-ESPHome devices onto `thingernet`.
4. Re-point Home Assistant's Reolink doorbell entry, which is pinned to
   10.0.32.149, at the doorbell's new 10.0.31.x address.

Step 1 was already in place when checked on 2026-12-07: ap-downstairs (the
U7 In-Wall, called ap-office until then) is static on 10.0.20.12 and
ap-upstairs (the U7 Pro XG, offline then, called ap-living until then) on
10.0.20.10. The UAP-AC-Lite is no longer adopted.

ap-upstairs came back the same day as a mesh AP (wireless uplink to
ap-downstairs), because there is no ethernet upstairs yet:

- Wireless meshing was off for the site and is now on. ap-upstairs has
  "allow meshing to another access point" set.
- The controller still held a management VLAN override of 20 for it, from the
  old network. AP ports hand VLAN 20 out untagged, so that is cleared.
- The AP itself still reported to the old controller address and needed a
  factory reset on a wire. It re-adopted under its existing entry, took the
  settings and updated to the same firmware as ap-downstairs (8.8.14).
- The wire was the spare data port of ap-downstairs, switched for the visit
  from its Trusted client profile to untagged Default with 10, 30 and 31
  tagged, then switched back.
- Unplugged and powered upstairs, it meshed in about four minutes: 5 GHz,
  -60 dBm, on the parent's channel 104. That is a DFS channel, and the link
  formed on it.
- Its 2.4 GHz radio is on channel 11 like ap-downstairs, and it broadcasts
  both `hello world` and `thingernet`.
- It runs on a 24 W injector against a 22 W maximum draw. A PoE+ injector
  (30 W) is the safer choice if it reboots under load.

ap-downstairs moved from UDM port 6 to `sw-access-poe` ether1 on 2026-12-07,
without its injector: the switch's PoE+ runs the AP and its pass-through port,
which powers the Zigbee coordinator (9.7 W for both). It came back by itself
in about two minutes with every client, and UDM port 6 is disabled.

Step 3, the Sony TV: it is on Wi-Fi and stays there for now, so the name
`sony-x90cl.lan` and a reservation of 10.0.30.232 belong to its Wi-Fi side.
The wired side keeps its 10.0.30.10 reservation without a name. Home
Assistant's Android TV Remote entry uses the name, not an address.

Step 3, one trap: the robot vacuum (a Dreame running Valetudo) keeps every
Wi-Fi network it has joined, with equal priority, and picks again on each
scan. With `hello world` and `thingernet` at the same strength from one AP it
hopped between them every half hour. Removing the old entry on the robot
(`manager_ap.sh del_ap "hello world"` over SSH) fixed it. Expect the same from
any device that remembers more than one network.

Step 3, the BroadLink RM4 Pro: set up without the BroadLink app, which would
also register it with BroadLink's cloud and can lock it against Home
Assistant. Hold reset until the LED blinks fast, then again until it blinks
slowly. It then opens an open network, `BroadLink_WiFi_Device`, on
192.168.10.1. A laptop joined to it sends the SSID and key in the packet
python-broadlink's `setup()` builds (UDP port 80, security mode 3 for WPA2).
It came up on its 10.0.30.216 reservation and Home Assistant's entry loaded
unchanged. A temporary copy of the SSID it last used did not bring it back
first: it never tried to join.

Check: cameras hold 10.0.31.x leases, and Home Assistant reaches the ESPHome
devices and the doorbell.

**Phase 6: firewall.** Everything is connected, so from here a failure is a
policy.

1. Create the new zones, still empty, and the policies per section 6,
   including the temporary Home Assistant to Trusted policy. The policy that
   lets admin devices and Management reach the Gateway goes in first.
2. Move each network into its zone, one at a time. After each move, check that
   the UDM's UI still answers.
3. Delete the old Internal and Untrusted policies.

Done 2026-12-06, through the UniFi MCP. The networks moved in the order
Cameras, IoT, Servers with Kubernetes, Management, Trusted. Temporary
policies between the old Internal zone and each new zone kept everything
reachable while networks sat on both sides, and were deleted at the end with
the four old policies. The block on the Gateway for Trusted was created
disabled and enabled only after the laptop had reached a switch through the
admin-device policy, which proved the MAC match. Moving a network between
zones did not disturb ap-downstairs.

One regression: for about 15 minutes `crayon.club` names did not resolve
through the UDM. The Gateway block for Servers first matched every connection
state, so it also dropped the answers from the cluster's DNS at 10.0.42.128.
All four Gateway blocks now match new connections only.

Check: a phone on `hello world` cannot open the JetKVM or `sw-core`'s admin
page, an IoT device cannot reach the internet, and the NAS admin UI answers
only from admin devices. From an admin device, `kubectl get nodes` and
`terragrunt plan` in `infra/truenas` still work. Home Assistant still reaches
the ESPHome devices.

**Phase 7: Talos and the cluster.** One node at a time, talos1 first. The
nodes have been up since phase 1.

1. Apply the pins alone: kubelet node IP and etcd pinned to 10.0.42.0/24.
   `just diff`, then `topf apply --mode try`: Talos applies the patch and
   reverts it after a timeout, so one that cuts the node off undoes itself.
   If `kubectl get nodes -o wide` still shows the node on 10.0.42.x,
   `just apply` to keep it.
2. Apply `bond0.41` with the node's storage address, the same way. Try mode
   only undoes a patch that cuts the node off. A node that re-registers as
   10.0.41.x still answers, so check its address in `kubectl get nodes -o wide`
   before `just apply`.
3. Merge the Cilium change (`devices` with both interfaces, L2 announcements
   on `bond0.42` only). `cilium status` should list both under masquerading.
4. Merge the NFS change (`storage.lan` to `storage-nfs.lan`). Only now, since
   Flux applies `main` and the mounts fail if the storage addresses are not up.

Steps 1 and 2 done 2026-12-06 on both nodes. The pins are `nodeIP.validSubnets`
in `KubeNodeConfig` and `cluster.etcd.advertisedSubnets`; the storage address
is a second `VLANConfig` with no route. Neither needed a reboot. Both nodes
still register as 10.0.42.x and reach 10.0.41.40 on the NFS port without the
router. Try mode works as hoped, with one catch: Talos reverts the patch after
a minute, and an apply inside that minute changes nothing because topf sees no
difference. To keep a tried patch, wait for the revert and apply again.

Steps 3 and 4 done 2026-12-06, not by merging: the branch was rebased onto
`main` and Flux was pointed at it with `just flux-branch`. Flux stays on the
branch until the pull request merges; `just flux-branch-reset` after that.
Cilium lists `bond0.42` (direct routing) and `bond0.41`, masquerades on both,
and announces VIPs on `bond0.42` only. A pod reaches 10.0.41.40.

The NFS move needed one more push on talos0. Its apps restarted one by one,
and each new mount reused the connection the older mounts still held to
10.0.40.40, because the kernel's NFS client treats both NAS addresses as one
server. The mounts only moved once no NFS mount was left on the node: all
seven apps scaled to zero together, then back. A node reboot does the same.
All eight mounts now run from 10.0.41.x to 10.0.41.40.

A reboot on 2026-12-07 showed one side effect of the second address. Traffic
from a node to its own pods (kubelet health probes included) has no fixed
source address; the kernel takes the first one it finds, and after that boot
it was 10.0.41.x instead of 10.0.42.x. sabnzbd only accepted 10.0.42.0/24 as
local, answered its readiness probe with 403 and stayed not ready until
10.0.41.0/24 was added to its local ranges. Any app that allowlists node
addresses needs both ranges.

Check passed 2026-12-07. A one-off CloudNative-PG base backup to Garage
completed in about seven minutes. NFS cannot cross the router any more:
since phase 9 the NAS serves it on 10.0.41.40 only.

Check: `kubectl get nodes -o wide` shows 10.0.42.x addresses, NFS mounts on a
node show 10.0.41.40, CloudNative-PG backups to Garage still succeed, and the
UDM shows no NFS traffic between VLANs.

**Phase 8: OpenTofu catches up.** Any time after phase 4. Sooner keeps the
drift short.

1. Write `infra/sw_core` and `infra/sw_access_poe` to describe what is on the
   switches, with import blocks for every object: the bridge, per-interface
   bridge ports (the default bridge was kept), the VLAN table, the management
   interface and route, services and certificates.
2. Move the stale state objects aside: `sw_core` from before the wipe,
   `sw_access_poe` from the August draft. Put the new passwords in
   `infra/secrets.sops.yaml`.
3. `terragrunt plan` shows only imports, no changes. Apply to record them.

Done 2026-12-06. The provider imports by attribute (`interface=ether1`,
`vlan-ids=10`, `name=bridge`), so no RouterOS IDs were needed: 50 objects on
`sw-access-poe` and 70 on `sw-core`. Two things show up in the first plan
that are not changes on the switch: settings that always exist (services,
DNS, identity, clock) count as "to add", and each ethernet port shows the
provider filling in its own `factory_name` field. The old state files were
kept in the state bucket as `tofu.tfstate.pre-wipe` until 2026-12-23.

Check: a second `terragrunt plan` in both stacks is empty.

**Phase 9: cleanup.**

1. Remove 10.0.42.0/24 from the NFS exports and bind NFS to 10.0.41.40 only.
2. Replace `network.md` with the tables in this document and update
   `docs/hardware/inventory.md`.

Done 2026-12-06. NFS answers on 10.0.41.40 only, and the exports allow
10.0.41.0/24 only. Until the pull request merges, `main` still names
`storage.lan` for NFS, so Flux has to stay on the branch.

**Phase 10: ESPHome onto thingernet (optional).** The ESPHome devices are
already on IoT through per-device overrides (section 5). This phase only
matters for taking 2.4 GHz off `hello world`. Device by device, as they are
found and set up.

1. Re-key each ESPHome device: `thingernet` preferred, `hello world` as
   fallback, then OTA.
2. Once a device holds a 10.0.30.x lease, remove its `hello world` fallback.
3. Once no headless device is left on `hello world`, remove the temporary Home
   Assistant to Trusted policy.

Check: `hello world` has no headless clients, and Home Assistant reaches every
ESPHome device on 10.0.30.x.

Done 2026-12-07 for the four devices that were online: both desk power
monitors, the Winix air purifier and the Viltrox key light. The ESPHome Device
Builder's secrets gained `thingernet_ssid`, `thingernet_password` and
`fallback_ap_password`; the last one replaces the fallback hotspot passwords
that three of the configs had written inline. Each device was flashed twice
over Wi-Fi: first with `thingernet` at priority 10 and `hello world` behind
it, then, after about ten minutes without a reconnect, with `thingernet`
alone. All four kept their 10.0.30.x addresses, so Home Assistant needed no
change. Their UniFi overrides are still set and no longer do anything. The
other ESPHome devices are powered off and still carry the old credentials.

One snag: the remote build receiver on talos0 dropped its link to the builder
twice in a row ("no ack", then "session ended before ack"). A third try
worked. The cause was not looked into.

## 11. Repo changes

| Path | Change |
|---|---|
| `infra/sw_core/` | rewritten in phase 8 to describe what is on the switch, with import blocks: per-interface bridge ports (the default bridge was kept), the VLAN table from section 2, management on a VLAN 20 interface at 10.0.20.2, services and certificates. Drops the old `ether1` management address and the sfp23 1G pin. Done. |
| `infra/sw_access_poe/` | new stack, written the same way in phase 8. Done. |
| `infra/secrets.sops.yaml` | new passwords for both switches and `sw_access_poe` credentials, and the TrueNAS endpoint `storage-mgmt.lan`. Done. |
| `.mcp.json`, `.codex/config.toml`, `.pi/mcp.json` | replace `MIKROTIK_HOST`, `MIKROTIK_USERNAME` and `MIKROTIK_PASSWORD` with `MIKROTIK_INVENTORY`, a YAML or JSON list of `{title, host, username, password}` for both switches, kept in the mise env (done; the inventory itself lives in `.env`). The UniFi MCP needs no change. |
| `talos/patches/` | kubelet node IP and etcd subnet pins, `bond0.41` per node. Done, applied. |
| `kubernetes/apps/kube-system/cilium/` | `devices` (`bond0.42`, `bond0.41`), L2 announcements on `bond0.42` only. Done, deployed from the branch. |
| every `server: storage.lan` NFS volume | `storage-nfs.lan` (paperless, frigate, the media apps, the kopiur repository). Done, deployed from the branch. |
| `infra/truenas/shares.tf` | export networks: 10.0.41.0/24 only since phase 9 (done, applied) |
| `network.md`, `docs/hardware/inventory.md` | rewrite to match; mark `sw-util` as unused. Done. |

## 12. Later, not part of this bring-up

- **LACP on the NAS and node bonds, with the node onboard NICs as fallback.** Change
  the host's bond to 802.3ad first, then turn its two `sw-core` ports into an
  802.3ad bond. A Linux LACP bond with no partner still passes traffic on one
  link, while the reverse order can cut the host off. In the same change the
  node onboard 1G NICs join their bonds as a fallback through UDM ports 2-3,
  tagged like the node's `sw-core` ports, so a node survives `sw-core`
  rebooting or its 10G card failing. With `adSelect: bandwidth` the bond should
  use the 10G pair whenever it is up and return to it by itself. This waits for
  LACP because an active-backup bond cannot do that on Talos: the v1.14
  `BondConfig` has no `primary` setting, so after a failover it stays on the 1G
  port. The node fallback also needs VLAN 41 on the UDM as a layer 2 only
  network (no gateway, no DHCP) on ports 2-3 and 11, so NFS works over it. Not
  tested: that an 802.3ad bond falls back to a lone port that has no LACP
  partner. The NAS bond needs the same check when it moves from failover to
  LACP.
- **Jumbo frames on VLAN 41.** Worth doing before Ceph, not for NFS alone.
  Raise the L2 MTU on `sw-core` sfp1-10, set the bonds and the VLAN 41
  interfaces to 9000, keep VLAN 42 at 1500, and confirm Cilium still uses 1500
  for pods. If the onboard fallback exists by then, its path through the UDM
  needs jumbo frames too.
- **Ceph.** Needs three monitors for quorum, so it is not viable on two nodes.
  `sw-core` sfp7-10 are reserved for more. Run Rook with host networking and
  both the public and cluster address ranges set to 10.0.41.0/24. Rook's
  control pods then reach the monitors through the node. If that proves
  awkward, the fallback is the classic split: public network on 10.0.42.0/24,
  where every pod can already reach node addresses, and only replication on
  10.0.41.0/24.
- **Home Assistant's UniFi integration.** It talks to the controller on the
  UDM, which the Servers zone cannot reach under section 6. It stays broken
  after phase 6 until a policy allows 10.0.40.31 to the Gateway on TCP 443.
- **Guest Wi-Fi.** VLAN 50 is reserved.
- **Access points.** ap-downstairs covers the house from `sw-access-poe`
  ether1, with ap-upstairs meshed to it until ethernet reaches upstairs. Then
  ap-upstairs moves to its wire and meshing can be turned off. For new APs, both the U7 In-Wall and the U7 Pro Wall
  run on the CRS328's PoE+ and link at 1G there. The In-Wall has no 6 GHz and
  adds two switch ports. The Pro Wall adds 6 GHz. Keep the U7 Pro XG, and
  replace the UAP-AC-Lite first.
- **sw-util.** Dropped from this plan while it is unused. If it comes back, it
  takes a 1G uplink from a CRS328 port; its 2.5G ports only help between
  devices plugged into it.
- **Routing on the switches.** Both can route between VLANs in hardware
  (`sw-core` on its 98DX8332 chip, `sw-access-poe` on its 98DX3236). It is left
  off for three reasons:
  - Packets routed in hardware skip the firewall, and the firewall design
    depends on a stateful one: Trusted may open connections to IoT, IoT may not
    open them to Trusted. Switch ACLs are stateless and cannot express that.
  - The middle path is weak. `sw-core` can hand established connections to
    hardware (FastTrack, about 2,000 of them per MikroTik's table) while its
    small CPU handles everything else. `sw-access-poe` cannot do that at all.
  - A VLAN whose gateway moves to a switch also moves its DHCP, its `.lan`
    name registration (Frigate finds cameras by those names) and its mDNS
    reflection off the UDM.

  With VLAN 41 in place, the heavy traffic left on the router is Trusted to
  the NAS and to the cluster VIPs. Measure before changing anything: iperf3
  from a 10G client on VLAN 10 to the NAS on VLAN 40 (there are no 10G
  desktops for now, so this waits until there is one). If the UDM holds it
  back, the small fix is a NAS address on VLAN 10. The large one is `sw-core`
  as gateway for 10, 40 and 42 over a transit VLAN, with the UDM keeping IoT,
  Cameras, Management and the internet.

## 13. Not verified

- That a device on Trusted that is not an admin device is kept out: a phone
  on `hello world` opening the UDM's UI, the JetKVM or `sw-core`'s admin page
  should time out. Every check in phase 6 ran from the admin laptop or from a
  pod, so this was not tried.
- That an IoT device off the allowlist has no internet. The policies are in
  place; no such device was observed trying.
- Teleport under the new zones. No Teleport client was connected; WireGuard
  was checked on 2026-12-17.
- Whether the media players Home Assistant shows as unavailable (the Denon
  receiver, two speakers, two TVs) were already offline before phase 6. No
  baseline was taken for them.
- Why ap-downstairs hangs when a network is deleted (section 9). Seen twice on
  firmware 8.8.14; the cause is not known.
- That UDM port 4 hands a laptop a 10.0.20.x lease. The port is set and
  active, and nothing has been plugged into it yet.
- That the MikroTik MCP's safe mode rolls a change back when the session is
  cut off. In phase 3 it held across separate tool calls and committed
  cleanly, but the rollback itself was never triggered. The scheduler job
  covers the VLAN filtering flip either way.
- That a wall-drop port on `sw-access-poe` hands out a Trusted lease. Nothing
  has been plugged into ether17-20 yet.
- Whether the UAP-AC-Lite needs 24V passive PoE, and that the CRS328 will
  supply it on an auto port.
- Which of Rook's pods need the Ceph public network. The Rook docs do not
  spell it out. A pod does reach 10.0.41.x through the node.
- That UniFi private pre-shared keys work on `thingernet` as planned (WPA2, a
  key per VLAN) and that the 2.4 GHz cameras join with them.
- The ISP line speed. The handoff is a 1G link with a public IPv4
  address on the UDM, so anything above 1G needs a faster module on port 10.
  Also still open: the rack location, the number of wall drops, and where APs
  go once the attic has ethernet.

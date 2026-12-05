# Lighting network: ASUS RT-BE3600

Setup notes from 2026-12-04. The goal is reliable local QLC+ control without requiring internet access.

## Hardware and topology

The Lotekoo USB Wi-Fi adapter on the Raspberry Pi 2 was not providing adequate Wi-Fi coverage. Replace the Pi-hosted access point with an ASUS RT-BE3600 (BE3600 dual-band Wi-Fi 7 router), and connect the Pi by Ethernet to an ASUS LAN port. Phones and laptops connect to the ASUS Wi-Fi.

```text
Phones / laptops --- Wi-Fi --- ASUS RT-BE3600 --- LAN Ethernet --- Raspberry Pi --- USB DMX --- Lights
```

## Standalone router setup

In the ASUS setup wizard:

1. Select **Wireless router mode (Default)**.
2. Select **2.5G WAN** as the WAN port.
3. Select **Automatic IP** for the WAN connection type; leave **DHCP Option** unchecked.
4. Leave the WAN cable disconnected for standalone/offline operation.
5. Configure the lighting Wi-Fi network and a strong password. The intended SSID is `Shoestring-lights`; WPA2/WPA3-Personal was recommended for compatibility.
6. Connect the Pi to a LAN port, not the designated WAN port. The Lotekoo adapter is not required for this topology.

| Setting | Value |
| --- | --- |
| ASUS LAN/admin address | `192.168.50.1` |
| LAN subnet | `192.168.50.0/24` |
| Pi hostname | `shoestring` |
| Pi Ethernet address | `192.168.50.205` |
| QLC+ web port | `9999` |
| Pi SSH username | `lights` |

The Pi Ethernet IP and successful SSH connection to it were verified. The router was answering DNS at `192.168.50.1`. The exact DHCP lease/reservation settings and Wi-Fi security configuration were not independently verified.

### Keeping the Pi at .205

Prefer an ASUS DHCP reservation if the Pi should remain a DHCP client: **LAN > DHCP Server > Enable Manual Assignment**, select the Pi Ethernet MAC address and reserve `192.168.50.205`. Renew the lease or reconnect afterward.

Alternatively, configure a static address on the Pi and exclude it from the router's DHCP pool (for example, use `192.168.50.2` through `192.168.50.200`). Do not assume the Pi has already been configured statically just because it currently has .205.

Inspect the existing connection before making changes:

```bash
nmcli connection show
nmcli connection show "Wired connection 1"
ip -br -4 addr
```

If using a static address with the standalone ASUS as gateway, the proposed commands were:

```bash
sudo nmcli connection modify "Wired connection 1" \
  ipv4.method manual \
  ipv4.addresses 192.168.50.205/24 \
  ipv4.gateway 192.168.50.1 \
  ipv4.dns 192.168.50.1
sudo reboot
```

Adjust the connection name if needed. This can interrupt SSH; only use these settings on the matching subnet. The gateway/DNS fields are optional for a strictly offline Pi.

## Access and validation

- QLC+: http://192.168.50.205:9999
- Preferred hostname URL: http://shoestring.local:9999 (requires working name resolution).
- SSH: `ssh lights@192.168.50.205` or, once hostname resolution works, `ssh lights@shoestring.local`.

On the Pi:

```bash
ip -br -4 addr
nmcli connection show --active
sudo systemctl status avahi-daemon
sudo journalctl -u avahi-daemon -n 30
```

Verified: Ethernet was UP at `192.168.50.205/24`; only Ethernet and loopback NetworkManager connections were active. No `10.0.0.1` mapping was found in /etc/hosts or /etc/avahi, and /etc/dnsmasq* did not exist at the time of the check.

## Troubleshooting: shoestring.local resolves to 10.0.0.1

Observed on Windows: `ping shoestring.local` resolves to `10.0.0.1` and times out. SSH to the Pi at .205 works. Flushing Windows DNS did not change the result.

```text
> nslookup shoestring.local
Server:  UnKnown
Address:  192.168.50.1

Non-authoritative answer:
Name:    shoestring.local
Address:  10.0.0.1
```

This demonstrates that the ASUS DNS server is returning an incorrect conventional DNS response; it does not by itself establish whether mDNS works. The leading suspected cause is ASUS WAN-down browser redirection when the WAN is disconnected.

Proposed fix (not yet confirmed on this router/firmware):

1. Open the ASUS administration page at http://192.168.50.1.
2. Go to **Administration > System**.
3. If available, set **Enable WAN down browser redirect notice** to **No** and apply.
4. On Windows, run `ipconfig /flushdns` and then `ping shoestring.local`. Verify the address is .205.

A conventional `nslookup` may return no record after the fix; that is acceptable if mDNS resolves the hostname correctly. If it still fails, check that AP isolation is disabled, restart Avahi and check its Ethernet registration, and capture mDNS packets on the Pi while querying from a client:

```bash
sudo systemctl restart avahi-daemon
sudo tcpdump -ni eth0 udp port 5353
```

Temporarily disabling IGMP snooping was also suggested as a diagnostic, not a verified requirement. Use the numeric IP for lighting control until hostname resolution is reliable.

## Optional: prevent the offline lighting network from taking over laptop internet routing

The goal is for a laptop with another internet-capable interface to retain that internet route. In stock ASUS DHCP settings, leaving the default gateway field blank normally advertises the router itself. No verified stock-firmware setting to omit gateway advertisements was established.

An alternative was proposed but **not implemented or tested**: keep the ASUS in standalone router mode, assign the Pi a static .205 address, disable ASUS DHCP (and IPv6 if unnecessary), and run a single DHCP server on the Pi with dnsmasq. Example dedicated configuration:

```ini
interface=eth0
bind-interfaces
dhcp-range=192.168.50.10,192.168.50.200,255.255.255.0,24h
dhcp-option=option:router
dhcp-option=option:dns-server
```

The empty options suppress default IPv4 gateway and DNS advertisements. Check existing DHCP services first; install and configure dnsmasq before switching over, but do not run competing DHCP servers. Never enable this DHCP server on a shared venue LAN. Reconnect clients after the change and verify their routes and DNS settings. This design also allows an Android app using DHCP-server discovery to identify the Pi rather than the ASUS, although client behavior must be tested.

## Alternative: venue-provided internet

If the ASUS is connected to the venue's existing network in AP mode, the upstream router generally provides DHCP and internet access. Its subnet may be different and the ASUS management IP may change. A Pi static address from the standalone subnet would not automatically work on a different subnet. Verify upstream leases and avoid running a second DHCP server. AP mode is a separate configuration from the standalone procedure above; it is not a confirmed final deployment state here.

## Security and operational notes

Keep the lighting network password and router administrator credentials out of source control. Do not expose QLC+ or SSH through WAN port forwarding. Before a performance, test control from each intended client and verify that disconnecting internet does not interrupt local lighting control.

# Dead-city watchdog — design

2026-11-28 · small change · approach chosen by Nick: **1 (watchdog in the menu-bar app)**

## Why

On 2026-11-28 both Detroit relays (us-det-wg-001/002) stopped answering: no
WireGuard handshake, no ping, no TCP, even with Mullvad off. Mullvad sat in
"Connecting" forever, cycling UDP → LWO → Shadowsocks → UDP-over-TCP, and its
firewall blocks all traffic while connecting, so the Mac had no internet until
Nick disconnected by hand. It happened repeatedly.

## Goal

When Mullvad is stuck connecting to a dead city, the app:

1. stops Mullvad (`mullvad disconnect`) so the internet comes back;
2. greys that city out, unselectable, in every Fastest list;
3. leaves Mullvad off until Nick picks a different city;
4. quietly re-enables the city once its relay answers again.

## Non-goals / anti-goals

- No extra network chatter: rechecks must be tiny and rare (Nick: "don't ping
  it too often… I don't want it interrupting my network or causing a lot of
  excess traffic").
- Never mark a city down because *Nick's own* network is down.
- Never touch split tunnelling, the relay constraint, or Tailscale to do this.
- Not a per-relay feature: the lists are cities, and Mullvad picks the relay.

## Approaches considered

1. **Watchdog in the menu-bar app (chosen).** The existing status poll spots
   "Connecting to city X for ≥ 15 s", disconnects, records X as down, greys it.
   One place to change, and it reuses the poll and city lists. Catches connects
   from a city click, the status row, or Mullvad's own app. Only works while the
   app runs (it always does).
2. **Watchdog in the DNS watcher script.** Event-driven via `mullvad status
   listen`, but splits the feature across shell and Swift and gives the
   watcher a second duty (its notes say DNS is its only duty).
3. **Ping before connecting.** Cheap, but misses connects from the status row
   and Mullvad's app, and ping ≠ WireGuard handshake. Not added.

## Design

**Detection.** Each poll, if `mullvad status` is Connecting and the relay
constraint (`mullvad relay get` → `Location: city det, us`) is a single city,
remember when that streak started. At ≥ 15 s continuous Connecting to the same
city → trigger. Skipped while a throughput measurement runs (it moves relays
on purpose) and when the constraint is a country or custom list (Mullvad
rotates cities itself there). *(my calls)*

**Verify before blaming the city.** After `mullvad disconnect`: one ping to the
city's relay IP and one to a control (the fastest other candidate city).
- target fails, control answers → mark the city down; Mullvad stays off.
- both fail → it's Nick's network, not the city: don't mark, don't reconnect,
  and don't re-trigger for that city for 2 minutes. *(my call)*
- target answers → not marked; same 2-minute hold-off (the relay may be up but
  rejecting WireGuard, so don't loop).

**Down list.** `~/Library/Application Support/VPNDNSMenuBar/down-cities.json`:
`cc`, `cityCode`, relay IP (from the status line's `Relay: … (IP:port/…)`, or
the candidate's IP), `since`. It persists across restarts.

**Menu.**
- Every Fastest-list row for a down city is disabled and reads
  `Detroit, MI — down` (grey, like other unclickable rows). Its rank position
  is unchanged.
- When Mullvad's persisted selection is a down city, the Mullvad status row is
  disabled and its detail reads `Detroit, MI down — pick another city`.
  Picking any other city connects normally and re-enables the row.

**Recheck (option B).** Only while the down list is non-empty: every
10 minutes, one ICMP echo (`/sbin/ping -c1 -t2`, ~64 bytes) per down city's
relay IP. Answer → remove it from the list, row re-enabled. Skipped while
Mullvad is Connecting or a measurement runs. When Mullvad is connected the
ping goes through the tunnel; good enough, and a false recovery costs at most
another 15 s before the watchdog catches it again. No pings at all when nothing
is down.

## Left to the builder

- Where the state machine lives (VPNDNSCore, so it's unit-testable with an
  injected clock and ping results; main.swift only wires it to the poll).
- Reading the relay constraint: once per poll while Connecting, not every poll.
- README "The menu" section and CHANGELOG/version bump per the Menumon release
  rules.

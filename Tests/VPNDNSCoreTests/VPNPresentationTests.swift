// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import XCTest
@testable import VPNDNSCore

final class VPNPresentationTests: XCTestCase {
    func testDotColor() {
        XCTAssertEqual(dotColor(for: .connected), .green)
        XCTAssertEqual(dotColor(for: .connecting), .orange)
        XCTAssertEqual(dotColor(for: .blocked), .red)
        XCTAssertEqual(dotColor(for: .off), .grey)
    }
    // The three status rows share one shape: a dot, a name, whatever detail
    // that row has, and the state as the last word. They sit under
    // "Mullvad"/"Tailscale" group headers, so the name is the thing itself
    // rather than the product.
    func testStatusRowLabelShape() {
        XCTAssertEqual(statusRowLabel(name: "Connection", detail: "us-bos-wg-001", state: "ON"),
                       "Connection — us-bos-wg-001 · ON")
        // No detail: the row is just the name and the state, never a dangling dash.
        XCTAssertEqual(statusRowLabel(name: "MagicDNS", detail: nil, state: "OFF"), "MagicDNS · OFF")
        XCTAssertEqual(statusRowLabel(name: "Connection", detail: "", state: "ON"), "Connection · ON")
    }

    // `mullvad status` prints the visible location country first, then the
    // relay's city in Mullvad's own spelling ("New York, NY"), then the IPs.
    // The menu wants the place a person would say: city first, no IPs.
    func testPlaceNameFromVisibleLocation() {
        XCTAssertEqual(placeName(fromVisibleLocation: "Colombia, Bogota. IPv4: 154.47.16.56"), "Bogota, Colombia")
        XCTAssertEqual(placeName(fromVisibleLocation: "USA, New York, NY. IPv4: 1.2.3.4"), "New York, NY, USA")
        XCTAssertEqual(placeName(fromVisibleLocation: "Australia, Perth. IPv4: 1.2.3.4"), "Perth, Australia")
        XCTAssertEqual(placeName(fromVisibleLocation: "USA, Boston, MA. IPv4: 1.2.3.4, IPv6: 2001:db8::1"),
                       "Boston, MA, USA")
        // No IPv4: the IPv6 follows a comma, not a full stop.
        XCTAssertEqual(placeName(fromVisibleLocation: "UK, London, IPv6: 2001:db8::1"), "London, UK")
        // Only a country is known: that is the whole place.
        XCTAssertEqual(placeName(fromVisibleLocation: "Sweden. IPv4: 1.2.3.4"), "Sweden")
        XCTAssertEqual(placeName(fromVisibleLocation: "Sweden"), "Sweden")
        XCTAssertNil(placeName(fromVisibleLocation: ""))
    }

    func testMullvadRowLabel() {
        // Connected: the place by name, with the relay that serves it.
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .connected, relay: "us-nyc-wg-001",
                                          location: "USA, New York, NY. IPv4: 1.2.3.4")),
            "Connection — New York, NY, USA (us-nyc-wg-001) · ON"
        )
        // Either half alone still says what it can.
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .connected, relay: "us-bos-wg-001", location: nil)),
            "Connection — us-bos-wg-001 · ON"
        )
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .connected, relay: nil,
                                          location: "Colombia, Bogota. IPv4: 154.47.16.56")),
            "Connection — Bogota, Colombia · ON"
        )
        // Off with a remembered location: the location is still worth showing,
        // but the state is what the row ends on.
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .off, relay: nil, location: "United States")),
            "Connection — United States · OFF"
        )
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .off, relay: nil, location: nil)),
            "Connection · OFF"
        )
        // In-between states say what they are rather than pretending to be binary.
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .connecting, relay: nil, location: "Sweden")),
            "Connection — Sweden · CONNECTING"
        )
        XCTAssertEqual(
            mullvadRowLabel(MullvadStatus(state: .blocked, relay: nil, location: nil)),
            "Connection · BLOCKED"
        )
    }

    func testTailscaleRowLabel() {
        XCTAssertEqual(tailscaleRowLabel("Running"), "Connection · ON")
        XCTAssertEqual(tailscaleRowLabel("Stopped"), "Connection · OFF")
        // A backend state that is neither is the detail, so the row explains
        // why it is off rather than just saying so.
        XCTAssertEqual(tailscaleRowLabel("NeedsLogin"), "Connection — needs login · OFF")
        XCTAssertEqual(tailscaleRowLabel("Starting"), "Connection — starting · OFF")
        // A stalled Tailscale keeps its last state and says it isn't answering.
        XCTAssertEqual(tailscaleRowLabel("Running", responding: false),
                       "Connection — not responding · ON")
    }

    func testAcceptDNSLabel() {
        XCTAssertEqual(acceptDNSLabel(true), "MagicDNS — accept-dns · ON")
        XCTAssertEqual(acceptDNSLabel(false), "MagicDNS — accept-dns · OFF")
    }

    func testOtherLabels() {
        XCTAssertEqual(tailscaleColor("Running"), .green)
        XCTAssertEqual(tailscaleColor("Stopped"), .grey)
    }

    func testAcceptDNSDotColor() {
        // Cyan, not green: the body is green whenever a VPN is up.
        XCTAssertEqual(acceptDNSDotColor(true), .cyan)
        XCTAssertEqual(acceptDNSDotColor(false), .grey)
    }

    // Off connects (to Mullvad's own persisted relay selection); any live or
    // in-flight state disconnects.
    func testMullvadToggle() {
        XCTAssertEqual(mullvadToggle(.off), .connect)
        XCTAssertEqual(mullvadToggle(.connected), .disconnect)
        XCTAssertEqual(mullvadToggle(.connecting), .disconnect)
        XCTAssertEqual(mullvadToggle(.disconnecting), .disconnect)
        XCTAssertEqual(mullvadToggle(.blocked), .disconnect)
    }

    // The menu-bar dot combines both states: blue when Tailscale is the active
    // path (Mullvad off + Tailscale running); Mullvad states otherwise win.
    func testDotBlueWhenTailscaleRunningAndMullvadOff() {
        XCTAssertEqual(dotColor(mullvad: .off, tailscaleRunning: true), .blue)
    }
    func testMullvadStateWinsOverTailscaleRunning() {
        XCTAssertEqual(dotColor(mullvad: .connected, tailscaleRunning: true), .green)
        XCTAssertEqual(dotColor(mullvad: .connecting, tailscaleRunning: true), .orange)
        XCTAssertEqual(dotColor(mullvad: .blocked, tailscaleRunning: true), .red)
    }
    func testGreyWhenMullvadOffAndTailscaleNotRunning() {
        XCTAssertEqual(dotColor(mullvad: .off, tailscaleRunning: false), .grey)
    }
    func testTailscaleToggleDecision() {
        XCTAssertEqual(tailscaleToggle("Running"), .down)
        XCTAssertEqual(tailscaleToggle("Stopped"), .up)
        XCTAssertEqual(tailscaleToggle("NeedsLogin"), .up)
        XCTAssertEqual(tailscaleToggle("Unknown"), .up)
    }

    func testMullvadDownRowLabel() {
        XCTAssertEqual(mullvadDownRowLabel(cityName: "Detroit, MI"),
                       "Connection — Detroit, MI down — pick another city · OFF")
    }
}

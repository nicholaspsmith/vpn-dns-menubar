// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import XCTest
@testable import VPNDNSCore

private let detKey = CityKey(cc: "us", cityCode: "det")
private let atlKey = CityKey(cc: "us", cityCode: "atl")
private let noRelayStatus =
    "Blocked: Failure to generate tunnel parameters: Failure to select a matching tunnel relay\n"

private func t(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: s) }

/// A city Mullvad no longer lists: it goes straight to Blocked, never Connecting.
final class DeadCityNoRelayTests: XCTestCase {
    func testStatusNoMatchingRelayIsFlagged() {
        let s = parseMullvadStatus(noRelayStatus)
        XCTAssertEqual(s.state, .blocked)
        XCTAssertTrue(s.noRelay)
    }

    func testOtherBlockedIsNotNoRelay() {
        XCTAssertFalse(parseMullvadStatus("Blocked: Account is out of time\n").noRelay)
        XCTAssertFalse(parseMullvadStatus("Connecting to us-atl-wg-001\n").noRelay)
    }

    func testNoRelayBlockFiresAtOnceAndOnlyOnce() {
        var w = DeadCityWatchdog()
        XCTAssertEqual(w.observe(state: .blocked, constraint: .city(detKey), now: t(0),
                                 measuring: false, noRelay: true), detKey)
        XCTAssertNil(w.observe(state: .blocked, constraint: .city(detKey), now: t(5),
                               measuring: false, noRelay: true))
    }

    func testOtherBlockedNeverFires() {
        var w = DeadCityWatchdog()
        XCTAssertNil(w.observe(state: .blocked, constraint: .city(detKey), now: t(0), measuring: false))
        XCTAssertNil(w.observe(state: .blocked, constraint: .city(detKey), now: t(60), measuring: false))
    }

    func testNoRelayBlockIgnoredForCountryConstraint() {
        var w = DeadCityWatchdog()
        XCTAssertNil(w.observe(state: .blocked, constraint: .other, now: t(0),
                               measuring: false, noRelay: true))
    }

    func testMarkGoneMarksDownAndDefersRecheck() {
        var w = DeadCityWatchdog()
        XCTAssertEqual(w.markGone(detKey, now: t(0)), .markDown)
        XCTAssertFalse(w.recheckDue(now: t(10), state: .off, measuring: false, hasDown: true))
        XCTAssertTrue(w.recheckDue(now: t(600), state: .off, measuring: false, hasDown: true))
    }

    func testRelayListCities() {
        let list = """
        Canada (ca)
        \tToronto, ON (tor) @ 43.6N, -79.4W
        \t\tca-tor-wg-001 (198.51.100.1, 2001:db8::1) - hosted by M247 (rented)
        USA (us)
        \tAtlanta, GA (atl) @ 33.75375°N, -84.38633°W
        \t\tus-atl-wg-001 (192.0.2.10, 2001:db8::2) - hosted by DataPacket (rented)
        """
        XCTAssertEqual(relayListCities(list),
                       [CityKey(cc: "ca", cityCode: "tor"), atlKey])
    }
}

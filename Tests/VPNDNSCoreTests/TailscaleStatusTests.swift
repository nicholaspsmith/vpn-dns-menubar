// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import XCTest
@testable import VPNDNSCore

final class TailscaleStatusTests: XCTestCase {
    func testBackendState() {
        XCTAssertEqual(parseTailscaleBackend("{\n  \"BackendState\": \"Stopped\",\n}"), "Stopped")
        XCTAssertEqual(parseTailscaleBackend("  \"BackendState\": \"Running\","), "Running")
        XCTAssertEqual(parseTailscaleBackend("{}"), "Unknown")
    }
    func testCorpDNS() {
        XCTAssertTrue(parseCorpDNS("\t\"CorpDNS\": true,"))
        XCTAssertFalse(parseCorpDNS("\t\"CorpDNS\": false,"))
        XCTAssertFalse(parseCorpDNS("{}"))
    }

    // Tailscale's backend can stall for ~35s after a network change (Mullvad
    // disconnecting), and every CLI call hangs with it. A call that gives no
    // answer keeps the last reading instead of turning Tailscale "off".
    func testNoAnswerKeepsLastReading() {
        let up = TailscaleReading(backend: "Running", corpDNS: false, responding: true)
        XCTAssertEqual(nextTailscaleReading(up, status: nil, prefs: nil),
                       TailscaleReading(backend: "Running", corpDNS: false, responding: false))
    }
    func testAnswerReplacesReading() {
        let stale = TailscaleReading(backend: "Running", corpDNS: false, responding: false)
        XCTAssertEqual(nextTailscaleReading(stale, status: "\"BackendState\": \"Stopped\",",
                                            prefs: "\"CorpDNS\": true,"),
                       TailscaleReading(backend: "Stopped", corpDNS: true, responding: true))
    }
    func testPrefsNoAnswerKeepsLastCorpDNS() {
        let up = TailscaleReading(backend: "Running", corpDNS: true, responding: true)
        XCTAssertEqual(nextTailscaleReading(up, status: "\"BackendState\": \"Running\",", prefs: nil),
                       TailscaleReading(backend: "Running", corpDNS: true, responding: false))
    }
}

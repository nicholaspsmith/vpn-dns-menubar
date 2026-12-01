// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import XCTest
@testable import VPNDNSCore

private let detKey = CityKey(cc: "us", cityCode: "det")
private let atlKey = CityKey(cc: "us", cityCode: "atl")

private func t(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: s) }

final class DeadCityWatchdogTests: XCTestCase {
    func testFiresOnceAfter15sConnecting() {
        var w = DeadCityWatchdog()
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(0), measuring: false))
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(14), measuring: false))
        XCTAssertEqual(w.observe(state: .connecting, constraint: .city(detKey), now: t(15), measuring: false), detKey)
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(20), measuring: false))
    }

    func testSwitchingCityRestartsStreak() {
        var w = DeadCityWatchdog()
        _ = w.observe(state: .connecting, constraint: .city(detKey), now: t(0), measuring: false)
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(atlKey), now: t(10), measuring: false))
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(atlKey), now: t(24), measuring: false))
        XCTAssertEqual(w.observe(state: .connecting, constraint: .city(atlKey), now: t(25), measuring: false), atlKey)
    }

    func testConnectedResetsStreak() {
        var w = DeadCityWatchdog()
        _ = w.observe(state: .connecting, constraint: .city(detKey), now: t(0), measuring: false)
        _ = w.observe(state: .connected, constraint: .city(detKey), now: t(5), measuring: false)
        _ = w.observe(state: .connecting, constraint: .city(detKey), now: t(6), measuring: false)
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(20), measuring: false))
        XCTAssertEqual(w.observe(state: .connecting, constraint: .city(detKey), now: t(21), measuring: false), detKey)
    }

    func testNonCityConstraintNeverFires() {
        var w = DeadCityWatchdog()
        for s in stride(from: 0.0, through: 60, by: 5) {
            XCTAssertNil(w.observe(state: .connecting, constraint: .other, now: t(s), measuring: false))
        }
    }

    func testMeasuringSuppressesTrigger() {
        var w = DeadCityWatchdog()
        for s in stride(from: 0.0, through: 60, by: 5) {
            XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(s), measuring: true))
        }
    }

    func testMarkDownWhenOnlyTargetFails() {
        var w = DeadCityWatchdog()
        XCTAssertEqual(w.verify(detKey, targetAnswered: false, controlAnswered: true, now: t(15)), .markDown)
    }

    func testBothPingsFailIsNetworkNotCity() {
        var w = DeadCityWatchdog()
        XCTAssertEqual(w.verify(detKey, targetAnswered: false, controlAnswered: false, now: t(15)), .networkDown)
        _ = w.observe(state: .connecting, constraint: .city(detKey), now: t(16), measuring: false)
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(130), measuring: false))
    }

    func testHoldOffEndsAfterTwoMinutes() {
        var w = DeadCityWatchdog()
        _ = w.verify(detKey, targetAnswered: false, controlAnswered: false, now: t(15))
        _ = w.observe(state: .connecting, constraint: .city(detKey), now: t(135), measuring: false)
        XCTAssertEqual(w.observe(state: .connecting, constraint: .city(detKey), now: t(150), measuring: false), detKey)
    }

    func testRelayAnswersStartsHoldOff() {
        var w = DeadCityWatchdog()
        XCTAssertEqual(w.verify(detKey, targetAnswered: true, controlAnswered: true, now: t(15)), .relayAnswers)
        _ = w.observe(state: .connecting, constraint: .city(detKey), now: t(16), measuring: false)
        XCTAssertNil(w.observe(state: .connecting, constraint: .city(detKey), now: t(130), measuring: false))
    }

    func testRecheckEvery10Minutes() {
        var w = DeadCityWatchdog()
        _ = w.verify(detKey, targetAnswered: false, controlAnswered: true, now: t(0))
        XCTAssertFalse(w.recheckDue(now: t(599), state: .off, measuring: false, hasDown: true))
        XCTAssertTrue(w.recheckDue(now: t(600), state: .off, measuring: false, hasDown: true))
        XCTAssertFalse(w.recheckDue(now: t(601), state: .off, measuring: false, hasDown: true))
    }

    func testNoRecheckWhenNothingDown() {
        var w = DeadCityWatchdog()
        XCTAssertFalse(w.recheckDue(now: t(0), state: .off, measuring: false, hasDown: false))
    }

    func testRecheckSkippedWhileMeasuringOrConnecting() {
        var w = DeadCityWatchdog()
        XCTAssertFalse(w.recheckDue(now: t(0), state: .off, measuring: true, hasDown: true))
        XCTAssertFalse(w.recheckDue(now: t(0), state: .connecting, measuring: false, hasDown: true))
    }

    func testRecheckDueAtLaunchWithPersistedList() {
        var w = DeadCityWatchdog()
        XCTAssertTrue(w.recheckDue(now: t(0), state: .off, measuring: false, hasDown: true))
    }
}

final class WatchdogVerdictTests: XCTestCase {
    // The watchdog disconnected Mullvad itself; unless the city is dead it
    // must put the connection back rather than leave Nick unprotected.
    func testOnlyMarkDownLeavesMullvadOff() {
        XCTAssertFalse(WatchdogVerdict.markDown.reconnects)
        XCTAssertTrue(WatchdogVerdict.networkDown.reconnects)
        XCTAssertTrue(WatchdogVerdict.relayAnswers.reconnects)
    }
}

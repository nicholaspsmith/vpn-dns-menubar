// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import XCTest
@testable import VPNDNSCore

private let detKey = CityKey(cc: "us", cityCode: "det")
private let det = DownCity(key: detKey, name: "Detroit, MI",
                           ip: "185.141.119.131", since: Date(timeIntervalSince1970: 1_000))

private func tmpURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("down-cities-\(UUID().uuidString).json")
}

final class DeadCitiesParsingTests: XCTestCase {
    func testParseRelayConstraintCity() {
        let raw = "Generic constraints\n    Location:               city det, us\n    Provider(s):            any\n"
        XCTAssertEqual(parseRelayConstraint(raw), .city(detKey))
    }

    func testParseRelayConstraintNonCity() {
        XCTAssertEqual(parseRelayConstraint("    Location:               country us\n"), .other)
        XCTAssertEqual(parseRelayConstraint("    Location:               custom list No-ID L1\n"), .other)
        XCTAssertEqual(parseRelayConstraint(""), .other)
    }

    func testParseRelayIP() {
        let list = "USA (us)\n\tAtlanta, GA (atl) @ 33.7N\n\t\tus-atl-wg-001 (45.134.140.130, 2a02:6ea0:c122:1::b79f) - hosted by DataPacket (rented)\n"
        XCTAssertEqual(parseRelayIP(hostname: "us-atl-wg-001", relayList: list), "45.134.140.130")
        XCTAssertNil(parseRelayIP(hostname: "us-atl-wg-00", relayList: list))
    }
}

final class DownCityStoreTests: XCTestCase {
    func testStorePersistsAcrossInstances() {
        let url = tmpURL()
        DownCityStore(fileURL: url).mark(det)
        XCTAssertEqual(DownCityStore(fileURL: url).cities, [det])
    }

    func testStoreMarkReplacesSameKey() {
        let s = DownCityStore(fileURL: nil)
        s.mark(det)
        let again = DownCity(key: detKey, name: "Detroit, MI", ip: "185.141.119.161",
                             since: Date(timeIntervalSince1970: 2_000))
        s.mark(again)
        XCTAssertEqual(s.cities, [again])
        XCTAssertEqual(s.city(detKey), again)
    }

    func testStoreClear() {
        let s = DownCityStore(fileURL: tmpURL())
        s.mark(det)
        s.clear(detKey)
        XCTAssertTrue(s.keys.isEmpty)
    }

    func testStoreLoadsCorruptFileAsEmpty() {
        let url = tmpURL()
        try! Data("{nope".utf8).write(to: url)
        XCTAssertTrue(DownCityStore(fileURL: url).cities.isEmpty)
    }

    func testStoreMissingFileIsEmpty() {
        XCTAssertTrue(DownCityStore(fileURL: tmpURL()).cities.isEmpty)
    }
}

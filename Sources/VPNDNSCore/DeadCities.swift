// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import Foundation

/// A Mullvad city: country code + city code, e.g. us / det.
public struct CityKey: Hashable, Codable {
    public let cc: String
    public let cityCode: String
    public init(cc: String, cityCode: String) {
        self.cc = cc
        self.cityCode = cityCode
    }
}

/// Mullvad's persisted relay location: a single city, or anything else
/// (a country, a custom list, any).
public enum RelayConstraint: Equatable {
    case city(CityKey)
    case other
}

/// Parse `mullvad relay get`. Its `Location:` line reads `city det, us` for a
/// single city; every other form is `.other`.
public func parseRelayConstraint(_ raw: String) -> RelayConstraint {
    for line in raw.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("Location:") else { continue }
        let value = trimmed.dropFirst("Location:".count).trimmingCharacters(in: .whitespaces)
        guard value.hasPrefix("city ") else { return .other }
        let parts = value.dropFirst("city ".count).split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return .other }
        return .city(CityKey(cc: parts[1], cityCode: parts[0]))
    }
    return .other
}

/// The IPv4 of `hostname` in `mullvad relay list`, whose relay lines read
/// `us-atl-wg-001 (45.134.140.130, 2a02:…) - hosted by …`.
public func parseRelayIP(hostname: String, relayList: String) -> String? {
    let prefix = hostname + " ("
    for line in relayList.split(separator: "\n") {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix) else { continue }
        let inside = trimmed.dropFirst(prefix.count)
        let ip = inside.prefix { $0 != "," && $0 != ")" }.trimmingCharacters(in: .whitespaces)
        return ip.isEmpty ? nil : ip
    }
    return nil
}

/// Every city in `mullvad relay list`: country lines read `USA (us)`, city
/// lines `\tAtlanta, GA (atl) @ …`.
public func relayListCities(_ relayList: String) -> Set<CityKey> {
    var cities = Set<CityKey>()
    var cc: String?
    func code(_ s: Substring) -> String? {
        guard let open = s.lastIndex(of: "("), let close = s[open...].firstIndex(of: ")") else { return nil }
        let c = s[s.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        return c.isEmpty ? nil : c
    }
    for line in relayList.split(separator: "\n") {
        if !line.hasPrefix("\t") && !line.hasPrefix(" ") {
            cc = code(line[...])
        } else if line.hasPrefix("\t"), !line.hasPrefix("\t\t"),
                  let at = line.range(of: " @ "), let cc, let city = code(line[..<at.lowerBound]) {
            cities.insert(CityKey(cc: cc, cityCode: city))
        }
    }
    return cities
}

/// A city the watchdog found dead: what to show, and the relay IP to recheck.
public struct DownCity: Codable, Equatable {
    public let key: CityKey
    public let name: String
    public let ip: String
    public let since: Date
    public init(key: CityKey, name: String, ip: String, since: Date) {
        self.key = key
        self.name = name
        self.ip = ip
        self.since = since
    }
}

/// The down list, persisted as JSON after every change. A missing or
/// unreadable file loads as empty. `fileURL == nil` keeps it in memory only.
public final class DownCityStore {
    public private(set) var cities: [DownCity]
    private let fileURL: URL?

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let url = fileURL, let data = try? Data(contentsOf: url),
           let loaded = try? Self.decoder.decode([DownCity].self, from: data) {
            cities = loaded
        } else {
            cities = []
        }
    }

    public var keys: Set<CityKey> { Set(cities.map(\.key)) }

    public func city(_ key: CityKey) -> DownCity? {
        cities.first { $0.key == key }
    }

    public func mark(_ c: DownCity) {
        cities.removeAll { $0.key == c.key }
        cities.append(c)
        save()
    }

    public func clear(_ key: CityKey) {
        cities.removeAll { $0.key == key }
        save()
    }

    private func save() {
        guard let url = fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(cities) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// What the two verification pings say about a city the watchdog fired on.
public enum WatchdogVerdict: Equatable {
    /// The city's relay is silent while another city answers: grey it out.
    case markDown
    /// Nothing answers: Nick's own network is down, not the city.
    case networkDown
    /// The relay answers ping (it may still refuse WireGuard): not marked.
    case relayAnswers

    /// The watchdog disconnected Mullvad itself, so unless the city is dead
    /// it reconnects rather than leave the Mac unprotected. The hold-off
    /// keeps that from looping.
    public var reconnects: Bool { self != .markDown }
}

/// Spots Mullvad stuck connecting to one city, and paces the rechecks of
/// down cities. Pure and clock-injected; the app runs the side effects.
public struct DeadCityWatchdog {
    /// Continuous Connecting to the same city before the watchdog fires.
    public static let stuckAfter: TimeInterval = 15
    /// After a verdict other than `.markDown`, leave that city alone this long.
    public static let holdOff: TimeInterval = 120
    /// One ping per down city this often, only while any city is down.
    public static let recheckEvery: TimeInterval = 600

    private var streak: (key: CityKey, since: Date, fired: Bool)?
    private var holdUntil: [CityKey: Date] = [:]
    private var lastRecheck: Date?

    public init() {}

    /// Feed one poll. Returns the city to disconnect and verify, once per
    /// streak, when it has been Connecting to the same single city for
    /// `stuckAfter`, or at once when Mullvad is Blocked because no relay
    /// matches that city (`noRelay`).
    public mutating func observe(state: MullvadState, constraint: RelayConstraint,
                                 now: Date, measuring: Bool, noRelay: Bool = false) -> CityKey? {
        let gone = state == .blocked && noRelay
        guard state == .connecting || gone, !measuring, case .city(let key) = constraint else {
            streak = nil
            return nil
        }
        if gone {
            if let s = streak, s.key == key, s.fired { return nil }
            streak = (key, now, true)
            return key
        }
        if let until = holdUntil[key], now < until {
            streak = nil
            return nil
        }
        guard let s = streak, s.key == key else {
            streak = (key, now, false)
            return nil
        }
        guard !s.fired, now.timeIntervalSince(s.since) >= Self.stuckAfter else { return nil }
        streak = (key, s.since, true)
        return key
    }

    /// Record the verification pings' result for `key`.
    public mutating func verify(_ key: CityKey, targetAnswered: Bool, controlAnswered: Bool,
                                now: Date) -> WatchdogVerdict {
        if !targetAnswered && controlAnswered {
            lastRecheck = now
            return .markDown
        }
        holdUntil[key] = now.addingTimeInterval(Self.holdOff)
        return targetAnswered ? .relayAnswers : .networkDown
    }

    /// Mullvad lists no relay for `key`: down without pinging.
    public mutating func markGone(_ key: CityKey, now: Date) -> WatchdogVerdict {
        lastRecheck = now
        return .markDown
    }

    /// True when the down cities should be pinged now; marks the recheck done.
    public mutating func recheckDue(now: Date, state: MullvadState, measuring: Bool,
                                    hasDown: Bool) -> Bool {
        guard hasDown, state != .connecting, !measuring else { return false }
        if let last = lastRecheck, now.timeIntervalSince(last) < Self.recheckEvery { return false }
        lastRecheck = now
        return true
    }
}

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

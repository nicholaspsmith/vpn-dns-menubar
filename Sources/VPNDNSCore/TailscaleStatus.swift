// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Copyright (c) 2026 Nicholas Smith

import Foundation

/// First `"BackendState": "X"` value from `tailscale status --json`, else "Unknown".
public func parseTailscaleBackend(_ json: String) -> String {
    for line in json.split(separator: "\n") {
        guard line.contains("\"BackendState\"") else { continue }
        let parts = line.split(separator: "\"")
        // ... "BackendState" : "Running" ,  -> tokens: [.., BackendState, .., Running, ..]
        if let idx = parts.firstIndex(of: "BackendState"), idx + 2 < parts.count {
            return String(parts[idx + 2])
        }
    }
    return "Unknown"
}

/// First `"CorpDNS": true|false` from `tailscale debug prefs`, else false.
public func parseCorpDNS(_ prefs: String) -> Bool {
    for line in prefs.split(separator: "\n") where line.contains("\"CorpDNS\"") {
        return line.contains("true")
    }
    return false
}

/// What the menu shows for Tailscale, as of the last poll.
public struct TailscaleReading: Equatable {
    public var backend: String
    public var corpDNS: Bool
    /// False when the last poll's CLI calls gave no answer.
    public var responding: Bool
    public init(backend: String, corpDNS: Bool, responding: Bool) {
        self.backend = backend
        self.corpDNS = corpDNS
        self.responding = responding
    }
}

/// Folds one poll's CLI output (nil: timed out or failed) into the reading.
/// Tailscale's backend can stall for half a minute after a network change —
/// Mullvad connecting or disconnecting — and every CLI call hangs with it.
/// A call that gives no answer keeps the last value rather than reading as
/// "Unknown", which the menu would show as Tailscale switched off.
public func nextTailscaleReading(_ previous: TailscaleReading, status: String?,
                                 prefs: String?) -> TailscaleReading {
    guard let status else {
        return TailscaleReading(backend: previous.backend, corpDNS: previous.corpDNS, responding: false)
    }
    return TailscaleReading(backend: parseTailscaleBackend(status),
                            corpDNS: prefs.map(parseCorpDNS) ?? previous.corpDNS,
                            responding: prefs != nil)
}

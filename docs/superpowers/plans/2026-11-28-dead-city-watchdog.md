# Dead-City Watchdog Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When Mullvad is stuck connecting to a dead city, disconnect, grey that city out (and the Mullvad status row while it's the selection), and re-enable it once its relay answers a rare ping.

**Architecture:** All logic lives in `VPNDNSCore` as pure, clock-injected types (parsers, a persisted `DownCityStore`, a `DeadCityWatchdog` state machine) so it is unit-tested. `main.swift` feeds the watchdog from the existing poll, runs the CLI/ping side effects off-main, and passes the down set into the menu model.

**Tech Stack:** Swift 5.9, SwiftPM, XCTest, AppKit, `mullvad` CLI, `/sbin/ping`.

**Spec:** `docs/superpowers/specs/2026-11-28-dead-city-watchdog-design.md`

## Global Constraints

- Work on branch `dead-city-watchdog` off `main`. Commit per task; do not push or merge without Nick's go-ahead.
- Stuck threshold: **15 s** continuous Connecting to the same single-city constraint.
- Hold-off after a non-down verdict: **2 minutes** for that city.
- Recheck: **one** `/sbin/ping -c1 -t2 <ip>` per down city every **10 minutes**, only while the down list is non-empty; never while Connecting or while a throughput run is active. No pings when nothing is down.
- Never touch split tunnelling, the relay constraint, or Tailscale from this feature.
- Copy: down row `"<City> — down"`; status row detail `"<City> down — pick another city"`.
- Persist to `~/Library/Application Support/VPNDNSMenuBar/down-cities.json`.
- Release: next version **1.23.0** (minor, feature) — `## [1.23.0] - <date>` in `CHANGELOG.md`, README `**Version 1.23.0**` line, README "The menu" docs.

## Review Focus

1. Nick's own network drops (Wi-Fi off) while connecting → both pings fail → city NOT marked down, no reconnect, 2-min hold-off. (Task 2 test `testBothPingsFailIsNetworkNotCity`.)
2. Throughput measurement running (it moves relays on purpose) → watchdog never fires, no rechecks. (Task 2 `testMeasuringSuppressesTrigger`, `testRecheckSkippedWhileMeasuring`.)
3. Constraint is a country or custom list ("No-ID L1") → watchdog never fires. (Task 1 `testParseRelayConstraintNonCity`, Task 2 `testNonCityConstraintNeverFires`.)
4. Nick switches city mid-streak (Connecting to A for 10 s, then B) → streak restarts for B; A is not marked. (Task 2 `testSwitchingCityRestartsStreak`.)
5. Missing or corrupt `down-cities.json` at launch → empty list, no crash; valid file survives a restart. (Task 1 `testStoreLoadsCorruptFileAsEmpty`, `testStorePersistsAcrossInstances`.)

---

### Task 1: Parsers and the persisted down list

**Files:**
- Create: `Sources/VPNDNSCore/DeadCities.swift`
- Test: `Tests/VPNDNSCoreTests/DeadCitiesTests.swift`

**Interfaces:**
- Produces:
  - `public struct CityKey: Hashable, Codable { public let cc: String; public let cityCode: String }` (+ public init)
  - `public enum RelayConstraint: Equatable { case city(CityKey), other }`
  - `public func parseRelayConstraint(_ raw: String) -> RelayConstraint` — parses `mullvad relay get`; the `Location:` line `city det, us` → `.city(CityKey(cc: "us", cityCode: "det"))`; anything else (`country us`, `custom list …`, `any`, missing) → `.other`.
  - `public func parseRelayIP(hostname: String, relayList: String) -> String?` — from `mullvad relay list`, the line starting (after whitespace) with `hostname (` → the first comma-separated field inside the parens.
  - `public struct DownCity: Codable, Equatable { key: CityKey; name: String; ip: String; since: Date }`
  - `public final class DownCityStore { init(fileURL: URL?); private(set) var cities: [DownCity]; var keys: Set<CityKey>; func city(_ key: CityKey) -> DownCity?; func mark(_ c: DownCity); func clear(_ key: CityKey) }` — `mark` replaces an existing entry for the same key; every change writes the file (atomic, ISO-8601 dates, like `LatencyStore`); `fileURL == nil` → memory only.

- [ ] **Step 1: Write the failing tests**

```swift
func testParseRelayConstraintCity() {
    let raw = "Generic constraints\n    Location:               city det, us\n    Provider(s):            any\n"
    XCTAssertEqual(parseRelayConstraint(raw), .city(CityKey(cc: "us", cityCode: "det")))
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
func testStorePersistsAcrossInstances() {
    let url = tmpURL()
    let det = DownCity(key: CityKey(cc: "us", cityCode: "det"), name: "Detroit, MI",
                       ip: "185.141.119.131", since: Date(timeIntervalSince1970: 1_000))
    DownCityStore(fileURL: url).mark(det)
    XCTAssertEqual(DownCityStore(fileURL: url).cities, [det])
}
func testStoreClear() {
    let s = DownCityStore(fileURL: tmpURL()); s.mark(det); s.clear(det.key)
    XCTAssertTrue(s.keys.isEmpty)
}
func testStoreLoadsCorruptFileAsEmpty() {
    let url = tmpURL(); try! Data("{nope".utf8).write(to: url)
    XCTAssertTrue(DownCityStore(fileURL: url).cities.isEmpty)
}
```
(`tmpURL()` = unique file in `FileManager.default.temporaryDirectory`; `det` as a file-level fixture.)

- [ ] **Step 2: Run to verify they fail** — `swift test --filter DeadCitiesTests` → FAIL (types not defined).
- [ ] **Step 3: Implement** the Interfaces above in `DeadCities.swift` (MPL header as in other files).
- [ ] **Step 4: Run to verify they pass** — `swift test --filter DeadCitiesTests` → PASS.
- [ ] **Step 5: Commit** — `git checkout -b dead-city-watchdog` (first task only), `git add` both files, `git commit -m "Dead-city parsers and persisted down list"`.

### Task 2: Watchdog state machine

**Files:**
- Modify: `Sources/VPNDNSCore/DeadCities.swift`
- Test: `Tests/VPNDNSCoreTests/DeadCitiesTests.swift`

**Interfaces:**
- Consumes: `CityKey`, `RelayConstraint`, `MullvadState` (existing).
- Produces:
  - `public enum WatchdogVerdict: Equatable { case markDown, networkDown, relayAnswers }`
  - `public struct DeadCityWatchdog` with `public static let stuckAfter: TimeInterval = 15`, `holdOff: TimeInterval = 120`, `recheckEvery: TimeInterval = 600`, `public init()`, and:
    - `public mutating func observe(state: MullvadState, constraint: RelayConstraint, now: Date, measuring: Bool) -> CityKey?` — returns the city **once** when the streak (state `.connecting`, same `.city` key) reaches `stuckAfter`; a non-connecting state, `.other`, a different key, or `measuring` resets the streak; a city inside its hold-off never fires.
    - `public mutating func verify(_ key: CityKey, targetAnswered: Bool, controlAnswered: Bool, now: Date) -> WatchdogVerdict` — target down & control up → `.markDown` (and sets `lastRecheck = now`); both down → `.networkDown`; target up → `.relayAnswers`; the latter two start that city's hold-off.
    - `public mutating func recheckDue(now: Date, state: MullvadState, measuring: Bool, hasDown: Bool) -> Bool` — true when `hasDown`, not `.connecting`, not `measuring`, and `lastRecheck` is nil or ≥ `recheckEvery` ago; sets `lastRecheck = now` when it returns true.

- [ ] **Step 1: Write the failing tests** (`t(s)` = `Date(timeIntervalSince1970: s)`, `det`/`atl` keys)

```swift
func testFiresOnceAfter15sConnecting() {
    var w = DeadCityWatchdog()
    XCTAssertNil(w.observe(state: .connecting, constraint: .city(det), now: t(0), measuring: false))
    XCTAssertNil(w.observe(state: .connecting, constraint: .city(det), now: t(14), measuring: false))
    XCTAssertEqual(w.observe(state: .connecting, constraint: .city(det), now: t(15), measuring: false), det)
    XCTAssertNil(w.observe(state: .connecting, constraint: .city(det), now: t(20), measuring: false))
}
func testSwitchingCityRestartsStreak() {
    var w = DeadCityWatchdog()
    _ = w.observe(state: .connecting, constraint: .city(det), now: t(0), measuring: false)
    XCTAssertNil(w.observe(state: .connecting, constraint: .city(atl), now: t(10), measuring: false))
    XCTAssertNil(w.observe(state: .connecting, constraint: .city(atl), now: t(24), measuring: false))
    XCTAssertEqual(w.observe(state: .connecting, constraint: .city(atl), now: t(25), measuring: false), atl)
}
func testConnectedResetsStreak() { /* connecting t0, connected t5, connecting t6 → nil at t20, det at t21 */ }
func testNonCityConstraintNeverFires() { /* .other, connecting t0…t60 → always nil */ }
func testMeasuringSuppressesTrigger() { /* connecting det, measuring: true, t0…t60 → always nil */ }
func testMarkDownWhenOnlyTargetFails() {
    var w = DeadCityWatchdog()
    XCTAssertEqual(w.verify(det, targetAnswered: false, controlAnswered: true, now: t(15)), .markDown)
}
func testBothPingsFailIsNetworkNotCity() {
    var w = DeadCityWatchdog()
    XCTAssertEqual(w.verify(det, targetAnswered: false, controlAnswered: false, now: t(15)), .networkDown)
    // hold-off: connecting det again from t16 must not fire before t15+120
    _ = w.observe(state: .connecting, constraint: .city(det), now: t(16), measuring: false)
    XCTAssertNil(w.observe(state: .connecting, constraint: .city(det), now: t(130), measuring: false))
}
func testRelayAnswersStartsHoldOff() { /* verify target true → .relayAnswers; same hold-off assertion */ }
func testRecheckEvery10Minutes() {
    var w = DeadCityWatchdog()
    _ = w.verify(det, targetAnswered: false, controlAnswered: true, now: t(0))
    XCTAssertFalse(w.recheckDue(now: t(599), state: .off, measuring: false, hasDown: true))
    XCTAssertTrue(w.recheckDue(now: t(600), state: .off, measuring: false, hasDown: true))
    XCTAssertFalse(w.recheckDue(now: t(601), state: .off, measuring: false, hasDown: true))
}
func testNoRecheckWhenNothingDown() { /* fresh watchdog, hasDown false → false */ }
func testRecheckSkippedWhileMeasuring() { /* fresh, hasDown true, measuring true → false; connecting → false */ }
func testRecheckDueAtLaunchWithPersistedList() { /* fresh, hasDown true, .off → true */ }
```

- [ ] **Step 2: Run to verify they fail** — `swift test --filter DeadCitiesTests` → FAIL.
- [ ] **Step 3: Implement `DeadCityWatchdog`** — private state: `streak: (key: CityKey, since: Date, fired: Bool)?`, `holdUntil: [CityKey: Date]`, `lastRecheck: Date?`.
- [ ] **Step 4: Run** — `swift test` (whole suite) → PASS.
- [ ] **Step 5: Commit** — `git commit -am "Dead-city watchdog state machine"` (add the files if new).

### Task 3: Menu model shows down cities

**Files:**
- Modify: `Sources/VPNDNSCore/FastCities.swift` (`MenuRow`, `fastCitiesMenu`)
- Modify: `Sources/VPNDNSCore/VPNPresentation.swift` (new label func)
- Test: `Tests/VPNDNSCoreTests/FastCitiesMenuTests.swift`, `Tests/VPNDNSCoreTests/VPNPresentationTests.swift`

**Interfaces:**
- Consumes: `CityKey` (Task 1).
- Produces:
  - `MenuRow` gains `public let isDown: Bool`; init gets `isDown: Bool = false` (existing call sites unchanged).
  - `fastCitiesMenu(store:currentRelay:now:mode:topN:down:)` — new trailing `down: Set<CityKey> = []`; a down city keeps its rank position, `isDown == true`, title `"\(relay.city) — down"`, `isCurrent == false`.
  - `public func mullvadDownRowLabel(cityName: String) -> String` = `statusRowLabel(name: "Connection", detail: "\(cityName) down — pick another city", state: "OFF")`.

- [ ] **Step 1: Write the failing tests**

```swift
func testDownCityRowIsMarkedAndKeepsPosition() {
    let m = fastCitiesMenu(store: store, currentRelay: nil, now: now,
                           down: [CityKey(cc: "us", cityCode: "uyk")])
    let rows = m.sections.first { $0.list == .us }!.rows
    XCTAssertEqual(rows.map(\.cityCode), ["was", "uyk", "bos"])   // same order as without down
    XCTAssertEqual(rows[1].title, "NJ — down")
    XCTAssertTrue(rows[1].isDown)
    XCTAssertFalse(rows[0].isDown)
}
func testMullvadDownRowLabel() {
    XCTAssertEqual(mullvadDownRowLabel(cityName: "Detroit, MI"),
                   statusRowLabel(name: "Connection", detail: "Detroit, MI down — pick another city", state: "OFF"))
}
```
(Reuse the existing test file's pool/store fixtures; adjust city names to what they define.)

- [ ] **Step 2: Run to verify they fail** — `swift test --filter "FastCitiesMenuTests|VPNPresentationTests"` → FAIL.
- [ ] **Step 3: Implement** per Interfaces.
- [ ] **Step 4: Run** — `swift test` → PASS.
- [ ] **Step 5: Commit** — `git commit -am "Menu model: down cities and status-row label"`.

### Task 4: Wire into the app, docs, release notes

**Files:**
- Modify: `Sources/VPNDNSMenuBar/main.swift` (App init, `poll()`, `populateCities`, `refreshOpenMenu`, `build`, `toggleMullvad`)
- Modify: `README.md` (version line, "The menu" section), `CHANGELOG.md`

**Interfaces:**
- Consumes: everything from Tasks 1–3; `throughput.isRunning`, `store.topCities(list:n:mode:)`, `parsePingMinRTT`, `placeName(fromVisibleLocation:)`, `Shell.run`.

- [ ] **Step 1: State.** In `App`: `downCities = DownCityStore(fileURL: support?.appendingPathComponent("down-cities.json"))`, `watchdog = DeadCityWatchdog()` (main-thread only), `relayConstraint: RelayConstraint = .other` (main-thread), `verifying = false`.
- [ ] **Step 2: Poll.** On `pollQueue`, also run `mullvad relay get` when the status is Connecting **or** (status is off **and** the down list is non-empty) — pass a `needConstraint` flag captured on main like `needDevice`; keep the last value otherwise. On main after committing state: call `watchdog.observe(state:constraint:now:measuring: throughput.isRunning)`; if it returns a key and `!verifying`, start verification (Step 3). Then if `watchdog.recheckDue(...)`, start rechecks (Step 4).
- [ ] **Step 3: Verify (off-main).** `verifying = true`; on a global queue: `mullvad disconnect`; target IP = the candidate's `ip` if the key is in the pool, else `parseRelayIP(hostname: mullvad.relay, relayList: mullvad relay list)`; control IP = first `store.topCities(list: .us, n: 10, mode: .latency)` entry (then `.nonus`) whose key is neither the target nor down; each pinged once with `/sbin/ping -c1 -t2`, answered = `parsePingMinRTT(out) != nil`. Back on main: `watchdog.verify(...)`; on `.markDown` → `downCities.mark(DownCity(key:, name: candidate city name or placeName(fromVisibleLocation:) or cityCode, ip:, since: Date()))`; `verifying = false`; `requestPoll()`. No IP found → treat target as not answered.
- [ ] **Step 4: Recheck (off-main).** For each `downCities.cities`: one `/sbin/ping -c1 -t2 ip`; answered → `downCities.clear(key)` on main, then `requestPoll()`.
- [ ] **Step 5: Menu.** `fastCitiesModel()` passes `down: downCities.keys`. `populateCities`: `item.isEnabled = !busy && !row.isDown` (also flows through `refreshSubmenu`'s `isEnabled` diff). Status row in `build` and `refreshOpenMenu`: when `mullvad.state == .off`, `relayConstraint` is `.city(k)` and `downCities.city(k)` exists → title `mullvadDownRowLabel(cityName:)`, enabled `false`. `toggleMullvad` guards the same condition (no-op).
- [ ] **Step 6: Build and run tests** — `swift test` → PASS; `./scripts/build-app.sh` → builds `build/VPN & DNS.app` with no errors.
- [ ] **Step 7: Manual check (with Nick's OK, internet drops ~15 s).** `mullvad relay set location us det` (Detroit was dead on 2026-11-28; if it has recovered, use `mullvad relay set location` with a city whose relay IP fails `ping -c1 -t2`), `open "build/VPN & DNS.app"`, `mullvad connect`. Expected within ~20 s: `mullvad status` → Disconnected; `down-cities.json` lists det; menu shows "Detroit, MI — down" greyed in Fastest US and the status row "Detroit, MI down — pick another city", greyed. Picking Atlanta connects and the status row returns to normal. Restore Nick's location to `us atl` afterwards.
- [ ] **Step 8: Docs.** README: `**Version 1.23.0**`; in "The menu", a paragraph "**Dead cities.**" describing the 15 s watchdog, the ping verification, greyed rows/status row, and the 10-minute single-ping recheck. CHANGELOG `## [1.23.0] - <today>` with user-facing bullets (stuck-connecting city is disconnected and greyed out; status row says to pick another; comes back on its own once it answers; one ping per 10 minutes, only while a city is down).
- [ ] **Step 9: Commit** — `git commit -am "1.23.0: grey out dead cities and stop retrying them"`. Report to Nick; push/PR/merge only on his go-ahead (release workflow: `gh pr merge --merge`).

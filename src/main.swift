import AppKit
import CoreLocation
import CoreWLAN
import Darwin

// The status file is for people only. No part of the power policy reads it.
final class Helper: NSObject, NSApplicationDelegate, CLLocationManagerDelegate {
  let location = CLLocationManager()
  let wifi = CWWiFiClient.shared()
  let directory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Approved Wi-Fi Awake")
  var last = ""
  var lastWrite: UInt64 = 0
  var timer: Timer?
  var activity: NSObjectProtocol?
  var stopping = false

  func applicationDidFinishLaunching(_ note: Notification) {
    location.delegate = self
    if location.authorizationStatus == .notDetermined {
      location.requestWhenInUseAuthorization()
    }
    // Avoid timer coalescing from App Nap, without a display or sleep assertion.
    activity = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiatedAllowingIdleSystemSleep],
      reason: "Check power and approved Wi-Fi while logged in")
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      self, selector: #selector(revoke), name: NSWorkspace.sessionDidResignActiveNotification,
      object: nil)
    center.addObserver(
      self, selector: #selector(revoke), name: NSWorkspace.willSleepNotification, object: nil)
    center.addObserver(
      self, selector: #selector(stop), name: NSWorkspace.willPowerOffNotification, object: nil)
    tick()
    let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    t.tolerance = 0.08
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func profiles() -> [Data] {
    let url = directory.appendingPathComponent("profiles.plist")
    guard let bytes = try? Data(contentsOf: url), bytes.count <= 4096,
      let pair = try? PropertyListDecoder().decode([Data].self, from: bytes),
      pair.count == 2, pair[0] != pair[1],
      pair.allSatisfy({ (1...32).contains($0.count) })
    else { return [] }
    return pair
  }
  @objc func revoke() { pulse(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW), nil, 0) }
  @objc func stop() {
    stopping = true
    timer?.invalidate()
    revoke()
  }
  func applicationWillTerminate(_ note: Notification) { stop() }
  func tick() {
    if stopping { return }
    // Stamp before reading any condition. A delayed read never gains a fresh lease.
    let sample = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    let ac = system_on_ac()
    let pair = profiles()
    let auth = location.authorizationStatus
    let authorized = auth == .authorizedAlways
    var id: Data?
    if authorized, let link = wifi.interface(), link.powerOn(), link.serviceActive(),
      let value = link.ssidData(), (1...32).contains(value.count)
    {
      id = value
    }
    let position = id.flatMap { pair.firstIndex(of: $0) }
    let matches = position != nil
    if ac, matches, let value = id {
      value.withUnsafeBytes { pulse(sample, $0.baseAddress, $0.count) }
    } else {
      pulse(sample, nil, 0)
    }
    let summary =
      "authorization=\(auth.rawValue) profiles=\(pair.count) identityAvailable=\(id != nil) approved=\(matches) AC=\(ac) profileIndex=\(position.map { $0+1 } ?? 0)"
    if summary != last || sample &- lastWrite >= 30_000_000_000 {
      let text = "diagnosticOnly=true \(summary) sampledAt=\(Int(Date().timeIntervalSince1970))\n"
      do {
        try Data(text.utf8).write(to: directory.appendingPathComponent("status"), options: .atomic)
        last = summary
        lastWrite = sample
      } catch { /* The message above, independent of this file, already carried the result. */  }
    }
  }
}

let app = NSApplication.shared
let helper = Helper()
app.delegate = helper
app.run()

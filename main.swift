// Claude Usage: a menu bar panel with Claude Code plan usage (/usage data) for each ~/.claude-* profile.
// Same source as ~/.local/bin/claude-usage. ponytail: undocumented endpoint behind /usage; may break on a Claude Code update.
import CryptoKit
import ServiceManagement
import SwiftUI

struct Window: Decodable { let utilization: Double?; let resets_at: String? }
struct Usage: Decodable { let five_hour: Window?; let seven_day: Window? }

struct Profile: Identifiable {
  let id: String
  var usage: Usage?
  var error: String?
  var expiresAt: Date?
  var email: String?
  var expired: Bool { error?.hasPrefix("token expired") == true || (expiresAt.map { $0 < .now } ?? false) }
  /// No token left to refresh: only a new browser login helps.
  var needsLogin: Bool { error == "login ended" || error == "not logged in" }
}

let home = FileManager.default.homeDirectoryForCurrentUser.path
let session: TimeInterval = 5 * 3600, week: TimeInterval = 7 * 86400

func parseDate(_ s: String?) -> Date? {
  guard let s else { return nil }  // "2026-12-15T09:30:00.411170+00:00": drop the microseconds ISO8601DateFormatter can't read
  return ISO8601DateFormatter().date(from: s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression))
}

/// The share of the window already gone: where usage would be if spread evenly until the reset.
func pace(resetsAt: Date?, window: TimeInterval, now: Date = .now) -> Double? {
  guard let resetsAt else { return nil }
  return min(max(1 - resetsAt.timeIntervalSince(now) / window, 0), 1)
}

/// Weekly % left per hour until the weekly reset (the quota most at risk of going unused); -1 when a cap is hit.
func score(_ u: Usage, now: Date = .now) -> Double {
  let s = u.five_hour?.utilization ?? 0, w = u.seven_day?.utilization ?? 0
  if s >= 100 || w >= 100 { return -1 }
  let hours = parseDate(u.seven_day?.resets_at).map { $0.timeIntervalSince(now) / 3600 } ?? 168
  return (100 - w) / max(hours, 1)
}

func run(_ path: String, _ args: [String], env: [String: String] = [:], timeout: TimeInterval = 300) async -> (Int32, String) {
  await Task.detached {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
    p.currentDirectoryURL = URL(fileURLWithPath: home)
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, error.localizedDescription) }
    // A login abandoned in the browser would otherwise wait forever.
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
  }.value
}

func load(_ name: String) async -> Profile {
  var p = Profile(id: name)
  // Claude Code caches the logged-in account in the profile's .claude.json.
  if let data = FileManager.default.contents(atPath: "\(home)/.\(name)/.claude.json"),
     let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
     let account = json["oauthAccount"] as? [String: Any] { p.email = account["emailAddress"] as? String }
  // Claude Code keeps a non-default config dir's login under this Keychain service; read through
  // /usr/bin/security, which Claude Code itself uses, so no Keychain prompt.
  let hash = SHA256.hash(data: Data("\(home)/.\(name)".utf8)).map { String(format: "%02x", $0) }.joined().prefix(8)
  let (code, out) = await run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials-\(hash)", "-w"])
  guard code == 0,
        let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
        let oauth = json["claudeAiOauth"] as? [String: Any],
        let token = oauth["accessToken"] as? String
  else { p.error = "not logged in"; return p }
  if let ms = oauth["expiresAt"] as? Double { p.expiresAt = Date(timeIntervalSince1970: ms / 1000) }
  // Claude Code blanks the tokens once a login reaches its time limit; the API answers an empty token with a misleading 429.
  if token.isEmpty { p.error = "login ended"; return p }
  var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
  req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
  req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
  do {
    let (data, resp) = try await URLSession.shared.data(for: req)
    switch (resp as? HTTPURLResponse)?.statusCode {
    case 200: p.usage = try JSONDecoder().decode(Usage.self, from: data)
    case 401: p.error = "token expired"
    case let status: p.error = "HTTP \(status ?? 0)"
    }
  } catch { p.error = error.localizedDescription }
  return p
}

@MainActor final class Store: ObservableObject {
  @Published var profiles: [Profile] = []
  @Published var refreshing: Set<String> = []
  @Published var updated: Date?
  private var hidden = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? [])

  var available: [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [])
      .filter { $0.hasPrefix(".claude-") && $0 != ".claude-mem" }
      .filter { var dir: ObjCBool = false; return FileManager.default.fileExists(atPath: "\(home)/\($0)", isDirectory: &dir) && dir.boolValue }
      .map { String($0.dropFirst()) }.sorted()
  }
  var best: String? {
    profiles.compactMap { p in p.usage.map { (p.id, score($0)) } }.filter { $0.1 >= 0 }.max { $0.1 < $1.1 }?.0
  }

  init(live: Bool = true) { if live { Task { while true { await reload(); try? await Task.sleep(for: .seconds(300)) } } } }

  func reload() async {
    let names = available.filter { !hidden.contains($0) }
    profiles = names.map { n in profiles.first { $0.id == n } ?? Profile(id: n) }
    let loaded = await withTaskGroup(of: Profile.self) { g in
      for n in names { g.addTask { await load(n) } }
      return await g.reduce(into: [String: Profile]()) { $0[$1.id] = $1 }
    }
    profiles = names.compactMap { loaded[$0] }
    updated = .now
  }

  func shown(_ name: String) -> Binding<Bool> {
    Binding(get: { !self.hidden.contains(name) }, set: { on in
      if on { self.hidden.remove(name) } else { self.hidden.insert(name) }
      UserDefaults.standard.set(Array(self.hidden), forKey: "hidden")
      Task { await self.reload() }
    })
  }

  /// Login item for this app bundle (System Settings › General › Login Items).
  var launchAtLogin: Binding<Bool> {
    Binding(get: { SMAppService.mainApp.status == .enabled }, set: { on in
      self.objectWillChange.send()
      try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
    })
  }

  /// One message through Claude Code, which refreshes an expired token and writes it back to the Keychain.
  /// When there is no token left to refresh, a browser login instead.
  func refresh(_ name: String) async {
    let p = profiles.first { $0.id == name }
    let command = p?.needsLogin != true ? "exec claude -p hi" : p?.email == nil ? "exec claude auth login" : #"exec claude auth login --email "$1""#
    refreshing.insert(name)
    // -i: version managers such as mise put claude on PATH in .zshrc, which a login-only shell skips.
    let (code, out) = await run("/bin/zsh", ["-lic", command, "zsh", p?.email ?? ""], env: ["CLAUDE_CONFIG_DIR": "\(home)/.\(name)"])
    await reload()
    refreshing.remove(name)
    if code != 0, let i = profiles.firstIndex(where: { $0.id == name }), profiles[i].expired, !profiles[i].needsLogin {
      let why = out.split(whereSeparator: \.isNewline).last.map(String.init) ?? "claude exited with \(code)"
      profiles[i].error = "token expired: \(why)"
    }
  }
}

/// "27m", "6h 27m", "2d 13h": minutes are the finest step worth showing.
func dur(_ seconds: TimeInterval) -> String {
  let m = max(Int(seconds / 60), 0)
  return m >= 1440 ? "\(m / 1440)d \(m % 1440 / 60)h" : m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
}

/// Reset as a clock time in local time: "9:00", or "ส. 17:00" when the weekday matters.
func clock(_ date: Date, weekday: Bool, tz: TimeZone = .current) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "th_TH")
  f.timeZone = tz
  f.dateFormat = weekday ? "EEEEEE H:mm" : "H:mm"
  return f.string(from: date)
}

struct Bar: View {
  let title: String, window: Window?, length: TimeInterval, now: Date
  var body: some View {
    let used = window?.utilization ?? 0, reset = parseDate(window?.resets_at)
    let expected = pace(resetsAt: reset, window: length, now: now)
    let gap = expected.map { Int((used - $0 * 100).rounded()) } ?? 0
    let color: Color = used >= 100 ? .red : gap > 5 ? .orange : .green
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        GeometryReader { g in
          ZStack(alignment: .leading) {
            Capsule().fill(.quaternary)
            Capsule().fill(color.gradient).frame(width: g.size.width * min(used / 100, 1))
            if let expected {  // the expectation marker
              Capsule().fill(.white).frame(width: 2, height: 12).shadow(radius: 1)
                .offset(x: g.size.width * expected - 1)
            }
          }
        }.frame(height: 6)
        Text("\(Int(used.rounded()))%").font(.callout.weight(.semibold)).monospacedDigit()
          .frame(width: 40, alignment: .trailing)
      }
      if let reset {
        HStack(spacing: 4) {
          Text(gap > 0 ? "\(gap)% over pace" : "\(-gap)% under pace")
            .foregroundStyle(gap > 5 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
          Text("·")
          Text("resets \(clock(reset, weekday: length > session)) (in \(dur(reset.timeIntervalSince(now))))")
        }.font(.caption2).foregroundStyle(.tertiary).padding(.leading, 42)
      }
    }
  }
}

struct ProfileView: View {
  @EnvironmentObject var store: Store
  let p: Profile, now: Date
  var body: some View {
    let best = store.best == p.id
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Text(p.id).font(.headline)
        if best { Text("USE NOW").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1)
          .background(.yellow, in: Capsule()).foregroundStyle(.black) }
        Spacer()
        if store.refreshing.contains(p.id) {
          ProgressView().controlSize(.small)
        } else if p.expired || p.needsLogin {
          Button(p.needsLogin ? "Log in" : "Refresh") { Task { await store.refresh(p.id) } }.controlSize(.small)
        } else if let e = p.expiresAt {
          Label(dur(e.timeIntervalSince(now)), systemImage: "key").font(.caption2).foregroundStyle(.tertiary)
            .help("Login token expires in")
        }
      }
      if let email = p.email { Text(email).font(.caption).foregroundStyle(.secondary).padding(.top, -8) }
      if let u = p.usage {
        Bar(title: "5h", window: u.five_hour, length: session, now: now)
        Bar(title: "Week", window: u.seven_day, length: week, now: now)
      } else if let e = p.error {
        Label(e, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .padding(12)
    .background(.quinary, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(best ? .yellow.opacity(0.6) : .clear))
  }
}

struct Panel: View {
  @EnvironmentObject var store: Store
  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { t in
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("Claude usage").font(.title3.bold())
          Spacer()
          if let u = store.updated { Text("updated \(dur(t.date.timeIntervalSince(u))) ago").font(.caption2).foregroundStyle(.tertiary) }
          Button { Task { await store.reload() } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
        }
        ForEach(store.profiles) { ProfileView(p: $0, now: t.date) }
        HStack {
          Menu("Profiles") { ForEach(store.available, id: \.self) { Toggle($0, isOn: store.shown($0)) } }
            .menuStyle(.borderlessButton).fixedSize()
          Spacer()
          Toggle("Launch at login", isOn: store.launchAtLogin).toggleStyle(.checkbox)
          Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.borderless)
        }.font(.caption).foregroundStyle(.secondary).padding(.top, 2)
      }.padding(14).frame(width: 340)
    }
  }
}

func selfCheck() {
  let now = Date(timeIntervalSince1970: 1_000_000)
  precondition(parseDate("2026-12-15T09:30:00.411170+00:00") == ISO8601DateFormatter().date(from: "2026-12-15T09:30:00Z"))
  precondition(pace(resetsAt: now.addingTimeInterval(week / 4), window: week, now: now) == 0.75)
  precondition(pace(resetsAt: now.addingTimeInterval(-60), window: week, now: now) == 1)
  let iso = { (d: Date) in ISO8601DateFormatter().string(from: d) }
  let full = Usage(five_hour: Window(utilization: 100, resets_at: nil), seven_day: Window(utilization: 10, resets_at: nil))
  let soon = Usage(five_hour: nil, seven_day: Window(utilization: 50, resets_at: iso(now.addingTimeInterval(10 * 3600))))
  let late = Usage(five_hour: nil, seven_day: Window(utilization: 10, resets_at: iso(now.addingTimeInterval(100 * 3600))))
  precondition(score(full, now: now) == -1)
  precondition(score(soon, now: now) > score(late, now: now))  // 5%/h beats 0.9%/h
  precondition([dur(-5), dur(27 * 60), dur(6 * 3600 + 27 * 60), dur(2 * 86400 + 13 * 3600)] == ["0m", "27m", "6h 27m", "2d 13h"])
  let bkk = TimeZone(secondsFromGMT: 7 * 3600)!, sat = parseDate("2026-12-19T10:00:00+00:00")!
  precondition(Profile(id: "a", error: "login ended").needsLogin && !Profile(id: "a", error: "token expired: x").needsLogin)
  precondition(Profile(id: "a", error: "token expired: x").expired)
  precondition(clock(sat, weekday: true, tz: bkk) == "ส. 17:00" && clock(sat, weekday: false, tz: bkk) == "17:00")
  print("ok")
}

// Release assets (docs/screenshot.png, AppIcon.icns), rendered offscreen from fake data so no real account is shown.
@MainActor func render(_ view: some View, to path: String, scale: CGFloat = 2) {
  let r = ImageRenderer(content: view)
  r.scale = scale
  guard let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
  else { fatalError("render failed") }
  try! png.write(to: URL(fileURLWithPath: path))
}

/// Through a real NSHostingView, since ImageRenderer draws AppKit-backed controls (Button, Menu) as placeholders.
@MainActor func snapshot(_ view: some View, to path: String) {
  let v = NSHostingView(rootView: view)
  v.frame.size = v.fittingSize
  let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
  v.cacheDisplay(in: v.bounds, to: rep)
  try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

@MainActor func demoPanel() -> some View {
  let iso = { (h: Double) in ISO8601DateFormatter().string(from: .now.addingTimeInterval(h * 3600)) }
  let store = Store(live: false)
  store.profiles = [
    Profile(id: "claude-work", usage: Usage(five_hour: Window(utilization: 85, resets_at: iso(1.5)), seven_day: Window(utilization: 81, resets_at: iso(30))),
            expiresAt: .now.addingTimeInterval(5 * 3600), email: "you@work.example"),
    Profile(id: "claude-personal", usage: Usage(five_hour: Window(utilization: 8, resets_at: iso(4.2)), seven_day: Window(utilization: 34, resets_at: iso(52))),
            expiresAt: .now.addingTimeInterval(7 * 3600), email: "you@example.com"),
    Profile(id: "claude-old", error: "token expired", email: "old@example.com"),
  ]
  store.updated = .now.addingTimeInterval(-120)
  return Panel().environmentObject(store).background(Color(white: 0.12)).environment(\.colorScheme, .dark)
}

@MainActor func icon() -> some View { ZStack {
  RoundedRectangle(cornerRadius: 230, style: .continuous)
    .fill(LinearGradient(colors: [Color(red: 0.85, green: 0.47, blue: 0.34), Color(red: 0.55, green: 0.25, blue: 0.18)], startPoint: .top, endPoint: .bottom))
    .padding(100)
  Image(systemName: "gauge.medium").font(.system(size: 460, weight: .semibold)).foregroundStyle(.white)
}.frame(width: 1024, height: 1024) }

@main struct ClaudeUsage: App {
  @StateObject private var store = Store()
  init() {
    let args = CommandLine.arguments
    if args.contains("--check") { selfCheck(); exit(0) }
    if let i = args.firstIndex(of: "--screenshot"), i + 1 < args.count { snapshot(demoPanel(), to: args[i + 1]); exit(0) }
    if let i = args.firstIndex(of: "--icon"), i + 1 < args.count { render(icon(), to: args[i + 1], scale: 1); exit(0) }
  }
  var body: some Scene {
    MenuBarExtra {
      Panel().environmentObject(store)
    } label: {
      Image(systemName: "gauge.medium")
      if let best = store.best { Text(best.replacingOccurrences(of: "claude-", with: "")) }
    }.menuBarExtraStyle(.window)
  }
}

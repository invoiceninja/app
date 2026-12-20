#if DEBUG
  import ImageIO
  import SwiftUI
  import UniformTypeIdentifiers
  import WidgetKit

  // Debug builds only: the screens and faces of the Apple Watch app drawn by
  // the real views in the watchOS Simulator, for screenshots without a paired
  // iPhone (docs/watch-apps.md § Every screen is rendered from the real views).
  //
  //   -INWatchShot <state> [-INWatchAOD 1 -INWatchDim] -INWatchShotFixtures <test/fixtures/home_widgets>
  //       the app shows <state> (WatchShots.states) from the golden projection,
  //       its times moved to now; `xcrun simctl io <device> screenshot` takes it.
  //   -INWatchFaces <dir> -INWatchShotFixtures <…>
  //       writes the complications (every state and family; full colour, a
  //       tinted face, Always-On) and the logo board to <dir> as PNGs.

  enum WatchShots {
    static func value(_ key: String) -> String? {
      let a = ProcessInfo.processInfo.arguments
      guard let i = a.firstIndex(of: key), i + 1 < a.count else { return nil }
      return a[i + 1]
    }

    static var state: String? { value("-INWatchShot") }
    static var facesDir: String? { value("-INWatchFaces") }
    static var aod: Bool { value("-INWatchAOD") == "1" }
    static var active: Bool { state != nil || facesDir != nil }

    static let states = [
      "running", "crown1", "crown2", "first10", "offline", "still", "several", "stopped", "stoppedboth",
      "idle", "locked", "switch", "picker", "booked", "wrongtask", "notice", "signedout", "looking", "welcome",
    ]

    /// The fixture's write: every time in it is moved by the same amount.
    static let base: Int64 = 1_791_977_400_000

    static func json(_ name: String) -> [String: Any] {
      let dir = value("-INWatchShotFixtures") ?? "/tmp"
      let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
      guard let d = try? Data(contentsOf: url), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
      else { return [:] }
      return j
    }

    static func shift(_ any: Any, by delta: Int64) -> Any {
      if let d = any as? [String: Any] { return d.mapValues { shift($0, by: delta) } }
      if let a = any as? [Any] { return a.map { shift($0, by: delta) } }
      if let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
        let v = n.int64Value
        if v > 1_700_000_000_000 && v < 1_900_000_000_000 { return NSNumber(value: v + delta) }
      }
      return any
    }

    /// The golden projection as of [now], changed by [edit].
    static func engine(
      _ name: String = "v1_watch.json", now: Int64, _ edit: (inout [String: Any]) -> Void = { _ in }
    ) -> WatchEngine {
      var j = shift(json(name), by: now - 3_000 - base) as? [String: Any] ?? [:]
      let format = WatchFormat()
      if var t = j["timer"] as? [String: Any] {
        t["day"] = format.iso(now)
        t["lastStartDay"] = format.iso(now)
        j["timer"] = t
      }
      // The fixture's words are test markers ("T:today"): the watch's own
      // English stands in for the phone's.
      j.removeValue(forKey: "strings")
      // `-INWatchStrings <file>`: the phone's words in another language.
      if let path = value("-INWatchStrings"), let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
        let words = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
      {
        j["strings"] = words
      }
      j["results"] = []
      edit(&j)
      var e = WatchEngine(format: format)
      if let data = try? JSONSerialization.data(withJSONObject: j), let p = WatchProjection.decode(data) {
        e.receive(p, now: now)
      }
      e.welcomed()
      return e
    }

    static func timer(_ j: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
      var t = j["timer"] as? [String: Any] ?? [:]
      edit(&t)
      j["timer"] = t
    }

    /// Every queued command taken by the iPhone and, with [saved], applied
    /// and on the server: the screens as they are once the phone answers.
    static func answered(_ e: inout WatchEngine, saved: Bool, now: Int64) {
      for q in e.local.queue {
        e.receive(RelayReply(id: q.id, queued: true, reason: nil), now: now)
        guard saved else { continue }
        for id in [q.id] + q.memberIds {
          e.projection?.results.append(
            WatchProjection.Result(
              id: id, kind: q.kind, outcome: "applied", reason: nil, at: q.at, companyId: "", taskId: "",
              from: nil, to: nil, runningSince: nil, saved: true, handledAt: nil))
        }
      }
    }

    @MainActor
    static func store(_ engine: WatchEngine) -> WatchStore {
      let s = WatchStore(engine: engine)
      s.persist = false
      s.notifier = nil
      s.haptic = { _ in }
      s.reloadFaces = {}
      return s
    }
  }

  /// The app's window for `-INWatchShot`.
  struct WatchShotView: View {
    let state: String
    @StateObject private var store: WatchStore
    private let content: AnyView

    init(state: String) {
      self.state = state
      let now = Date().ms
      var e = WatchShots.engine(now: now)
      var view: AnyView
      switch state {
      case "first10", "offline", "wrongtask":
        e = WatchShots.engine(now: now) { j in WatchShots.timer(&j) { $0["timers"] = [] } }
        let at = now - (state == "offline" ? 25_000 : 3_000)
        if let row = e.startRows(now: at).first(where: { $0.recent.taskId == "t2" }) { e.start(row, now: at) }
        if state != "offline" { WatchShots.answered(&e, saved: false, now: now) }
        if state == "wrongtask", let t = e.running(now: now).first {
          view = AnyView(NavigationStack { PickTaskView(purpose: .wrongTask(t)) })
        } else {
          view = AnyView(RootScreen())
        }
      case "still":
        e = WatchShots.engine(now: now) { j in
          WatchShots.timer(&j) { t in
            var ts = t["timers"] as? [[String: Any]] ?? []
            ts[0]["runningSince"] = NSNumber(value: now - 21_731_000)
            ts[0]["stillOnItAt"] = NSNumber(value: now - 60_000)
            t["timers"] = ts
          }
        }
        view = AnyView(RootScreen())
      case "several", "stoppedboth":
        e = WatchShots.engine(now: now) { j in
          WatchShots.timer(&j) { t in
            t["timers"] = (t["timers"] as? [[String: Any]] ?? []) + [[
              "companyId": "co2", "taskId": "t9", "title": "Pantry app QA", "client": "Side projects",
              "project": "", "runningSince": NSNumber(value: now - 1_502_000), "workedSoFar": 0, "canStop": true,
              "inForm": false,
            ]]
          }
        }
        if state == "stoppedboth" {
          e.stopAll(e.running(now: now - 2_000), now: now - 2_000)
          WatchShots.answered(&e, saved: true, now: now)
        }
        view = AnyView(RootScreen())
      case "stopped":
        e.stop(e.running(now: now - 4_000)[0], now: now - 4_000)
        WatchShots.answered(&e, saved: true, now: now)
        view = AnyView(RootScreen())
      case "idle":
        e = WatchShots.engine(now: now) { j in WatchShots.timer(&j) { $0["timers"] = [] } }
        view = AnyView(RootScreen())
      case "locked":
        e = WatchShots.engine("v1_watch_locked.json", now: now) { j in WatchShots.timer(&j) { $0["timers"] = [] } }
        view = AnyView(RootScreen())
      case "signedout":
        e = WatchShots.engine("v1_watch_signed_out.json", now: now)
        view = AnyView(RootScreen())
      case "looking":
        e = WatchEngine(format: WatchFormat())
        view = AnyView(RootScreen())
      case "welcome":
        e = WatchShots.engine(now: now) { j in WatchShots.timer(&j) { $0["timers"] = [] } }
        e.local.welcomed = false
        view = AnyView(RootScreen())
      case "crown1":
        let t = e.running(now: now)[0]
        view = AnyView(NavigationStack { StoppedEarlierPage(timer: t) })
      case "crown2", "switch":
        let t = e.running(now: now)[0]
        view = AnyView(NavigationStack { SwitchToList(from: t) })
      case "picker":
        let t = e.running(now: now)[0]
        view = AnyView(NavigationStack { TimePickerView(mode: .stopAt(t)) })
      case "booked":
        let row = e.startRows(now: now).first { $0.underWay }
        view = AnyView(NavigationStack { if let row { BookedQuestionView(row: row, purpose: .start) } })
      case "tb12":
        view = AnyView(NavigationStack {
          TabView {
            Text("page 0").tag(0)
            Text("page 1").tag(1)
          }
          .tabViewStyle(.verticalPage)
          .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
              Button {} label: { CornerLabel(title: "Keep going", budget: 102) }
              Spacer()
              Button {} label: { CornerLabel(title: "Stop", icon: "stop.fill", budget: 70) }
                .tint(WatchPalette.stop).buttonStyle(.borderedProminent)
            }
          }
        })
      case "tb13":
        view = AnyView(NavigationStack {
          TabView {
            ToolbarProbe(variant: "tb8").tag(0)
            Text("page 1").tag(1)
          }
          .tabViewStyle(.verticalPage)
        })
      case "tb1", "tb2", "tb3", "tb4", "tb5", "tb6", "tb7", "tb8", "tb9", "tb10", "tb11":
        view = AnyView(NavigationStack { ToolbarProbe(variant: state) })
      case "notice":
        view = AnyView(
          NavigationStack {
            NoticeView(notice: Notice(id: "n", from: now - 8_520_000, to: now - 1_800_000, title: "Logo refresh", reason: "changed"))
          })
      default:
        view = AnyView(RootScreen())
      }
      _store = StateObject(wrappedValue: WatchShots.store(e))
      content = view
    }

    var body: some View {
      content
        .environmentObject(store)
        .environment(\.isLuminanceReduced, WatchShots.aod)
    }
  }

  struct ToolbarProbe: View {
    let variant: String
    var body: some View {
      Text(verbatim: variant)
        .toolbar {
          ToolbarItemGroup(placement: .bottomBar) {
            switch variant {
            case "tb1":
              Button {} label: { Text("Keep going").font(.footnote.weight(.semibold)).lineLimit(1) }
              Spacer()
              Button {} label: { Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon) }
                .tint(WatchPalette.stop).buttonStyle(.borderedProminent)
            case "tb2":
              Button {} label: { CornerLabel(title: "Keep going") }
              Spacer()
              Button {} label: { CornerLabel(title: "Stop", icon: "stop.fill") }
                .tint(WatchPalette.stop).buttonStyle(.borderedProminent)
            case "tb3":
              Button {} label: { Text("Keep going").font(.footnote.weight(.semibold)).lineLimit(1) }
                .opacity(1).accessibilityLabel(Text("x"))
              Spacer()
              Button {} label: { Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon) }
                .tint(WatchPalette.stop).buttonStyle(.borderedProminent).foregroundStyle(.white)
                .opacity(1).accessibilityLabel(Text("y"))
            case "tb5":
              Button {} label: { Text("Falsche Aufgabe?").font(.footnote.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading) }
              Spacer()
              Button {} label: { Image(systemName: "xmark") }
            case "tb6":
              Button {} label: { Text("Falsche Aufgabe?").font(.footnote.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(width: 80) }
              Spacer()
              Button {} label: { Image(systemName: "xmark") }
            case "tb8", "tb9", "tb10":
              Button {} label: { CornerLabel(title: "Keep going", budget: variant == "tb10" ? .infinity : 102) }
                .opacity(1)
              Spacer()
              Spacer()
              if variant == "tb9" {
                Button {} label: { Image(systemName: "stop.fill").foregroundStyle(.white) }
                  .tint(WatchPalette.stop).accessibilityLabel(Text("s")).opacity(1)
              } else {
                Button {} label: { Image(systemName: "stop.fill").foregroundStyle(.white) }
                  .tint(WatchPalette.stop).handGestureShortcut(.primaryAction).accessibilityLabel(Text("s")).opacity(1)
              }
            case "tb11":
              NavigationLink { Text("x") } label: { Image(systemName: "clock.arrow.circlepath") }
                .buttonStyle(.borderedProminent).tint(WatchPalette.neutral)
              Spacer()
              UndoButton(title: "Undo Stop", from: Date().ms - 1000, now: Date().ms, budget: 102) {}
            case "tb7":
              Button {} label: { Text("Weitermachen").font(.footnote.weight(.semibold)).lineLimit(1) }
              Spacer()
              Button {} label: { Image(systemName: "stop.fill") }.tint(WatchPalette.stop)
            default:
              Button {} label: { Text("Keep going").font(.footnote.weight(.semibold)).lineLimit(1) }
              Spacer()
              Button {} label: { Label("Stop", systemImage: "stop.fill").labelStyle(.titleAndIcon) }
                .tint(WatchPalette.stop).buttonStyle(.borderedProminent)
                .handGestureShortcut(.primaryAction)
            }
          }
        }
    }
  }

  /// RootView's screen without its sheet (no notice over a screenshot).
  private struct RootScreen: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
      NavigationStack { ScreenContent(screen: store.engine.screen(now: store.now), paged: true) }
    }
  }

  /// `-INWatchFaces`: the complications and the logo, as PNGs.
  @MainActor
  enum WatchFaceBoards {
    static let tint = Color(red: 1.0, green: 0.62, blue: 0.2)

    static func write(to dir: String) {
      try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
      let now = Date().ms
      let named = WatchShots.engine(now: now) { $0["faceNames"] = true }
      var stopped = WatchShots.engine(now: now)
      stopped.stop(stopped.running(now: now - 4_000)[0], now: now - 4_000)
      let still = WatchShots.engine(now: now) { j in
        WatchShots.timer(&j) { t in
          var ts = t["timers"] as? [[String: Any]] ?? []
          ts[0]["runningSince"] = NSNumber(value: now - 21_731_000)
          ts[0]["stillOnItAt"] = NSNumber(value: now - 60_000)
          t["timers"] = ts
        }
      }
      let several = WatchShots.engine(now: now) { j in
        WatchShots.timer(&j) { t in
          t["timers"] = (t["timers"] as? [[String: Any]] ?? []) + [[
            "companyId": "co2", "taskId": "t9", "title": "Pantry app QA", "runningSince": NSNumber(value: now - 1_502_000),
            "workedSoFar": 0, "canStop": true,
          ]]
        }
      }
      let idle = WatchShots.engine(now: now) { j in WatchShots.timer(&j) { $0["timers"] = [] } }
      let states: [(String, FaceState)] = [
        ("running", WatchShots.engine(now: now).face(now: now)),
        ("named", named.face(now: now)),
        ("still", still.face(now: now)),
        ("several", several.face(now: now)),
        ("stopped", stopped.face(now: now)),
        ("idle", idle.face(now: now)),
        ("none", WatchEngine(format: WatchFormat()).face(now: now)),
      ]
      let store = WatchShots.store(WatchShots.engine(now: now))
      for (name, state) in states {
        for (ground, view) in grounds {
          save(board(state, ground: view).environmentObject(store), "\(dir)/face-\(name)-\(ground).png")
        }
      }
      save(logoBoard().environmentObject(store), "\(dir)/logo.png")
      NSLog("INWatchFaces: done")
    }

    static let grounds: [(String, AnyView)] = [
      ("black", AnyView(Color.black)),
      ("light", AnyView(LinearGradient(colors: [Color(white: 0.96), Color(red: 0.93, green: 0.90, blue: 0.84)], startPoint: .top, endPoint: .bottom))),
    ]

    static func save<V: View>(_ v: V, _ path: String) {
      let r = ImageRenderer(content: v.environment(\.colorScheme, .dark))
      r.scale = 3
      guard let img = r.cgImage,
        let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
      else { return NSLog("INWatchFaces: failed \(path)") }
      CGImageDestinationAddImage(dest, img, nil)
      CGImageDestinationFinalize(dest)
    }

    /// Three rows: full colour; a tinted face (the system keeps only the
    /// alpha of accented content and paints it the face's colour); Always-On.
    static func board(_ state: FaceState, ground: AnyView) -> some View {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(["Full colour", "Tinted face", "Always-On"], id: \.self) { mode in
          HStack(alignment: .center, spacing: 14) {
            Text(verbatim: mode).font(.system(size: 11, weight: .semibold)).foregroundStyle(.gray)
              .frame(width: 70, alignment: .leading)
            ForEach(FaceFamily.allCases, id: \.self) { family in
              let size: CGSize = [
                FaceFamily.circular: CGSize(width: 50, height: 50), .corner: CGSize(width: 44, height: 44),
                .rectangular: CGSize(width: 184, height: 74), .inline: CGSize(width: 184, height: 22),
              ][family]!
              let face = FaceView(state: state, family: family, dim: mode == "Always-On")
                .environment(\.widgetRenderingMode, mode == "Tinted face" ? .accented : .fullColor)
                .frame(width: size.width, height: size.height)
              Group {
                if mode == "Tinted face" {
                  ZStack { tint.mask(face) }
                } else if mode == "Always-On" {
                  face.opacity(0.75)
                } else {
                  face
                }
              }
              .frame(width: size.width, height: size.height)
              .padding(6)
              .background(ground)
              .clipShape(RoundedRectangle(cornerRadius: 10))
            }
          }
        }
      }
      .padding(10)
      .background(Color(white: 0.08))
    }

    static func logoBoard() -> some View {
      let grounds: [(String, AnyView)] = [
        ("Black", AnyView(Color.black)),
        ("Light face", AnyView(Color(white: 0.95))),
        ("Photo face", AnyView(LinearGradient(colors: [Color(red: 0.98, green: 0.85, blue: 0.7), Color(red: 0.6, green: 0.75, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing))),
        ("Tinted", AnyView(Color.black)),
        ("Always-On", AnyView(Color.black)),
      ]
      return VStack(alignment: .leading, spacing: 8) {
        ForEach([NinjaBeat.doze, .awake, .wary, .stamped], id: \.self) { pose in
          HStack(spacing: 8) {
            Text(verbatim: pose.rawValue).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
              .frame(width: 60, alignment: .leading)
            ForEach(grounds, id: \.0) { name, ground in
              VStack(spacing: 4) {
                HStack(spacing: 8) {
                  ForEach([18.0, 28.0, 44.0] as [CGFloat], id: \.self) { w in
                    Group {
                      if name == "Tinted" {
                        tint.mask(WatchNinja(pose: pose, width: w).environment(\.widgetRenderingMode, .accented))
                          .frame(width: w + 8, height: w * 0.62 + 8)
                      } else {
                        WatchNinja(pose: pose, width: w).environment(\.isLuminanceReduced, name == "Always-On")
                      }
                    }
                  }
                }
                .frame(width: 140, height: 56)
                .background(ground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(verbatim: name).font(.system(size: 10)).foregroundStyle(.gray)
              }
            }
          }
        }
      }
      .padding(10)
      .background(Color(white: 0.08))
    }
  }
#endif

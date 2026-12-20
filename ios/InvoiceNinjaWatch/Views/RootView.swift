import SwiftUI

/// One root per state (DECISIONS § A): redrawn when the store changes and at
/// the moments the engine says the screen changes by itself; the clocks tick
/// as system text. A change of state cross-fades in 200 ms (none in
/// Always-On or with Reduce Motion) and starts its pages from page 0 (D12).
struct RootView: View {
  @EnvironmentObject private var store: WatchStore
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.wristDim) private var dim

  var body: some View {
    let dates = store.engine.nextChanges(now: store.now, voiceOver: voiceOver).map { Date(ms: $0) }
    TimelineView(.explicit([Date()] + dates)) { context in
      let screen = store.engine.screen(now: max(context.date.ms, store.now), voiceOver: voiceOver)
      ScreenView(screen: screen)
        .id(screen.key)
        .transition(.opacity)
        .animation(reduceMotion || dim ? nil : .easeInOut(duration: 0.2), value: screen.key)
    }
    .sheet(item: noticeBinding) { notice in
      NoticeView(notice: notice)
    }
    // A hint shows at the top, below the toolbar, never over the corner
    // buttons, and takes no taps (D11).
    .overlay(alignment: .top) {
      if let hint = store.hint {
        Text(verbatim: hint)
          .font(.footnote)
          .fixedSize(horizontal: false, vertical: true)
          .padding(8)
          .background(RoundedRectangle(cornerRadius: 10).fill(WatchPalette.card))
          .padding(.top, 34)
          .scenePadding(.horizontal)
          .allowsHitTesting(false)
          .task {
            try? await Task.sleep(for: .seconds(3))
            store.clearHint()
          }
      }
    }
  }

  /// The newest refusal not yet seen in the app.
  private var noticeBinding: Binding<Notice?> {
    Binding(
      get: { store.engine.local.notices.last { !$0.seen } },
      set: { value in
        if value == nil, let n = store.engine.local.notices.last(where: { !$0.seen }) { store.seen(n) }
      })
  }
}

struct ScreenView: View {
  let screen: WatchScreen

  var body: some View {
    NavigationStack { ScreenContent(screen: screen) }
  }
}

/// A screen without its NavigationStack, which is all the render tests can
/// draw: ImageRenderer cannot flatten the stack's platform view controller,
/// and on CI's watchOS runtime that ends in a SwiftUI fatal error. [paged]
/// false draws page 0 alone (a TabView is a platform view too).
struct ScreenContent: View {
  let screen: WatchScreen
  var paged = true
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    Group {
      switch screen {
      case .looking: LookingView(launchedAt: store.launchedAt)
      case .updatePhone:
        MessageView(title: w.own("update_phone_title"), message: w.own("update_phone_body"), pose: .doze)
      case .signedOut:
        MessageView(title: w.own("sign_in_title"), message: w.own("sign_in_body"), pose: .doze)
      case .running(let m): RunningPages(model: m, paged: paged)
      case .stillOnIt(let m): RunningPages(model: m, still: true, paged: paged)
      case .several(let m): SeveralView(model: m)
      case .idle(let m):
        if store.engine.local.welcomed || m.stopped != nil { IdlePages(model: m, paged: paged) } else { WelcomeView() }
      }
    }
  }
}

/// The first run: asks on appear, at 5, 15 and 30 s and on every
/// reachability change; never a poll. After 60 s, what is most likely wrong.
struct LookingView: View {
  let launchedAt: Date
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    TimelineView(.explicit([Date(), launchedAt.addingTimeInterval(60)])) { context in
      let still = context.date.timeIntervalSince(launchedAt) >= 60
      MessageView(
        title: store.words.own(still ? "still_looking_title" : "looking_title"),
        message: store.words.own(still ? "still_looking_body" : "looking_body"), pose: .doze, spinner: true)
    }
    .task {
      for delay in [5, 10, 15] {
        try? await Task.sleep(for: .seconds(delay))
        store.transport?.look()
      }
    }
  }
}

/// A message screen (D66): the ninja, the title, the body, then the action if
/// any, as the last thing in the scroll; leading-aligned.
struct MessageView<Action: View>: View {
  let title: String
  let message: String
  let pose: NinjaBeat
  var spinner = false
  @ViewBuilder var action: () -> Action
  @Environment(\.wristDim) private var dim
  @Environment(\.wristWidth) private var width

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        WatchNinja(pose: pose, width: WristMetrics.messageNinja(width)).padding(.bottom, 4)
        Text(verbatim: title).font(.title3.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: message).font(.footnote).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if spinner && !dim { ProgressView().fixedSize().frame(maxWidth: .infinity, alignment: .leading) }
        action()
      }
      .multilineTextAlignment(.leading)
      .wristPage()
    }
  }
}

extension MessageView where Action == EmptyView {
  init(title: String, message: String, pose: NinjaBeat, spinner: Bool = false) {
    self.init(title: title, message: message, pose: pose, spinner: spinner, action: { EmptyView() })
  }
}

/// "Your timers are here" (D69): the hello once, the salute on appear, and
/// Put it on a face, which shows how. No documented API adds a face
/// (CLKWatchFaceLibrary is spike 12), so the button opens the steps. Done is
/// the checkmark in the corner.
struct WelcomeView: View {
  @EnvironmentObject private var store: WatchStore
  @Environment(\.wristDim) private var dim

  var body: some View {
    let w = store.words
    MessageView(title: w.own("found_title"), message: w.own("welcome_body"), pose: .awake) {
      NavigationLink {
        FaceStepsView()
      } label: {
        Label(w.own("put_on_face"), systemImage: "applewatch.watchface")
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, minHeight: 44)
      }
      .buttonStyle(.borderedProminent)
      .tint(WatchPalette.neutral)
      .padding(.top, 4)
    }
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button {
          store.welcomeDone()
        } label: {
          Image(systemName: "checkmark")
        }
        .accessibilityLabel(Text(verbatim: w.own("done")))
        .opacity(dim ? 0.4 : 1)
      }
    }
    .onAppear { store.salute() }
  }
}

/// Put it on a face (D69): how, since no documented API adds a face.
struct FaceStepsView: View {
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    let w = store.words
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(verbatim: w.own("put_on_face")).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: w.own("how_to_add_steps")).font(.body)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
      }
      .wristPage()
    }
  }
}

/// Not recorded (D64): the span big, ":duration on :task", why and what to
/// do; OK at the end of the scroll. The iPhone has no "Send to iPhone"
/// message in the contract yet, so the notice points there instead.
struct NoticeView: View {
  let notice: Notice
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.wristDim) private var dim

  var body: some View {
    // "1h 52m on a task" in Always-On: no name on a dimmed screen (D64).
    let lines = store.engine.noticeLines(notice, names: store.engine.namesShown(now: store.now) && !dim)
    ScrollView {
      VStack(alignment: .leading, spacing: 4) {
        Label(store.words.own("not_recorded_title"), systemImage: "exclamationmark.triangle.fill")
          .font(.headline).foregroundStyle(WatchPalette.amber)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: lines.span)
          .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
          .lineLimit(1).minimumScaleFactor(0.6)
          .environment(\.layoutDirection, .leftToRight)
          .frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: lines.on).font(.headline)
          .fixedSize(horizontal: false, vertical: true)
        Text(verbatim: lines.why).font(.footnote).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        WristButton(title: store.words.own("ok")) { dismiss() }
          .padding(.top, 6)
      }
      .multilineTextAlignment(.leading)
      .wristPage()
    }
  }
}

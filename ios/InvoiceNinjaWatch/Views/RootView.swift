import SwiftUI

/// One scrolling root per state (DESIGN.md § What the wrist does): it is
/// redrawn when the store changes and at the moments the engine says the
/// screen changes by itself; the clocks tick as system text.
struct RootView: View {
  @EnvironmentObject private var store: WatchStore
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

  var body: some View {
    let dates = store.engine.nextChanges(now: store.now, voiceOver: voiceOver).map { Date(ms: $0) }
    TimelineView(.explicit([Date()] + dates)) { context in
      ScreenView(screen: store.engine.screen(now: max(context.date.ms, store.now), voiceOver: voiceOver))
    }
    .sheet(item: noticeBinding) { notice in
      NoticeView(notice: notice)
    }
    .overlay(alignment: .bottom) {
      if let hint = store.hint {
        Text(verbatim: hint)
          .font(.footnote)
          .padding(8)
          .background(RoundedRectangle(cornerRadius: 10).fill(WatchPalette.card))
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
/// and on CI's watchOS runtime that ends in a SwiftUI fatal error.
struct ScreenContent: View {
  let screen: WatchScreen
  @EnvironmentObject private var store: WatchStore

  var body: some View {
    Group {
      switch screen {
      case .looking: LookingView(launchedAt: store.launchedAt)
      case .updatePhone: MessageView(title: store.words.own("update_phone_title"), message: store.words.own("update_phone_body"), pose: .doze)
      case .signedOut: MessageView(title: store.words.own("signed_out_title"), message: store.words.own("signed_out_body"), pose: .doze)
      case .running(let m): RunningView(model: m)
      case .stillOnIt(let m): StillOnItView(model: m)
      case .several(let m): SeveralView(model: m)
      case .idle(let m):
        if store.engine.local.welcomed || m.stopped != nil { IdleView(model: m) } else { WelcomeView() }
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
        message: store.words.own(still ? "still_looking_body" : "looking_body"), pose: .doze)
    }
    .task {
      for delay in [5, 10, 15] {
        try? await Task.sleep(for: .seconds(delay))
        store.transport?.look()
      }
    }
  }
}

struct MessageView: View {
  let title: String
  let message: String
  let pose: NinjaBeat

  var body: some View {
    ScrollView {
      VStack(spacing: 8) {
        NinjaHero(pose: pose, width: 44)
        Text(verbatim: title).font(.headline).multilineTextAlignment(.center)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity)
    }
  }
}

/// "Your timers are here": the hello once, how to put the ninja on a face.
/// No documented API adds a face (CLKWatchFaceLibrary is spike 12) and the
/// Smart Stack's Auto-Launch is spike 11, so neither is offered.
struct WelcomeView: View {
  @EnvironmentObject private var store: WatchStore
  @State private var steps = false

  var body: some View {
    ScrollView {
      VStack(spacing: 8) {
        NinjaHero(pose: .awake, width: 44)
        Text(verbatim: store.words.own("found_title")).font(.headline).multilineTextAlignment(.center)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: store.words.own("found_body")).font(.footnote).foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
        if steps {
          Text(verbatim: store.words.own("how_to_add_steps")).font(.footnote).multilineTextAlignment(.leading)
        } else {
          WristButton(title: store.words.own("how_to_add")) { steps = true }
        }
        WristButton(title: store.words.own("done")) { store.welcomeDone() }
      }
    }
    .onAppear { store.salute() }
  }
}

/// "Not recorded · 9:14 – 11:06 AM (1h 52m) on Logo revisions: the task
/// changed on another device". The iPhone has no "Send to iPhone" message in
/// the contract yet, so the notice points there instead.
struct NoticeView: View {
  let notice: Notice
  @EnvironmentObject private var store: WatchStore
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        Text(verbatim: store.words.own("not_recorded_title")).font(.headline)
          .foregroundStyle(WatchPalette.amber)
          .accessibilityAddTraits(.isHeader)
        Text(verbatim: store.engine.text(notice, names: store.engine.namesShown(now: store.now)))
          .wristName()
          .font(.body)
        Text(verbatim: store.words.own("check_phone")).font(.footnote).foregroundStyle(.secondary)
        WristButton(title: store.words.own("ok")) { dismiss() }
      }
    }
  }
}

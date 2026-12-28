import AppKit
import SwiftUI

/// Keep visible inactive windows animated at a lower frame rate (e.g. on
/// a second monitor); stop entirely when hidden/minimized/occluded.
enum BackgroundWindowActivity: Equatable {
    case hidden, visibleInactive, foreground
}

enum BackgroundMotionPolicy {
    static func frameRate(animated: Bool, reduceMotion: Bool, reduceTransparency: Bool,
                          activity: BackgroundWindowActivity) -> Double? {
        guard animated && !reduceMotion && !reduceTransparency else { return nil }
        switch activity {
        case .hidden: return nil
        case .visibleInactive: return 10
        case .foreground: return 30
        }
    }
}

/// One explicit monotonic frame source for aurora and snow. TimelineView's
/// cached Canvas could stop invalidating after the initial render. Publish the
/// actual phase so the Canvas receives a changing value on every running tick.
/// While paused the timer is destroyed, not simply hidden.
@MainActor
final class BackgroundFrameDriver: ObservableObject {
    @Published private(set) var phase: TimeInterval = 0
    private var clock = BackgroundMotionClock()
    private var timer: Timer?
    private var currentRate: Double?

    func setFrameRate(_ rate: Double?) {
        guard currentRate != rate else { return }
        let now = ProcessInfo.processInfo.systemUptime
        timer?.invalidate()
        timer = nil
        currentRate = rate
        if let rate, rate > 0 {
            // Changing visible cadence does not reset or stop the phase.
            clock.setRunning(true, at: now)
            phase = clock.time(at: now)
            let frameTimer = Timer(timeInterval: 1.0 / rate, repeats: true) { [weak self] timer in
                // Only registered with the main run loop.
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated {
                    self.phase = self.clock.time(at: ProcessInfo.processInfo.systemUptime)
                }
            }
            frameTimer.tolerance = 0.003
            // Common modes keep animation advancing during normal UI interaction.
            RunLoop.main.add(frameTimer, forMode: .common)
            timer = frameTimer
        } else {
            clock.setRunning(false, at: now)
            phase = clock.time(at: now)
        }
    }
}

/// Keep frame invalidation local to the animated Canvas so the grain, vignette,
/// controls, and glass cards are not rebuilt on every tick.
struct BackgroundMotionCanvas: View {
    @StateObject private var driver = BackgroundFrameDriver()
    let frameRate: Double?
    let render: (inout GraphicsContext, CGSize, TimeInterval) -> Void

    var body: some View {
        let framePhase = driver.phase
        Canvas { context, size in
            render(&context, size, framePhase)
        }
        .onChange(of: frameRate, initial: true) { _, rate in
            driver.setFrameRate(rate)
        }
        .onDisappear {
            driver.setFrameRate(nil)
        }
    }
}

/// Native window visibility. ScenePhase alone isn't sufficient on desktop:
/// a minimized or fully occluded window may still belong to an active scene.
/// This view is noninteractive and never controls another app or window.
struct BackgroundWindowVisibility: NSViewRepresentable {
    @Binding var activity: BackgroundWindowActivity

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.report = { value in activity = value }
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.report = { value in activity = value }
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        view.report = nil
        NotificationCenter.default.removeObserver(view)
    }

    final class ObserverView: NSView {
        var report: ((BackgroundWindowActivity) -> Void)?
        private var lastValue: BackgroundWindowActivity?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let nc = NotificationCenter.default
            nc.removeObserver(self)
            if let window {
                for name in [
                    NSWindow.didChangeOcclusionStateNotification,
                    NSWindow.didMiniaturizeNotification,
                    NSWindow.didDeminiaturizeNotification,
                    NSWindow.didBecomeKeyNotification,
                    NSWindow.didResignKeyNotification,
                    NSWindow.willCloseNotification
                ] {
                    nc.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: window)
                }
                for name in [
                    NSApplication.didBecomeActiveNotification,
                    NSApplication.didResignActiveNotification,
                    NSApplication.didHideNotification,
                    NSApplication.didUnhideNotification
                ] {
                    nc.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: nil)
                }
            }
            publish()
        }

        @objc private func activityChanged(_ notification: Notification) {
            publish()
        }

        private func publish() {
            // Defer the binding update until SwiftUI has finished constructing
            // the containing view; re-read actual state to avoid stale events.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let value: BackgroundWindowActivity
                if let window = self.window, window.isVisible, !window.isMiniaturized,
                   !NSApp.isHidden, window.occlusionState.contains(.visible) {
                    value = NSApp.isActive ? .foreground : .visibleInactive
                } else {
                    value = .hidden
                }
                guard self.lastValue != value else { return }
                self.lastValue = value
                self.report?(value)
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

// Shared constants: bundled resources, log folder, the drawing clock, and the notch's size and position.

import AppKit
import SwiftUI

/// The bundled media adapter: a Perl script plus its framework (github.com/ungive/mediaremote-adapter, BSD-3).
let adapterScript = Bundle.main.resourceURL?.appendingPathComponent("mediaremote-adapter.pl").path ?? ""
let adapterFramework = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework").path ?? ""

/// ~/Library/Logs/Liqviz: the helpers' logs.
let logDir: URL = {
    let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Liqviz")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}()

/// One clock for every animated view: at most 60 fps (the display can run at 120), stopped while nothing plays.
enum DrawClock { nonisolated(unsafe) static var paused = false }
extension TimelineSchedule where Self == AnimationTimelineSchedule {
    static var drawClock: AnimationTimelineSchedule { .animation(minimumInterval: 1.0 / 60, paused: DrawClock.paused) }
}

/// The three visualizers. The raw values are the stored choice (UserDefaults "visualizer"): numbers from the
/// early experiments, kept so existing installs keep their choice.
enum Visualizer: Int, CaseIterable {
    case waves = 22, strands = 21, calm = 17

    var title: String {
        switch self {
        case .waves: "Stem waves"
        case .strands: "Stem strands"
        case .calm: "Calm glass (lyrics only)"
        }
    }
    /// Needs the stem separator running.
    var usesStems: Bool { self != .calm }

    static var saved: Visualizer {
        Visualizer(rawValue: UserDefaults.standard.integer(forKey: "visualizer")) ?? .waves
    }
}

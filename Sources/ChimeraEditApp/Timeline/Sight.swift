import EditCore
import Foundation

/// What the timeline is drawn from besides the scene: copies of the state that can change at any time. Drawing and layout read nothing
/// else. (From macOS 26 on the system watches what they read, and would do both a second time after every change.)
struct Sight: Equatable {
    var left = 0.0, perSecond = 90.0, top = 0.0, width = 1000.0
    var rows = TimelineState.Rows.medium
    var opened: Set<ID> = [], shown: Set<String>?
    var selection: Set<ID> = [], lead: ID?
    var transition: TransitionRef?, marker: ID?, edge: ClipEdge?
    /// Properties whose curves are open.
    var curves: Set<PropRef> = []

    func x(_ t: Double) -> Double { (t - left) * perSecond }
    func time(_ x: Double) -> Double { left + x / perSecond }
}

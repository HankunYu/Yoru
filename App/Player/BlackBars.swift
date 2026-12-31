import Foundation

/// The black bars that are part of the file, as a share of the picture on each side. Taken
/// from how deep the black is along a few lines, and held on to until another size has been
/// seen for a while: a dark scene looks like bars too, and subtitles stand in them.
struct BlackBars: Equatable {
    /// Of the height at the top and at the bottom, of the width at the left and the right.
    private(set) var vertical: Float = 0
    private(set) var horizontal: Float = 0

    private var rows = Axis()
    private var columns = Axis()

    private struct Axis: Equatable {
        static let hold = 2.0
        static let tolerance: Float = 0.005

        var isKnown = false
        var next: Float = 0
        var since: Double?

        /// - Parameter depths: Along the lines from both sides, below zero for only black.
        /// - Returns: The new size once it is certain.
        mutating func update(_ depths: ArraySlice<Float>, from current: Float, at time: Double) -> Float? {
            // Bars are alike on both sides, so that the line which meets the picture
            // first is right. The others cross something dark.
            guard var depth = depths.filter({ $0 >= 0 }).min() else {
                since = nil
                return nil
            }
            if depth < 0.01 { depth = 0 }
            if !isKnown {
                isKnown = true
                return depth
            }
            guard abs(depth - current) > Self.tolerance else {
                since = nil
                return nil
            }
            guard let since, abs(depth - next) <= Self.tolerance else {
                next = depth
                self.since = time
                return nil
            }
            guard time - since >= Self.hold else { return nil }
            self.since = nil
            return depth
        }
    }

    /// - Parameter depths: Equally many lines from the top, the bottom, the left and the right.
    /// - Returns: Whether the bars are taken to be of another size now.
    mutating func update(_ depths: [Float], at time: Double) -> Bool {
        let old = (vertical, horizontal)
        let half = depths.count / 2
        if let depth = rows.update(depths[..<half], from: vertical, at: time) { vertical = depth }
        if let depth = columns.update(depths[half...], from: horizontal, at: time) { horizontal = depth }
        return old != (vertical, horizontal)
    }
}

import Foundation

/// Tells the last of several overlapping requests from the earlier ones, whose answers no longer count.
struct Latest {
    private var last = 0
    mutating func begin() -> Int { last += 1; return last }
    func isLast(_ request: Int) -> Bool { request == last }
}

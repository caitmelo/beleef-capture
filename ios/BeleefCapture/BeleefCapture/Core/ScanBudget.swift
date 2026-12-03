import Foundation

/// Keeps a very long scan inside the phone's memory and storage: once a list of stills or samples
/// passes its budget, only every second one is kept, then every fourth, and so on.
public enum ScanBudget {
    /// Stills kept from the walk outside before thinning starts (about 450 m of walking).
    public static let outdoorStills = 900

    /// Whether the item about to be added should be kept, given how many are already held.
    /// Up to `budget` everything is kept; from there one in 2, then one in 4 after twice the budget
    /// has been offered, and so on. `offered` counts every item seen so far, kept or not.
    public static func keeps(offered: Int, budget: Int) -> Bool {
        guard budget > 0, offered >= budget else { return true }
        var stride = 2
        var ceiling = budget * 2
        while offered >= ceiling, stride < 64 {
            stride *= 2
            ceiling *= 2
        }
        return offered % stride == 0
    }

    /// How many are kept out of `offered` under this rule.
    public static func kept(offered: Int, budget: Int) -> Int {
        var n = 0
        for i in 0..<max(0, offered) where keeps(offered: i, budget: budget) { n += 1 }
        return n
    }
}

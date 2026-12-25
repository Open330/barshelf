extension Int {
    /// Non-crashing `Double` → `Int`. Swift's `Int(_:)` ends the app on NaN,
    /// infinity, and finite values out of range, all of which a widget's
    /// output, a settings file, or a typed number can hold. NaN is 0.
    public init(saturating value: Double) {
        if value.isNaN {
            self = 0
        } else if value >= Double(Int.max) {
            self = .max
        } else if value <= Double(Int.min) {
            self = .min
        } else {
            self = Int(value)
        }
    }
}

extension Int {
    /// Non-crashing `Double` → `Int`. Swift's `Int(_:)` ends the app on NaN,
    /// infinity, and finite values out of range, all of which a widget's
    /// output, a settings file, or a typed number can hold. NaN is 0.
    /// A function, not an initializer: a second `Double` initializer makes
    /// `map(Int.init)` ambiguous.
    public static func saturating(_ value: Double) -> Int {
        if value.isNaN { return 0 }
        if value >= Double(Int.max) { return .max }
        if value <= Double(Int.min) { return .min }
        return Int(value)
    }
}

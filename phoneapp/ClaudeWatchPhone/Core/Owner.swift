import LocalAuthentication

/// Asks whether the person holding the phone is its owner. Face ID, else the
/// passcode.
enum Owner {
    static func check(_ reason: String) async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    /// Without a passcode there is nothing to check.
    static var canCheck: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
}

import Foundation
import LocalAuthentication

final class BiometricAuth {
    static func authenticate(reason: String) async -> (success: Bool, error: String?) {
        let context = LAContext()
        var authError: NSError?

        // Supports Touch ID, Apple Watch, and macOS user password fallback
        let policy: LAPolicy = .deviceOwnerAuthentication
        guard context.canEvaluatePolicy(policy, error: &authError) else {
            return (false, authError?.localizedDescription ?? "Authentication unavailable on this Mac.")
        }

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                continuation.resume(returning: (success, error?.localizedDescription))
            }
        }
    }
}

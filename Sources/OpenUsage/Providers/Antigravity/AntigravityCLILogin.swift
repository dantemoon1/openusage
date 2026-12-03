import Foundation

/// Connects an account to the official Antigravity CLI. There is nothing to paste and nothing to store: the
/// CLI answers one read with the sign-in it already holds, and the account keeps a marker instead of a
/// secret. The read is what proves the CLI is installed, new enough, and signed in.
struct AntigravityCLILogin: ProviderLogin {
    var antigravity: any AntigravityUsageReading = AntigravityUsageClient()

    func login(
        prompt: @Sendable (LoginPrompt) async -> Void,
        pastedCode: AsyncStream<String>
    ) async throws -> (label: String, credential: AccountCredential) {
        _ = try await antigravity.read()
        return (ProviderKind.antigravity.displayName, .cli)
    }
}

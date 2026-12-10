import Foundation

/// Connects an account to the official Antigravity CLI already signed in on this Mac. There is nothing
/// to paste and no browser to drive: one read through `agy usage --json` proves the CLI is installed,
/// new enough, and signed in, and the account keeps a `.cli` marker instead of a secret. The profile
/// sign-in in `AntigravityLogin` remains for private-profile accounts saved by upstream betas.
struct AntigravityTerminalLogin: ProviderLogin {
    var cli = AntigravityCLI()

    func login(
        prompt: @Sendable (LoginPrompt) async -> Void, pastedCode: AsyncStream<String>
    ) async throws -> (label: String, credential: AccountCredential) {
        _ = try await cli.usageTerminal()
        try Task.checkCancellation()
        return (ProviderKind.antigravity.displayName, .cli)
    }
}

import Foundation

extension CodexRuntime {
    public nonisolated static let codexInstallCommand = "brew install codex"

    public nonisolated static func launchDeviceAuthInTerminal() throws {
        guard defaultExecutableResolver() != nil else {
            throw CodexRuntimeError.binaryNotFound
        }

        try launchTerminalCommand("codex login --device-auth")
    }

    public nonisolated static func launchCodexInstallInTerminal() throws {
        guard let homebrewPath = homebrewExecutablePath() else {
            throw CodexRuntimeError.invalidResponse(
                "Homebrew was not found. Install Homebrew first, then run `\(codexInstallCommand)`."
            )
        }

        let command = "\(homebrewPath) install codex && codex --version"
        try launchTerminalCommand(command)
    }

    private nonisolated static func launchTerminalCommand(_ command: String) throws {
        let escapedCommand = applescriptEscaped(command)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [
            "-e", "tell application \"Terminal\" to do script \"\(escapedCommand)\"",
            "-e", "tell application \"Terminal\" to activate",
        ]
        try process.run()
    }

    private nonisolated static func homebrewExecutablePath(
        fileManager: FileManager = .default
    ) -> String? {
        let candidates = [
            "/opt/homebrew/bin/brew",
            "/usr/local/bin/brew",
        ]
        return candidates.first(where: { fileManager.isExecutableFile(atPath: $0) })
    }

    private nonisolated static func applescriptEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    static func detectRuntimeVersion(executablePath: String) async throws -> RuntimeVersionInfo? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["--version"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        let stdoutData = try stdoutPipe.fileHandleForReading.readToEnd() ?? Data()
        let stderrData = try stderrPipe.fileHandleForReading.readToEnd() ?? Data()
        let mergedOutput = String(data: stdoutData + stderrData, encoding: .utf8)
        return RuntimeVersionInfo.parse(from: mergedOutput)
    }

    /// Parses `codex features list` output (`name  stage  true|false` per line) into name → enabled.
    public nonisolated static func parseFeatureStates(_ output: String) -> [String: Bool] {
        var states: [String: Bool] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let columns = line.split(whereSeparator: \.isWhitespace)
            guard columns.count >= 2, let last = columns.last else { continue }
            switch last {
            case "true": states[String(columns[0])] = true
            case "false": states[String(columns[0])] = false
            default: continue
            }
        }
        return states
    }

    /// Every disabled feature must be one the installed CLI knows and reports as off; Codex
    /// silently ignores unknown `features.*` keys, so a renamed feature would otherwise stay on.
    public nonisolated static func confirmDisabledFeatures(
        _ disabledFeatures: Set<String>,
        reportedStates: [String: Bool]
    ) throws {
        for feature in disabledFeatures.sorted() where reportedStates[feature] != false {
            throw CodexRuntimeError.disabledFeatureNotConfirmed(feature)
        }
    }

    static func verifyDisabledFeatures(
        executablePath: String,
        disabledFeatures: Set<String>,
        environment: [String: String]
    ) throws {
        guard !disabledFeatures.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = Array(try appServerArguments(disabledFeatures: disabledFeatures).dropFirst()) + ["features", "list"]
        process.environment = environment
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let stdoutData = try stdoutPipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CodexRuntimeError.disabledFeatureNotConfirmed("codex features list exited \(process.terminationStatus)")
        }
        try confirmDisabledFeatures(
            disabledFeatures,
            reportedStates: parseFeatureStates(String(decoding: stdoutData, as: UTF8.self))
        )
    }

    nonisolated static func authMode(fromAccountType type: String) -> RuntimeAuthMode {
        switch type.lowercased() {
        case "apikey":
            .apiKey
        case "chatgpt":
            .chatGPT
        case "chatgptauthtokens":
            .chatGPTAuthTokens
        default:
            .unknown
        }
    }
}

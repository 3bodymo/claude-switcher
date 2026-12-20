import Foundation

enum Rules {
    static let sharedItems = ["skills", "CLAUDE.md", "settings.json", "plugins"]

    static func isValidProfileName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...32).contains(scalars.count) else { return false }
        guard name.lowercased() != "default" else { return false }
        guard let first = scalars.first, isASCIILetter(first) else { return false }
        return scalars.allSatisfy { isASCIILetter($0) || isASCIIDigit($0) || $0 == "-" || $0 == "_" }
    }

    static func planLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "unknown" else { return nil }
        switch trimmed.lowercased() {
        case "max": return "Max"
        case "pro": return "Pro"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "free": return "Free"
        case "ultra": return "Ultra"
        default:
            return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        }
    }

    static func shellSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func appleQuote(_ value: String) -> String {
        let flattened = value
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let escaped = flattened
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func clip(_ text: String, limit: Int = 240) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 1)) + "…"
    }

    static func terminalCommand(
        binary: String,
        configDir: String?,
        workingDirectory: String? = nil,
        resumePath: String? = nil,
        subcommand: String? = nil
    ) -> String {
        var parts: [String] = []
        if let workingDirectory, !workingDirectory.isEmpty {
            parts.append("cd \(shellSingleQuote(workingDirectory))")
        }
        if let configDir {
            parts.append("export CLAUDE_CONFIG_DIR=\(shellSingleQuote(configDir))")
        } else {
            parts.append("unset CLAUDE_CONFIG_DIR")
        }
        var execPart = "exec \(shellSingleQuote(binary))"
        if let resumePath {
            execPart += " --resume \(shellSingleQuote(resumePath))"
        }
        if let subcommand {
            execPart += " \(subcommand)"
        }
        parts.append(execPart)
        return parts.joined(separator: " && ")
    }

    /// Google (and the other browser sign-ins) come back as a `claude://` link that only the window which started it will accept.
    static func isLoginCallback(_ url: URL) -> Bool {
        guard url.scheme?.caseInsensitiveCompare("claude") == .orderedSame else { return false }
        let blob = ((url.host ?? "") + url.path).lowercased()
        return blob.contains("google-auth")
            || blob.contains("magic-link")
            || blob.contains("sso-callback")
            || blob.contains("apple-callback")
    }

    static func runningInstances(from output: String) -> [RunningInstance] {
        output.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let command = String(line)
            guard let executable = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else {
                return nil
            }
            guard executable.hasSuffix("/Contents/MacOS/Claude") else { return nil }
            return RunningInstance(dataDir: userDataDir(in: command))
        }
    }

    static func userDataDir(in command: String) -> String? {
        let flag = "--user-data-dir="
        if let range = command.range(of: flag) {
            var rest = String(command[range.upperBound...])
            if let end = rest.range(of: " --") {
                rest = String(rest[..<end.lowerBound])
            }
            let cleaned = cleanPath(rest)
            return cleaned.isEmpty ? nil : cleaned
        }
        let parts = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let index = parts.firstIndex(of: "--user-data-dir"), index + 1 < parts.count else {
            return nil
        }
        let cleaned = cleanPath(parts[index + 1])
        return cleaned.isEmpty ? nil : cleaned
    }

    static func samePath(_ lhs: String, _ rhs: String) -> Bool {
        !pathVariants(lhs).isDisjoint(with: pathVariants(rhs))
    }

    static func parseAuthStatus(_ output: String, status: Int32) -> AuthSnapshot {
        guard let object = firstJSONObject(in: output) else {
            if status != 0 {
                return AuthSnapshot(email: nil, plan: nil, org: nil, loggedIn: false, failed: true)
            }
            return .unread
        }
        let email = nonEmpty(object["email"] as? String)
        let plan = nonEmpty(object["subscriptionType"] as? String) ?? nonEmpty(object["subscription"] as? String)
        let org = nonEmpty(object["orgName"] as? String)
        let loggedIn = (object["loggedIn"] as? Bool) ?? (email != nil)
        return AuthSnapshot(email: email, plan: plan, org: org, loggedIn: loggedIn, failed: false)
    }

    static func statusLine(for snapshot: AuthSnapshot?, pending: Bool, cliInstalled: Bool) -> String {
        if pending && snapshot == nil {
            return "Checking sign-in…"
        }
        guard let snapshot else {
            return cliInstalled ? "Sign-in not checked yet" : "Install Claude Code to see this account"
        }
        if snapshot.failed {
            return "Could not read sign-in"
        }
        var parts: [String] = []
        if let email = snapshot.email {
            parts.append(email)
        }
        if let plan = planLabel(snapshot.plan) {
            parts.append(plan)
        }
        if let org = snapshot.org {
            parts.append(org)
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        return snapshot.loggedIn ? "Signed in" : "Not signed in"
    }

    private static func firstJSONObject(in output: String) -> [String: Any]? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}") else {
            return nil
        }
        let slice = Data(output[start...end].utf8)
        return (try? JSONSerialization.jsonObject(with: slice)) as? [String: Any]
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func cleanPath(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    private static func pathVariants(_ path: String) -> Set<String> {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let url = URL(fileURLWithPath: trimmed)
        var values: Set<String> = []
        for candidate in [url.standardizedFileURL.path, url.resolvingSymlinksInPath().standardizedFileURL.path] {
            values.insert(candidate)
            if candidate.count > 1, candidate.hasSuffix("/") {
                values.insert(String(candidate.dropLast()))
            }
        }
        return values
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)
    }

    private static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 48 && scalar.value <= 57
    }
}

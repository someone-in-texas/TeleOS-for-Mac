import Foundation

/// Quiet is an explicit publishing choice for the native app. A phrase in a
/// title, an example in prose or an ambiguous trailer block stays visible.
enum ConsoleUpdatePolicy {
    static func isQuiet(_ message: String) -> Bool {
        let lines = message.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
        let blank: (Substring) -> Bool = { $0.allSatisfy { $0 == " " || $0 == "\t" } }
        guard let end = lines.lastIndex(where: { !blank($0) }),
            let separator = lines[..<end].lastIndex(where: blank),
            lines[..<separator].contains(where: { !blank($0) })
        else { return false }
        var quiet = false
        for line in lines[(separator + 1)...end] {
            guard let colon = line.firstIndex(of: ":"), colon > line.startIndex,
                line[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                !blank(line[line.index(after: colon)...])
            else { return false }
            if line[..<colon].lowercased() == "teleos-update" {
                guard !quiet, line == "TeleOS-Update: quiet" else { return false }
                quiet = true
            }
        }
        return quiet
    }
}

extension GitHubClient {
    private struct ConsoleCommit: Decodable {
        struct Details: Decodable { let message: String }
        struct Parent: Decodable { let sha: String }
        let sha: String
        let commit: Details
        let parents: [Parent]
    }

    /// Review and install the immutable revision of the verified tip. Only
    /// the notification and its dismissal key follow the last regular commit.
    public func checkedUpdate(for item: InstalledPackage, pin: ShopPin? = nil) async throws
        -> (release: GitHubRelease, reminder: GitHubRelease?)
    {
        let release = try await candidate(for: item, pin: pin)
        guard item.kind == .system, let installed = item.revision else { return (release, release) }
        let tip = release.revision
        guard tip.commit != installed.commit else { return (release, nil) }

        // Follow first parents from a GitHub-provided SHA. Never send a
        // potentially unpublished local commit to GitHub. A merge represents
        // one update on this branch, controlled by its own trailer.
        let invalid = CartridgeError("Couldn’t verify TeleOS commit history. Check the branch and try again.")
        var next = tip.commit
        var visited = Set<String>()
        for _ in 0..<4 {
            let page = try await json([ConsoleCommit].self, tip.source, "/commits?sha=\(next)&per_page=30")
            guard page.first?.sha == next, page.count <= 30 else { throw invalid }
            var history = [String: ConsoleCommit]()
            for entry in page {
                guard GitRevision.validCommit(entry.sha), history[entry.sha] == nil else { throw invalid }
                history[entry.sha] = entry
            }
            while let entry = history[next] {
                try Task.checkCancellation()
                guard visited.insert(next).inserted else { throw invalid }
                if !ConsoleUpdatePolicy.isQuiet(entry.commit.message) {
                    if next == tip.commit { return (release, release) }
                    let change = try GitRevision(source: tip.source, branch: tip.branch, commit: next)
                    let branch = Branch(repositoryID: release.repositoryID, ownerID: release.ownerID, tip: change)
                    let reminder = try await inspect(branch, kind: .system)
                    try item.verify(reminder)
                    return (release, reminder)
                }
                guard let parent = entry.parents.first?.sha, GitRevision.validCommit(parent),
                    parent.contains(where: { $0 != "0" }),
                    !visited.contains(parent)
                else { throw invalid }
                if parent == installed.commit { return (release, nil) }
                next = parent
            }
        }
        throw CartridgeError(
            "Couldn’t confirm an update within the history limit. Review the TeleOS branch manually.")
    }
}

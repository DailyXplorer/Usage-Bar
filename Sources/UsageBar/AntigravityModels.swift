import Foundation

struct AntigravityUsageOutput: Decodable, Sendable {
    struct Command: Decodable, Sendable {
        let name: String?
        let data: Payload?
    }

    struct Payload: Decodable, Sendable {
        let groups: [Group]?
    }

    struct Group: Decodable, Sendable {
        let name: String?
        let description: String?
        let buckets: [Bucket]?
    }

    struct Bucket: Decodable, Sendable {
        let id: String?
        let name: String?
        let description: String?
        let window: String?
        let remainingFraction: Double?
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case id, name, description, window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }

    let status: String?
    let command: Command?
    let planTier: String?

    enum CodingKeys: String, CodingKey {
        case status, command
        case planTier = "plan_tier"
    }
}

struct AntigravityUsageSnapshot: Sendable {
    let output: AntigravityUsageOutput
    let plan: String?
}

enum AntigravityLimits {
    static let sessionWindowSeconds = 5 * 60 * 60
    static let weeklyWindowSeconds = 7 * 24 * 60 * 60

    static func planName(tierName: String?, tierID: String?) -> String? {
        if let trimmed = tierName?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        guard let rawID = tierID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawID.isEmpty else {
            return nil
        }
        if rawID.contains("ultra") { return "Ultra" }
        if rawID.contains("enterprise") { return "Enterprise" }
        if rawID.contains("pro") { return "Pro" }
        if rawID.contains("plus") { return "Plus" }
        if rawID.contains("free") { return "Free" }
        return nil
    }

    static func buckets(from output: AntigravityUsageOutput, now: Date = Date()) -> [LimitBucket] {
        guard let groups = output.command?.data?.groups else { return [] }
        var result: [LimitBucket] = []
        for group in groups {
            for entry in group.buckets ?? [] {
                guard isGeminiBucket(entry, in: group),
                      let bucket = makeBucket(from: entry, now: now) else {
                    continue
                }
                result.append(bucket)
            }
        }
        return result.sorted { rank($0.kind) < rank($1.kind) }
    }

    static func relabeled(_ bucket: LimitBucket) -> LimitBucket {
        guard bucket.provider == .antigravity else { return bucket }
        let nextName: String
        switch bucket.kind {
        case .session:
            nextName = WindowLabels.currentSession
        case .weekly:
            nextName = WindowLabels.weeklyLimit
        default:
            return bucket
        }
        guard nextName != bucket.name else { return bucket }
        return LimitBucket(
            provider: bucket.provider,
            kind: bucket.kind,
            scope: bucket.scope,
            name: nextName,
            usedPercent: bucket.usedPercent,
            resetAt: bucket.resetAt,
            resetAfterSeconds: bucket.resetAfterSeconds,
            limitWindowSeconds: bucket.limitWindowSeconds,
            reached: bucket.reached,
            detail: bucket.detail
        )
    }

    private static func isGeminiBucket(
        _ bucket: AntigravityUsageOutput.Bucket,
        in group: AntigravityUsageOutput.Group
    ) -> Bool {
        let id = bucket.id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if id.hasPrefix("3p-") {
            return false
        }
        if id.hasPrefix("gemini") {
            return true
        }
        let groupName = group.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if groupName.contains("claude") || groupName.contains("gpt") {
            return false
        }
        return groupName.contains("gemini")
    }

    private static func makeBucket(
        from entry: AntigravityUsageOutput.Bucket,
        now: Date
    ) -> LimitBucket? {
        guard let fraction = entry.remainingFraction, fraction.isFinite else { return nil }
        let clampedRemaining = max(0, min(1, fraction))
        let usedPercent = clampPercent((1 - clampedRemaining) * 100)
        let reached = clampedRemaining <= 0
        let kind = bucketKind(window: entry.window, id: entry.id)
        let resetAt = parseResetTime(entry.resetTime)
        return LimitBucket(
            provider: .antigravity,
            kind: kind,
            scope: entry.id,
            name: label(for: kind, fallback: entry.name),
            usedPercent: reached ? 100 : usedPercent,
            resetAt: resetAt,
            resetAfterSeconds: secondsUntil(resetAt, from: now),
            limitWindowSeconds: windowSeconds(for: kind),
            reached: reached
        )
    }

    private static func bucketKind(window: String?, id: String?) -> LimitBucket.Kind {
        let normalizedWindow = window?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let normalizedID = id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if normalizedWindow == "5h" || normalizedID.hasSuffix("-5h") {
            return .session
        }
        if normalizedWindow == "weekly" || normalizedID.hasSuffix("-weekly") {
            return .weekly
        }
        return .other
    }

    private static func label(for kind: LimitBucket.Kind, fallback: String?) -> String {
        switch kind {
        case .session:
            return WindowLabels.currentSession
        case .weekly:
            return WindowLabels.weeklyLimit
        default:
            if let fallback = fallback?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
                return fallback
            }
            return "Gemini Quota"
        }
    }

    private static func windowSeconds(for kind: LimitBucket.Kind) -> Int? {
        switch kind {
        case .session:
            return sessionWindowSeconds
        case .weekly:
            return weeklyWindowSeconds
        default:
            return nil
        }
    }

    private static func rank(_ kind: LimitBucket.Kind) -> Int {
        switch kind {
        case .session:
            return 0
        case .weekly:
            return 1
        default:
            return 2
        }
    }

    private static func parseResetTime(_ raw: String?) -> Date? {
        guard let date = ISODate.parse(raw), date.timeIntervalSince1970 > 0 else {
            return nil
        }
        return date
    }

    private static func clampPercent(_ value: Double) -> Int {
        Int(max(0, min(100, value.rounded())))
    }

    private static func secondsUntil(_ date: Date?, from now: Date) -> Int? {
        guard let date else { return nil }
        return max(0, Int(date.timeIntervalSince(now).rounded()))
    }
}

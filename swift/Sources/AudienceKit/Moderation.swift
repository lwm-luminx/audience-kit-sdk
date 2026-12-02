import AudienceCore
import Foundation

// ReportTarget, ReportResult and ReportCopy live in AudienceCore (Reporting.swift), so the staff apps share them.

extension AudienceSession {
    /// Files a report with the audience's admins (App Store guideline 1.2, Google Play's user-generated content
    /// policy): `reportContent`. With `block`, the person behind it is blocked too, when there is one. `reason` is
    /// optional; offer ``ReportCopy/reasons``.
    @discardableResult
    public func reportContent(_ target: ReportTarget, id: String, reason: String? = nil,
                              block: Bool = false) async throws -> ReportResult {
        struct Response: Decodable, Sendable { let reportContent: ReportResult? }
        let query = """
            mutation ReportContent($targetType: ReportTarget!, $targetId: ID!, $reason: String, $block: Boolean) {
              reportContent(input: { targetType: $targetType, targetId: $targetId, reason: $reason, block: $block }) {
                reported
                blocked
              }
            }
            """
        return try await graphQL(query,
                                 variables: ["targetType": .string(target.rawValue), "targetId": .string(id),
                                             "reason": reason.map { .string($0) } ?? .null, "block": .bool(block)],
                                 operationName: "ReportContent", as: Response.self).reportContent ?? ReportResult()
    }

    /// Blocks a member (their user id): they and the signed-in person stop seeing each other's messages.
    public func blockUser(_ userID: String) async throws {
        struct Response: Decodable, Sendable {}
        _ = try await graphQL("mutation BlockUser($userId: ID!) { blockUser(input: { userId: $userId }) { blockedUsers { id } } }",
                              variables: ["userId": .string(userID)], operationName: "BlockUser", as: Response.self)
    }

    /// Unblocks a member blocked with ``blockUser(_:)`` or a report.
    public func unblockUser(_ userID: String) async throws {
        struct Response: Decodable, Sendable {}
        _ = try await graphQL("mutation UnblockUser($userId: ID!) { unblockUser(input: { userId: $userId }) { blockedUsers { id } } }",
                              variables: ["userId": .string(userID)], operationName: "UnblockUser", as: Response.self)
    }
}

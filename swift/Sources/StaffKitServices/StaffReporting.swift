import Foundation

/// Reporting and blocking from the staff apps (App Store guideline 1.2): the same `reportContent`, `blockUser` and
/// `unblockUser` mutations the consumer apps use, on the staff endpoint. They need a person signed in (the
/// `users:write:self` grant every signed-in member holds there); a Velvet venue device has no person behind it, so
/// offer them only when ``isVenueDevice`` is false.
extension AudienceManagementSession {
    /// Files a report with the audience's admins, who see it in the console's Reports queue at once. With `block`, the
    /// person behind it (a message's sender, a comment's author) is blocked too. `reason` is optional; offer
    /// ``ReportCopy/reasons``.
    @discardableResult
    public func reportContent(_ target: ReportTarget, id: String, reason: String? = nil,
                              block: Bool = false) async throws -> ReportResult {
        struct Response: Decodable, Sendable { let reportContent: ReportResult? }
        let query = """
            mutation StaffReportContent($targetType: ReportTarget!, $targetId: ID!, $reason: String, $block: Boolean) {
              reportContent(input: { targetType: $targetType, targetId: $targetId, reason: $reason, block: $block }) {
                reported
                blocked
              }
            }
            """
        return try await graphQL(query,
                                 variables: ["targetType": .string(target.rawValue), "targetId": .string(id),
                                             "reason": reason.map { .string($0) } ?? .null, "block": .bool(block)],
                                 as: Response.self).reportContent ?? ReportResult()
    }

    /// Blocks someone by user id: neither sees the other's comments, chat messages, presence or pings any more. They
    /// aren't told; the audience's admins see it in the Reports queue.
    public func blockUser(_ userID: String) async throws {
        _ = try await graphQL("mutation StaffBlockUser($userId: ID!) { blockUser(input: { userId: $userId }) { blockedUsers { id } } }",
                              variables: ["userId": .string(userID)], as: GraphQLValue.self)
    }

    /// Unblocks someone blocked with ``blockUser(_:)`` or a report.
    public func unblockUser(_ userID: String) async throws {
        _ = try await graphQL("mutation StaffUnblockUser($userId: ID!) { unblockUser(input: { userId: $userId }) { blockedUsers { id } } }",
                              variables: ["userId": .string(userID)], as: GraphQLValue.self)
    }
}

import Foundation

// UI adapter contract only. No automatic camera capture or optical chemical claims.
public enum OpticalReviewStatus: String, Codable, Equatable, Sendable {
    case notRequested
    case userDeclined
    case imageProvided
    case unvalidated
    case independentlyValidated
}

public struct OpticalReviewRecord: Codable, Equatable, Sendable {
    public let status: OpticalReviewStatus
    public let userConsent: Bool
    public let imageReferenceID: String?
    public let reviewedReferenceID: String?
    public let validationReceipt: String?
    public let timestamp: Date

    public init(
        status: OpticalReviewStatus,
        userConsent: Bool,
        imageReferenceID: String?,
        reviewedReferenceID: String?,
        validationReceipt: String?,
        timestamp: Date = Date()
    ) {
        self.status = status
        self.userConsent = userConsent
        self.imageReferenceID = imageReferenceID
        self.reviewedReferenceID = reviewedReferenceID
        self.validationReceipt = validationReceipt
        self.timestamp = timestamp
    }
}

public enum OpticalEscalation {
    public static func shouldAskToSee(_ measurement: SelfMeasurement, recognition: BrainResult) -> Bool {
        measurement.status == .requestVision ||
        measurement.status == .disagreement ||
        recognition.verdict == .unknown ||
        recognition.verdict == .insufficientEvidence
    }

    public static func prompt(_ measurement: SelfMeasurement, recognition: BrainResult) -> String? {
        shouldAskToSee(measurement, recognition: recognition) ? "Can I see it?" : nil
    }

    public static func canSupportIdentity(_ record: OpticalReviewRecord) -> Bool {
        record.userConsent &&
        record.status == .independentlyValidated &&
        record.imageReferenceID != nil &&
        record.validationReceipt != nil
    }
}

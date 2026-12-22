// GENERATED from contracts/ by tools/contracts/gen_swift.py. Do not edit; change the contract instead.

import Foundation

/// Error codes shared by app and server (contracts/errors.json).
public enum ErrorCode: String, CaseIterable, Codable, Sendable {
    case authCodeInvalid = "AUTH_CODE_INVALID"
    case authNotAllowed = "AUTH_NOT_ALLOWED"
    case authSessionExpired = "AUTH_SESSION_EXPIRED"
    case authRateLimited = "AUTH_RATE_LIMITED"
    case rateLimited = "RATE_LIMITED"
    case hubUnavailable = "HUB_UNAVAILABLE"
    case hubProjectNotFound = "HUB_PROJECT_NOT_FOUND"
    case hubFileUnavailable = "HUB_FILE_UNAVAILABLE"
    case checklistQuestionsUnavailable = "CHECKLIST_QUESTIONS_UNAVAILABLE"
    case checklistQuestionsFormat = "CHECKLIST_QUESTIONS_FORMAT"
    case fableFailed = "FABLE_FAILED"
    case fableStandin = "FABLE_STANDIN"
    case visitNotFound = "VISIT_NOT_FOUND"
    case visitWrongEngineer = "VISIT_WRONG_ENGINEER"
    case visitNotLinked = "VISIT_NOT_LINKED"
    case uploadUrlExpired = "UPLOAD_URL_EXPIRED"
    case uploadNetwork = "UPLOAD_NETWORK"
    case uploadChecksumMismatch = "UPLOAD_CHECKSUM_MISMATCH"
    case uploadFileMissing = "UPLOAD_FILE_MISSING"
    case uploadFileTooLarge = "UPLOAD_FILE_TOO_LARGE"
    case packageInvalid = "PACKAGE_INVALID"
    case manifestExists = "MANIFEST_EXISTS"
    case storageUnavailable = "STORAGE_UNAVAILABLE"
    case storeWriteFailed = "STORE_WRITE_FAILED"
    case storeJournalTruncated = "STORE_JOURNAL_TRUNCATED"
    case storageLow = "STORAGE_LOW"
    case storageCritical = "STORAGE_CRITICAL"
    case reviewRequiredMissing = "REVIEW_REQUIRED_MISSING"
    case standinInRelease = "STANDIN_IN_RELEASE"
    case badRequest = "BAD_REQUEST"
    case serverError = "SERVER_ERROR"
    case notFound = "NOT_FOUND"
    case downloadUrlExpired = "DOWNLOAD_URL_EXPIRED"
    case visitStuck = "VISIT_STUCK"
    case networkUnavailable = "NETWORK_UNAVAILABLE"
    case visitNewerApp = "VISIT_NEWER_APP"
    case uploadSessionExpired = "UPLOAD_SESSION_EXPIRED"
    case uploadOffsetMismatch = "UPLOAD_OFFSET_MISMATCH"
    case uploadWaitingForWifi = "UPLOAD_WAITING_FOR_WIFI"
    case captureNotSupported = "CAPTURE_NOT_SUPPORTED"
    case captureTooHot = "CAPTURE_TOO_HOT"
    case captureSpaceStop = "CAPTURE_SPACE_STOP"
    case captureBatteryStop = "CAPTURE_BATTERY_STOP"
    case captureInterrupted = "CAPTURE_INTERRUPTED"
    case captureVideoUnreadable = "CAPTURE_VIDEO_UNREADABLE"
    case frameTieFailed = "FRAME_TIE_FAILED"
    case relocaliseFailed = "RELOCALISE_FAILED"
    case plangenExportFailed = "PLANGEN_EXPORT_FAILED"

    public enum Retry: String, Sendable { case auto, user, never }
    public enum Alert: String, Sendable { case none, talha, talhaAndUtsav = "talha+utsav" }

    /// What the engineer sees. Empty = handled silently.
    public var userMessage: String {
        switch self {
        case .authCodeInvalid: return "That code didn't work. Check it, or ask for a new one."
        case .authNotAllowed: return "This email isn't set up for site visits. Ask your office to add you."
        case .authSessionExpired: return "Sign in again to upload. Your visits are safe on this iPad."
        case .authRateLimited: return "Too many tries. Wait a minute and try again."
        case .rateLimited: return "The server is busy. This will retry by itself in a minute."
        case .hubUnavailable: return "Design Hub isn't answering. Try again later."
        case .hubProjectNotFound: return "This project isn't in Design Hub for your account."
        case .hubFileUnavailable: return "This drawing couldn't be downloaded. You can still start the visit."
        case .checklistQuestionsUnavailable: return "Office questions aren't available for this project yet. The standard checklist is ready."
        case .checklistQuestionsFormat: return "The office questions came in a format this app doesn't know, so they're shown as plain text."
        case .fableFailed: return "Extra checklist items for this project couldn't be made. The standard checklist is ready."
        case .fableStandin: return "Test build: extra checklist items are switched off."
        case .visitNotFound: return "The server doesn't know this visit. Contact your office."
        case .visitWrongEngineer: return "This visit belongs to another engineer's account."
        case .visitNotLinked: return "Link this visit to a Design Hub project before uploading."
        case .uploadUrlExpired: return ""
        case .uploadNetwork: return "No connection. Uploading will continue by itself."
        case .uploadChecksumMismatch: return "A file didn't arrive intact. Retrying."
        case .uploadFileMissing: return "A file hasn't reached storage yet. Retrying."
        case .uploadFileTooLarge: return "A file is too large to send. Contact your office."
        case .packageInvalid: return "This visit can't be sent because of a data problem. Contact your office."
        case .manifestExists: return ""
        case .storageUnavailable: return "Storage isn't answering. Uploading will retry."
        case .storeWriteFailed: return "Couldn't save to the iPad. Free some space and try again."
        case .storeJournalTruncated: return "The app recovered after a crash. Check the last capture."
        case .storageLow: return "Less than 1 GB free on this iPad. Photos and scans may run out: free up space soon."
        case .storageCritical: return "Less than 300 MB free: no more photos or room scans. Voice notes and typed values still work, so you can still finish this visit."
        case .reviewRequiredMissing: return "Some required items are missing. Capture them or give a reason."
        case .standinInRelease: return "This build uses test stand-ins and can't be used on site."
        case .badRequest: return "Something went wrong. Contact your office and quote the reference."
        case .serverError: return "Something went wrong on our side. Retrying."
        case .notFound: return "That wasn't found on the server."
        case .downloadUrlExpired: return ""
        case .visitStuck: return ""
        case .networkUnavailable: return "No connection. You can keep working; this will retry by itself."
        case .visitNewerApp: return "This visit was saved by a newer version of the app. Update the app to open it. Nothing has been lost."
        case .uploadSessionExpired: return ""
        case .uploadOffsetMismatch: return "A large file is being re-sent from where storage stopped. Retrying."
        case .uploadWaitingForWifi: return "Video waits for Wi-Fi. Tap \"Upload video on cellular\" to send it now."
        case .captureNotSupported: return "This iPad can't make 3D scans or video with position (it needs LiDAR)."
        case .captureTooHot: return "The iPad is too hot, so recording stopped. What you captured is saved. Let it cool down, then go on."
        case .captureSpaceStop: return "Space is low, so recording stopped. What you captured is saved. Free up space before the next video or scan."
        case .captureBatteryStop: return "Battery is low, so recording stopped. What you captured is saved. Plug in the battery pack."
        case .captureInterrupted: return "Recording stopped (a call or another app). What you recorded is saved. Tap \"Continue video\" to go on."
        case .captureVideoUnreadable: return "A video cut off by a crash couldn't be recovered. Your other captures are safe."
        case .frameTieFailed: return "These reference points don't match the plan. Check each point, or tap \"Skip\": the scan is kept without a position."
        case .relocaliseFailed: return "Couldn't find this place in the earlier scan. Tap \"Use reference points\" instead, or \"Skip\"."
        case .plangenExportFailed: return ""
        }
    }

    public var retry: Retry {
        switch self {
        case .authCodeInvalid: return .user
        case .authNotAllowed: return .never
        case .authSessionExpired: return .user
        case .authRateLimited: return .auto
        case .rateLimited: return .auto
        case .hubUnavailable: return .auto
        case .hubProjectNotFound: return .never
        case .hubFileUnavailable: return .user
        case .checklistQuestionsUnavailable: return .user
        case .checklistQuestionsFormat: return .never
        case .fableFailed: return .user
        case .fableStandin: return .never
        case .visitNotFound: return .never
        case .visitWrongEngineer: return .never
        case .visitNotLinked: return .user
        case .uploadUrlExpired: return .auto
        case .uploadNetwork: return .auto
        case .uploadChecksumMismatch: return .auto
        case .uploadFileMissing: return .auto
        case .uploadFileTooLarge: return .never
        case .packageInvalid: return .never
        case .manifestExists: return .never
        case .storageUnavailable: return .auto
        case .storeWriteFailed: return .user
        case .storeJournalTruncated: return .never
        case .storageLow: return .user
        case .storageCritical: return .user
        case .reviewRequiredMissing: return .user
        case .standinInRelease: return .never
        case .badRequest: return .never
        case .serverError: return .auto
        case .notFound: return .never
        case .downloadUrlExpired: return .auto
        case .visitStuck: return .never
        case .networkUnavailable: return .auto
        case .visitNewerApp: return .user
        case .uploadSessionExpired: return .auto
        case .uploadOffsetMismatch: return .auto
        case .uploadWaitingForWifi: return .auto
        case .captureNotSupported: return .never
        case .captureTooHot: return .user
        case .captureSpaceStop: return .user
        case .captureBatteryStop: return .user
        case .captureInterrupted: return .user
        case .captureVideoUnreadable: return .never
        case .frameTieFailed: return .user
        case .relocaliseFailed: return .user
        case .plangenExportFailed: return .auto
        }
    }

    public var alert: Alert {
        switch self {
        case .authCodeInvalid: return .none
        case .authNotAllowed: return .none
        case .authSessionExpired: return .none
        case .authRateLimited: return .none
        case .rateLimited: return .none
        case .hubUnavailable: return .talha
        case .hubProjectNotFound: return .none
        case .hubFileUnavailable: return .none
        case .checklistQuestionsUnavailable: return .none
        case .checklistQuestionsFormat: return .talhaAndUtsav
        case .fableFailed: return .talha
        case .fableStandin: return .none
        case .visitNotFound: return .talha
        case .visitWrongEngineer: return .talha
        case .visitNotLinked: return .none
        case .uploadUrlExpired: return .none
        case .uploadNetwork: return .none
        case .uploadChecksumMismatch: return .talha
        case .uploadFileMissing: return .talha
        case .uploadFileTooLarge: return .talha
        case .packageInvalid: return .talha
        case .manifestExists: return .none
        case .storageUnavailable: return .talha
        case .storeWriteFailed: return .talha
        case .storeJournalTruncated: return .talha
        case .storageLow: return .none
        case .storageCritical: return .none
        case .reviewRequiredMissing: return .none
        case .standinInRelease: return .talha
        case .badRequest: return .talha
        case .serverError: return .talha
        case .notFound: return .none
        case .downloadUrlExpired: return .none
        case .visitStuck: return .talha
        case .networkUnavailable: return .none
        case .visitNewerApp: return .talha
        case .uploadSessionExpired: return .none
        case .uploadOffsetMismatch: return .talha
        case .uploadWaitingForWifi: return .none
        case .captureNotSupported: return .none
        case .captureTooHot: return .none
        case .captureSpaceStop: return .none
        case .captureBatteryStop: return .none
        case .captureInterrupted: return .none
        case .captureVideoUnreadable: return .talha
        case .frameTieFailed: return .none
        case .relocaliseFailed: return .none
        case .plangenExportFailed: return .talha
        }
    }

    /// HTTP status the server uses (0 = app-only).
    public var http: Int {
        switch self {
        case .authCodeInvalid: return 401
        case .authNotAllowed: return 403
        case .authSessionExpired: return 401
        case .authRateLimited: return 429
        case .rateLimited: return 429
        case .hubUnavailable: return 503
        case .hubProjectNotFound: return 404
        case .hubFileUnavailable: return 502
        case .checklistQuestionsUnavailable: return 200
        case .checklistQuestionsFormat: return 422
        case .fableFailed: return 200
        case .fableStandin: return 200
        case .visitNotFound: return 404
        case .visitWrongEngineer: return 403
        case .visitNotLinked: return 409
        case .uploadUrlExpired: return 403
        case .uploadNetwork: return 0
        case .uploadChecksumMismatch: return 400
        case .uploadFileMissing: return 409
        case .uploadFileTooLarge: return 413
        case .packageInvalid: return 422
        case .manifestExists: return 409
        case .storageUnavailable: return 503
        case .storeWriteFailed: return 0
        case .storeJournalTruncated: return 0
        case .storageLow: return 0
        case .storageCritical: return 0
        case .reviewRequiredMissing: return 0
        case .standinInRelease: return 500
        case .badRequest: return 400
        case .serverError: return 500
        case .notFound: return 404
        case .downloadUrlExpired: return 403
        case .visitStuck: return 0
        case .networkUnavailable: return 0
        case .visitNewerApp: return 0
        case .uploadSessionExpired: return 410
        case .uploadOffsetMismatch: return 0
        case .uploadWaitingForWifi: return 0
        case .captureNotSupported: return 0
        case .captureTooHot: return 0
        case .captureSpaceStop: return 0
        case .captureBatteryStop: return 0
        case .captureInterrupted: return 0
        case .captureVideoUnreadable: return 0
        case .frameTieFailed: return 0
        case .relocaliseFailed: return 0
        case .plangenExportFailed: return 0
        }
    }
}

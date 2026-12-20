// GENERATED from contracts/ by tools/contracts/gen_swift.py. Do not edit; change the contract instead.

import Foundation

/// Stand-ins: placeholders for things we don't have yet (contracts/standins.json).
/// `activeInContract` is the repo-wide state; the app's Release build fails while any is true.
public enum StandIn: String, CaseIterable, Codable, Sendable {
    case hubAuth = "hub_auth"
    case hubProjects = "hub_projects"
    case questionSource = "question_source"
    case fableChecklist = "fable_checklist"
    case storageBucket = "storage_bucket"
    case standardChecklistApproval = "standard_checklist_approval"
    case appleTeam = "apple_team"
    case alertEmail = "alert_email"
    case serverAddress = "server_address"

    public var replaces: String {
        switch self {
        case .hubAuth: return "Hub email-code sign-in relay (H-1)"
        case .hubProjects: return "Hub project list for site engineers (H-2)"
        case .questionSource: return "Utsav's site question export (Q-01)"
        case .fableChecklist: return "Fable call on AWS Bedrock (Q-09); on Render since 21 Dec 2026 with PlanCheck's AWS keys (D-DEPLOY-4)"
        case .storageBucket: return "GCS bucket (HANDOFF 4)"
        case .standardChecklistApproval: return "Approved standard checklists (Q-07)"
        case .appleTeam: return "Company Apple Developer team (signing, TestFlight)"
        case .alertEmail: return "Alert emails to Talha; alerts go to Slack instead (D-ALERT-1), set on Render 20 Dec 2026"
        case .serverAddress: return "The production server address built into Release (https://site-capture-test.onrender.com/v1 on Render since 20 Dec 2026, Q-08)"
        }
    }

    public var provider: String {
        switch self {
        case .hubAuth: return "Aakash / Hub owner"
        case .hubProjects: return "Aakash"
        case .questionSource: return "Utsav"
        case .fableChecklist: return "Aakash (AWS access)"
        case .storageBucket: return "Talha"
        case .standardChecklistApproval: return "Aakash + a US engineer"
        case .appleTeam: return "Aakash"
        case .alertEmail: return "Talha (choose the mail service)"
        case .serverAddress: return "Aakash (hosting)"
        }
    }

    public var activeInContract: Bool {
        switch self {
        case .hubAuth: return false
        case .hubProjects: return false
        case .questionSource: return true
        case .fableChecklist: return false
        case .storageBucket: return false
        case .standardChecklistApproval: return true
        case .appleTeam: return false
        case .alertEmail: return false
        case .serverAddress: return false
        }
    }

    public static var anyActive: Bool { allCases.contains { $0.activeInContract } }
}

#if os(iOS)
import CaptureCore
import CaptureModels
import Foundation
import MetricKit
import VisitFlow

// NEEDS DEVICE TEST: MetricKit delivers diagnostics only on a device, at a later launch (up to a day later). Only
// compiled on macOS CI.
//
// Apple's MetricKit (no third party): crash diagnostics arrive at a later launch and are logged as `app.crash_report`
// with the stack only. The app log scrubs and cuts the text before it is written.

final class CrashReporter: NSObject, MXMetricManagerSubscriber {
    private let log: AppLog
    private let stamp: CrashReportStamp

    init(log: AppLog, stamp: CrashReportStamp) {
        self.log = log
        self.stamp = stamp
        super.init()
        MXMetricManager.shared.add(self)
    }

    deinit { MXMetricManager.shared.remove(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            if !(payload.crashDiagnostics ?? []).isEmpty { stamp.record(payload.timeStampEnd) }
            for crash in payload.crashDiagnostics ?? [] {
                var fields: [String: JSONValue] = [
                    "app_build": .string(crash.metaData.applicationBuildVersion),
                    "os_version": .string(crash.metaData.osVersion),
                    "stack": .string(String(decoding: crash.callStackTree.jsonRepresentation(), as: UTF8.self)),
                ]
                if let s = crash.signal { fields["signal"] = .number(s.doubleValue) }
                if let t = crash.exceptionType { fields["exception_type"] = .number(t.doubleValue) }
                if let c = crash.exceptionCode { fields["exception_code"] = .number(c.doubleValue) }
                if let r = crash.terminationReason { fields["termination_reason"] = .string(r) }
                log.log(.appCrashReport, level: .error, fields: fields)
            }
        }
    }
}
#endif

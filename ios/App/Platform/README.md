# Platform (Agent A): iOS-only device adapters

Thin wrappers between Apple frameworks and the Linux-tested logic in `CaptureCore`. Every file is inside
`#if os(iOS)` and is only compiled on macOS CI. **Everything here is NEEDS DEVICE TEST.**

| File | What | Talks to |
|---|---|---|
| `BackgroundUploadTransport.swift` | `UploadTransport` whose PUTs run in a background `URLSession` (`com.prostructengineering.sitecapture.upload`); results that arrive after a relaunch go to `UploadQueue.reconcile` | `UploadQueue` |
| `KeychainTokenStore.swift` | Session tokens in the Keychain (after first unlock, this device only) | `HTTPServerAPI` / transport `accessToken:` |
| `UploadScheduler.swift` | `NWPathMonitor` connectivity + retry timer: runs the queue at launch, when the network comes back, when a retry is due | `UploadQueue.runAll`, `nextWake` |
| `DeviceStorage.swift` | Free space (`volumeAvailableCapacityForImportantUsage`); `Visits/` and `Logs/` folders with protection `completeUntilFirstUserAuthentication`, excluded from backup | `StorageGuard`, `VisitStore`, `AppLog` |
| `CrashReporter.swift` | MetricKit crash diagnostics logged as `app.crash_report` (stack only, scrubbed) | `AppLog` |

App shell wiring (Agent C): forward `application(_:handleEventsForBackgroundURLSession:completionHandler:)` (via
`@UIApplicationDelegateAdaptor`) to `BackgroundUploadTransport.handleEvents`, create one `CrashReporter` at launch,
and start one `UploadScheduler`.

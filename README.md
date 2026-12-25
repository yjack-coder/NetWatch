# NetWatch

A small, native SwiftUI menu bar app for macOS 13 or later. No main window, third-party dependencies, account, or telemetry.

## Run

Build the app first (see below), then open **dist/NetWatch.app** in Finder. A colored circle appears in the menu bar; click it to see status, latency, today's outages, and statistics. Allow notifications when macOS asks. You can move the app to Applications if desired.

NetWatch keeps monitoring with its popover closed. To start it automatically after login, add it in **System Settings → General → Login Items**. It allows normal Mac sleep; sleeping and time when the app is closed are not monitored. Click the small information button for About NetWatch. Outage rows use short times for scanning; hover over a row to see the exact timestamps.

## Build and test

Open `NetWatch.xcodeproj`, select the **NetWatch** scheme and **My Mac**, then Run. Debug and Release use local ad hoc signing and require no developer account. The Release build is a sandboxed universal binary for Apple silicon and Intel. Xcode 16 or later is recommended. The separate **AppStore** archive configuration uses automatic signing and needs your developer team.

From this directory:

```sh
zsh Scripts/build.sh
swift test
NETWATCH_LIVE_TESTS=1 swift test
```

The build script copies the release app to `dist/NetWatch.app`; quit that copy before replacing it. The Swift package contains the same core files as the app, with tests for detection, recovery, persistence failures, serial history writes, monitoring interruptions, clock changes, CSV output, and midnight boundaries. The optional live test checks all three actual Internet endpoints.

## Detection rules

- `NWPathMonitor` tracks whether macOS has a usable local network path. A Wi-Fi connection by itself never establishes Internet health.
- Every approximately five seconds, one round performs concurrent HTTPS GETs to Apple, Google, and Cloudflare. The endpoints return a tiny success page or an empty 204 response. Requests bypass caches, reject redirects and unexpected response bodies, and time out within four seconds. Rounds never overlap.
- **Green / Online:** all three endpoints respond in under 1,000 ms for two consecutive rounds.
- **Yellow / Degraded:** at least one endpoint responds, but others fail or are slow; also used while confirming a change. One failed round is insufficient to declare an outage.
- **Red / Offline:** two consecutive rounds have no successful endpoint, or report no usable local path. The same two-round confirmation applies to path failures.
- Recovery requires two consecutive rounds with at least one successful endpoint. A partial recovery becomes Degraded; two completely healthy rounds become Online.
- The displayed latency is the median of successful end-to-end HTTPS probes, including connection setup when necessary. This is not ICMP ping latency.

The onset timestamp is the start of the first failed round; recovery is the completion of the first reachable round in a confirmed recovery. Confirmation occurs on the next round. Typical timing resolution is about five seconds, plus request latency and timeout. Outages shorter than the confirmation window may appear only as degraded transitions. An outage means Internet access from this Mac failed; it does not by itself distinguish an ISP fault from DNS, VPN, firewall, router, or local network problems.

## History and diagnostic accuracy

History is stored in the app's private Application Support directory using SQLite WAL transactions. With the current bundle identifier, the sandboxed location is `~/Library/Containers/com.netwatch.mac/Data/Library/Application Support/NetWatch/history.sqlite`. The included container migration manifest asks macOS to migrate the original `~/Library/Application Support/NetWatch` directory on the first sandboxed launch. Quit the original app before updating. The database records all status transitions (both effective and confirmation timestamps), outage intervals, and monitoring gaps. It is retained across app restarts. Outage changes save immediately on a serial utility queue; a small observation checkpoint saves every 30 seconds. Storage errors appear in the popover, and failed writes are retried. Quitting waits for the final write.

Sleep, quitting, unexpected interruptions, and detected system clock changes create explicit gaps. An active outage is stopped at the last observed check, with **recovery unknown**. If it is still offline after monitoring resumes, a new observed segment begins. The app never claims to know whether connectivity was restored while it was not monitoring. After a crash, the unobserved interval can include up to 30 seconds since the last checkpoint. Downtime totals exclude these gaps, so interrupted records are lower bounds on the underlying outage duration. A network path change discards an in-flight round and resets pending confirmation evidence.

Today's list includes outages overlapping the local calendar day. Statistics count those observed segments and clip durations to today's boundaries. The row for an outage crossing midnight shows its full observed duration. The full history remains available in CSV.

**Export Log** opens a save panel and exports every recorded outage, oldest first:

```text
date,outage_start,recovery_time,duration_seconds,observed_until,end_reason
```

Timestamps are ISO 8601 with the local UTC offset for unambiguous hourly comparisons. `recovery_time` is blank for ongoing or interrupted outages. `observed_until` and `end_reason` distinguish confirmed recovery from interrupted monitoring; an ongoing row's duration is measured at export time. The required first four columns are followed by these two accuracy fields. Complete transition and gap records are retained in SQLite.

**Clear History** asks for confirmation, then clears all saved records. If currently offline, a new outage segment starts at the clear time. **Quit NetWatch** saves the observation boundary and exits.

## Resource use

A single five-second timer, one `NWPathMonitor`, and a reusable ephemeral URL session perform the work. Each round uses three small responses with a 4 KB per-response limit, no cookies, no credential storage, and no disk cache. There are about 2,160 small requests per hour; total traffic varies with TLS reuse, DNS, and failures. Offline local paths skip HTTP requests entirely. A process activity prevents App Nap from delaying checks but permits normal system sleep. The app makes no claim to monitor while the Mac is asleep.

## Source layout

| Component | Files |
| --- | --- |
| Network path | `Sources/NetWatch/NetworkPathMonitor.swift` |
| Internet checks | `Sources/NetWatchCore/InternetProber.swift` |
| Status rules | `Sources/NetWatchCore/ConnectivityEngine.swift` |
| Outage logging | `Sources/NetWatchCore/OutageLogger.swift` |
| Persistent storage | `Sources/NetWatchCore/PersistentStore.swift` |
| Serial disk work | `Sources/NetWatchCore/HistoryWorker.swift` |
| Observation continuity | `Sources/NetWatchCore/MonitoringContinuity.swift` |
| CSV export and statistics | `Sources/NetWatchCore/CSVExporter.swift`, `Models.swift` |
| Notifications | `Sources/NetWatch/NotificationService.swift` |
| Scheduling and lifecycle | `Sources/NetWatch/MonitorController.swift` |
| Menu bar UI | `Sources/NetWatch/NetWatchApp.swift`, `MenuBarView.swift` |
| About | `Sources/NetWatch/AboutView.swift` |

## Privacy and distribution

Outage history stays on the Mac. The connectivity providers necessarily receive the public IP address and ordinary HTTPS request metadata. There are no accounts, analytics SDKs, advertising, telemetry, or cloud history. The sandbox allows outgoing connections and writing to a file selected in the save panel.

Apple API references: [MenuBarExtra window style](https://developer.apple.com/documentation/swiftui/menubarextrastyle/window), [NWPathMonitor](https://developer.apple.com/documentation/network/nwpathmonitor), and [notification authorization](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications).

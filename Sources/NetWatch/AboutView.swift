import AppKit
import SwiftUI

struct AboutView: View {
    let onDone: () -> Void
    private let bundle = Bundle.main

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 80, height: 80)
                .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text("NetWatch").font(.title2.weight(.semibold))
                Text("Version \(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Simple Internet uptime monitoring for your Mac.")
                .font(.callout).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(value("NSHumanReadableCopyright"))
                .font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let policy = URL(string: value("NetWatchPrivacyPolicyURL")), policy.scheme == "https", policy.host != nil {
                Link("Privacy Policy", destination: policy).font(.caption)
            }
            Button("Done", action: onDone)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 300)
    }

    private func value(_ key: String) -> String { bundle.object(forInfoDictionaryKey: key) as? String ?? "—" }
}

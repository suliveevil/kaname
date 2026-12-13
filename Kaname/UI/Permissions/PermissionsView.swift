import AppKit
import SwiftUI

/// First-run / on-demand permission guide: one horizontal card per permission —
/// title, reasons, and the grant action in a single strip — with a live status that
/// updates while System Settings is open and a Continue button that waits for the
/// required grant.
struct PermissionsView: View {
    @EnvironmentObject private var engine: ShortcutEngine
    @EnvironmentObject private var localization: Localization
    @ObservedObject var permissions: AppPermissions

    let onQuit: () -> Void
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            header
            cards
            footer
        }
        .padding(20)
        // Taller than it was: the accessibility card now carries its three reasons on three
        // lines instead of truncating the third, and the window has to hold them.
        .frame(width: 740, height: 420)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 8) {
            Text(localization.text(.permissionsTitle))
                .font(.system(size: IconScale.large, weight: .semibold))
            Text(localization.text(.permissionsSubtitle))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 560)
            Label(localization.text(.permissionsPrivacy), systemImage: "lock.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var cards: some View {
        VStack(spacing: 12) {
            ForEach(permissions.all) { permission in
                PermissionCardView(permission: permission)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button(localization.text(.permissionQuit), action: onQuit)
                .buttonStyle(.bordered)
            Spacer()
            Button(localization.text(.permissionContinue)) {
                onContinue()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!permissions.isReady)
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct PermissionCardView: View {
    @ObservedObject var permission: AppPermission
    @EnvironmentObject private var localization: Localization

    private var tint: Color {
        switch permission.presentation.iconColorName {
        case "blue": return .blue
        case "orange": return Theme.warning
        case "red": return Theme.statusBlocked
        default: return .accentColor
        }
    }

    /// The card's reasons, one line each.
    ///
    /// They used to be joined into one paragraph and capped at two lines, which cut the
    /// third reason in half — "…when you run a m…" — and the sentence that explains what
    /// the run key does was the one the reader could not finish. Each reason is a sentence
    /// of its own, so it gets a line of its own and nothing is truncated.
    private var detailLines: [String] {
        permission.presentation.detailKeys.map { localization.text($0) }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: permission.presentation.iconName)
                .font(.system(size: IconScale.large, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 30)
                // Decorative: the row's title sits next to it. Without this VoiceOver reads
                // the symbol's own name ("checkmark.shield") before the thing that matters.
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(localization.text(permission.presentation.titleKey))
                        .font(.system(size: TypeScale.body, weight: .semibold))
                    Text(localization.text(permission.policy.isRequired ? .permissionRequiredBadge : .permissionOptionalBadge))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(permission.policy.isRequired ? Theme.warning.opacity(0.16) : Color.secondary.opacity(0.12)))
                        .foregroundStyle(permission.policy.isRequired ? Theme.warning : .secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(detailLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .help(detailLines.joined(separator: " "))
            }

            Spacer(minLength: 12)

            if permission.isGranted {
                Label(localization.text(.permissionGrantedDone), systemImage: "checkmark")
                    .font(.system(size: TypeScale.callout, weight: .medium))
                    .foregroundStyle(Theme.statusReady)
            } else if permission.guideStatus == .waiting {
                // The guide is on screen and the next move is the user's, in System Settings.
                // Showing the grant button again would invite a second click that cannot
                // help; the row reports what is actually happening instead.
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(localization.text(.permissionWaitingForAccess))
                        .font(.system(size: TypeScale.callout, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 12) {
                    if permission.id == .accessibility {
                        DragAppIcon(side: 26)
                    }
                    Button(localization.text(
                        permission.guideStatus == .interrupted ? .permissionContinueGrant : .permissionGrant
                    )) {
                        permission.performRequest()
                    }
                    .buttonStyle(.borderedProminent)
                    // Two grants of the same kind in two colours made the orange one read as
                    // "riskier". The colour stays on the icon and the badge, where it groups.
                    .tint(.accentColor)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                .decorative()
        )
    }
}

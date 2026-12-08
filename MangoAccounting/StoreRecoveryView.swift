// StoreRecoveryView.swift
//
// Shown in place of the app when the database cannot be opened. Its whole job is
// to make sure a failed launch never costs the user their records: nothing is
// moved or deleted unless they ask for it here.

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct StoreRecoveryView: View {
    @ObservedObject var controller: PersistenceController

    @State private var retryFailed = false
    @State private var isRetrying = false
    @State private var confirmsStartFresh = false

    private var failure: StoreLoadFailure? { controller.loadFailure }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundColor(AppTheme.accent)

            Text("Your data could not be opened")
                .font(AppTheme.titleFont)
                .foregroundColor(AppTheme.textPrimary)
                .multilineTextAlignment(.center)

            Text(explanation)
                .font(AppTheme.bodyFont)
                .foregroundColor(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let detail = failure?.message, !detail.isEmpty {
                ScrollView {
                    Text(detail)
                        .font(AppTheme.captionFont)
                        .foregroundColor(AppTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
                .padding(10)
                .background(AppTheme.cardBackground)
                .cornerRadius(AppTheme.cornerRadius)
            }

            if let backupURL = controller.lastBackupURL {
                VStack(spacing: 6) {
                    Text("Your previous database was kept as a backup.")
                        .font(AppTheme.bodyFont)
                        .foregroundColor(AppTheme.textPrimary)
                    Text(backupURL.lastPathComponent)
                        .font(AppTheme.captionFont)
                        .foregroundColor(AppTheme.textSecondary)
                        .textSelection(.enabled)
                    Button("Show Backup in Finder") { reveal(backupURL) }
                        .buttonStyle(.link)
                        .tint(AppTheme.accent)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(AppTheme.cardBackground)
                .cornerRadius(AppTheme.cornerRadius)
            }

            VStack(spacing: 12) {
                if retryFailed {
                    FieldMessage("The database still could not be opened.", kind: .error)
                }
                HStack(spacing: 12) {
                    Button { tryAgain() } label: {
                        if isRetrying {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Try Again")
                        }
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(isRetrying)
                    .keyboardShortcut(.defaultAction)

                    #if os(macOS)
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                        .keyboardShortcut("q")
                        .help("Quit MangoAccounting without changing anything")
                    #endif
                }

                if let databaseURL {
                    Button("Show Database in Finder") { reveal(databaseURL) }
                        .buttonStyle(.link)
                        .tint(AppTheme.accent)
                }

                if failure?.allowsStartingFresh == true {
                    Button("Back Up My Data and Start Fresh") {
                        confirmsStartFresh = true
                    }
                    .buttonStyle(.borderless)
                    .tint(AppTheme.accent)
                    .confirmationDialog(
                        "Start with an empty database?",
                        isPresented: $confirmsStartFresh,
                        titleVisibility: .visible
                    ) {
                        Button("Back Up and Start Fresh") { startFresh() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Your existing database is moved aside as a backup, not deleted, and the app starts empty. Your archived invoices and reports are not affected.")
                    }

                    Text("Your existing database is renamed, never deleted. You can send it to support or restore it later.")
                        .font(AppTheme.captionFont)
                        .foregroundColor(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(28)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 420)
        .background(AppTheme.background.ignoresSafeArea())
    }

    /// Looked up in the in-app language; `String(localized:)` would follow the
    /// system language instead.
    private var explanation: String {
        switch failure {
        case .incompatibleWithModel:
            return AppLanguage.localized("The database was created by a version of MangoAccounting that this version cannot read. Quitting and reopening sometimes clears this. Nothing has been changed on disk.")
        case .unreadable:
            return AppLanguage.localized("The database file could not be read. This is often temporary — a full disk, a file still in use, or missing permissions. Nothing has been changed on disk.")
        case nil:
            return AppLanguage.localized("The database is available again.")
        }
    }

    private var databaseURL: URL? {
        controller.container.persistentStoreDescriptions.first?.url
    }

    private func tryAgain() {
        isRetrying = true
        retryFailed = false
        // Yield once so the spinner is drawn before the synchronous load starts.
        DispatchQueue.main.async {
            controller.retry()
            isRetrying = false
            retryFailed = controller.loadFailure != nil
        }
    }

    /// The recovery screen disappears the moment the new database loads, so the
    /// backup's location is shown in an alert that outlives it. If the load
    /// fails again this screen stays and its backup box shows the same path.
    private func startFresh() {
        controller.backUpAndStartFresh()
        guard controller.loadFailure == nil, let backup = controller.lastBackupURL else { return }
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = AppLanguage.localized("Your previous database was backed up")
        alert.informativeText = String(
            format: AppLanguage.localized("It was moved aside, not deleted, and is now at: %@"),
            backup.path
        )
        alert.addButton(withTitle: AppLanguage.localized("Show Backup in Finder"))
        alert.addButton(withTitle: AppLanguage.localized("OK"))
        if alert.runModal() == .alertFirstButtonReturn { reveal(backup) }
        #endif
    }

    private func reveal(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct SyncSettingsSheet: View {
    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var authClient: DropboxAuthClient
    @EnvironmentObject private var notificationManager: NotificationManager
    @EnvironmentObject private var syncService: DropboxSyncService
    @Environment(\.dismiss) private var dismiss

    @State private var authError: String?
    @State private var showingFolderPicker = false
    @State private var showAdvanced = false
    @State private var copiedRedirect = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Dropbox") {
                    if authClient.isConnected {
                        HStack {
                            Label("Connected to Dropbox", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Spacer()
                        }

                        Button {
                            authError = nil
                            Task {
                                await syncService.sync {
                                    libraryStore.reload()
                                }
                            }
                        } label: {
                            HStack {
                                Label(syncService.isSyncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                Spacer()
                                if syncService.isSyncing {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(syncService.isSyncing)

                        Button("Sign Out of Dropbox", role: .destructive) {
                            authClient.signOut()
                        }
                    } else {
                        Button {
                            signInAndSync()
                        } label: {
                            HStack {
                                Label("Sign in with Dropbox", systemImage: "person.crop.circle.badge.checkmark")
                                    .fontWeight(.semibold)
                                Spacer()
                                if authClient.isAuthenticating || syncService.isSyncing {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(authClient.isAuthenticating || syncService.isSyncing)

                        Text("Connects only to your dedicated Goodvibrations App folder in Dropbox.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if syncService.isSyncing {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(syncService.statusMessage.isEmpty ? "Syncing…" : syncService.statusMessage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(syncService.progressPercent)%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(Color.gvAccent)
                            }
                            ProgressView(value: syncService.progress)
                                .tint(Color.gvAccent)
                            if let bytes = syncService.formattedProgressBytes {
                                Text(bytes)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if !syncService.statusMessage.isEmpty {
                        Text(syncService.statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let error = authError ?? syncService.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Notifiche") {
                    Toggle("Avvisami quando droppa una traccia", isOn: $notificationManager.isEnabled)
                        .tint(Color.gvAccent)

                    Text("Controlla Dropbox in background (gratis, deciso da iOS quando è in Wi-Fi o carica) e ti manda una notifica quando arrivano nuove tracce.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if notificationManager.isEnabled && notificationManager.authorizationStatus == .denied {
                        Text("Notifiche bloccate in iOS: attivale in Impostazioni → Notifiche → goodvibrations.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Offline Cache") {
                    if let last = syncService.lastSyncAt {
                        LabeledContent("Last synced") {
                            Text(last, style: .relative) + Text(" ago")
                        }
                    }
                    LabeledContent("Library size", value: libraryStore.formattedCacheSize)
                    LabeledContent("Playlists", value: "\(libraryStore.playlists.count)")

                    Button("Clear Cached Audio", role: .destructive) {
                        libraryStore.clearAudioCache()
                    }
                }

                Section {
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        TextField("Dropbox App Key", text: $authClient.appKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.caption, design: .monospaced))

                        TextField("Folder path (blank = App Folder)", text: $syncService.remoteFolderPath)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.caption, design: .monospaced))

                        Button {
                            UIPasteboard.general.string = DropboxAuthClient.redirectURI
                            copiedRedirect = true
                        } label: {
                            HStack {
                                Text(DropboxAuthClient.redirectURI)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: copiedRedirect ? "checkmark" : "doc.on.doc")
                                    .font(.caption)
                                    .foregroundStyle(Color.gvAccent)
                            }
                        }

                        Button {
                            showingFolderPicker = true
                        } label: {
                            Label("Import Sync Folder from Files…", systemImage: "folder")
                        }
                        .disabled(syncService.isSyncing)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.gvBg.ignoresSafeArea())
            .navigationTitle("Sync & Dropbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let folderURL = urls.first {
                    Task {
                        await syncService.importLocalFolder(folderURL) {
                            libraryStore.reload()
                        }
                    }
                }
            }
        }
    }

    private func signInAndSync() {
        authError = nil
        Task {
            do {
                try await authClient.signIn()
                await syncService.sync {
                    libraryStore.reload()
                }
            } catch {
                authError = error.localizedDescription
            }
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct SyncSettingsSheet: View {
    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var authClient: DropboxAuthClient
    @EnvironmentObject private var syncService: DropboxSyncService
    @Environment(\.dismiss) private var dismiss

    @State private var authError: String?
    @State private var showingFolderPicker = false
    @State private var copiedRedirect = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Dropbox Connection") {
                    TextField("Dropbox App Key", text: $authClient.appKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))

                    TextField("Folder path (blank = App Folder root)", text: $syncService.remoteFolderPath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.subheadline, design: .monospaced))

                    if authClient.isConnected {
                        Button {
                            Task {
                                await syncService.sync {
                                    libraryStore.reload()
                                }
                            }
                        } label: {
                            HStack {
                                Label(syncService.isSyncing ? "Syncing…" : "Sync Now from Dropbox", systemImage: "arrow.triangle.2.circlepath")
                                Spacer()
                                if syncService.isSyncing {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(syncService.isSyncing)

                        Button("Disconnect Dropbox", role: .destructive) {
                            authClient.signOut()
                        }
                    } else {
                        Button {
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
                        } label: {
                            HStack {
                                Label("Connect Dropbox", systemImage: "link")
                                Spacer()
                                if authClient.isAuthenticating {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(authClient.isAuthenticating || authClient.appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if syncService.isSyncing && syncService.progress > 0 {
                        ProgressView(value: syncService.progress)
                            .tint(Color.gvAccent)
                    }

                    if !syncService.statusMessage.isEmpty {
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

                Section("Free Dropbox App Setup (One-Time)") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Open dropbox.com/developers/apps → Create app.")
                        Text("2. Choose Scoped access → App folder.")
                        Text("3. Enable files.metadata.read and files.content.read under Permissions.")
                        Text("4. Add this Redirect URI in Settings:")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button {
                        UIPasteboard.general.string = DropboxAuthClient.redirectURI
                        copiedRedirect = true
                    } label: {
                        HStack {
                            Text(DropboxAuthClient.redirectURI)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: copiedRedirect ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                                .foregroundStyle(Color.gvAccent)
                        }
                    }
                }

                Section("Or Import Manually") {
                    Button {
                        showingFolderPicker = true
                    } label: {
                        Label("Import Sync Folder from Files…", systemImage: "folder")
                    }
                    .disabled(syncService.isSyncing)

                    Text("If you haven't created a Dropbox App Key yet, pick your synced Listening folder directly from the Files app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
}

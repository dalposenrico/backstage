import SwiftUI

struct ListeningSyncPopover: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var listeningStore: ListeningStore
    @EnvironmentObject private var metadataStore: ProjectMetadataStore
    @EnvironmentObject private var comparisonMarkers: ComparisonMarkerStore
    @EnvironmentObject private var syncStore: ListeningSyncStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("iPhone Listening Sync")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.primaryText)
                    Text("Exports only Listening playlists, artwork, and audio copies.")
                        .font(.system(size: 11))
                        .foregroundColor(.secondaryText)
                }
                Spacer()
            }

            Divider().background(Color.divider)

            // Destination folder
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Sync folder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondaryText)
                    Spacer()
                    if syncStore.isInsideDropbox {
                        Label("Dropbox", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.green)
                    }
                }

                Text(syncStore.destinationURL?.path ?? "No folder selected")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(syncStore.destinationURL == nil ? .tertiaryText : .primaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.subtleBorder, lineWidth: 0.7))

                HStack(spacing: 8) {
                    Button("Choose Folder…") {
                        syncStore.chooseDestinationFolder()
                    }
                    .controlSize(.small)

                    Button("Reveal") {
                        syncStore.revealDestinationInFinder()
                    }
                    .controlSize(.small)
                    .disabled(syncStore.destinationURL == nil)

                    Spacer()

                    if !syncStore.isInsideDropbox && DropboxManager.shared.isDropboxAvailable {
                        Button("Use Dropbox") {
                            syncStore.resetToDefaultDropboxFolder()
                        }
                        .controlSize(.small)
                    }
                }

                Text("Syncs straight to your Dropbox App Folder (Goodvibrations App). Original music files are never changed.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Auto-sync when Listening changes", isOn: $syncStore.autoSyncEnabled)
                .font(.system(size: 12))
                .toggleStyle(.switch)
                .controlSize(.small)

            // Live local export progress
            if syncStore.isSyncing, let progress = syncStore.exportProgress {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Copying to Dropbox folder…")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.primaryText)
                        Spacer()
                        Text("\(progress.percent)%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundColor(.accent)
                    }
                    ProgressView(value: progress.fraction)
                        .tint(.accent)
                    Text("\(progress.completedFiles)/\(progress.totalFiles) · \(progress.currentFileName)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondaryText)
                        .lineLimit(1)
                }
                .padding(8)
                .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 7))
            }

            // Real Dropbox cloud upload progress (macOS FileProvider)
            if let cloud = syncStore.cloudUploadStatus {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: cloud.isComplete ? "icloud.fill" : (cloud.failedFiles > 0 ? "exclamationmark.icloud" : "icloud.and.arrow.up"))
                            .font(.system(size: 11.5))
                            .foregroundColor(cloud.isComplete ? .green : (cloud.failedFiles > 0 ? .orange : .accent))
                        Text(cloud.isComplete ? "Uploaded to Dropbox" : (cloud.failedFiles > 0 ? "Upload issue" : "Uploading to Dropbox"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.primaryText)
                        Spacer()
                        Text("\(cloud.percent)%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundColor(cloud.isComplete ? .green : .primaryText)
                    }

                    if !cloud.isComplete {
                        ProgressView(value: cloud.fraction)
                            .tint(cloud.failedFiles > 0 ? .orange : .accent)
                    }

                    Text("\(cloud.uploadedFiles)/\(cloud.totalFiles) files · \(cloud.formattedBytes)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondaryText)
                }
                .padding(8)
                .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 7))
            }

            if let error = syncStore.lastErrorMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let summary = syncStore.lastSummary, !syncStore.isSyncing {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 11))
                            .foregroundColor(.green)
                        Text("Exported \(summary.playlistCount) playlists · \(summary.trackCount) tracks (\(summary.formattedSize))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.primaryText)
                    }
                    Text("\(summary.copiedAudioCount) copied · \(summary.skippedAudioCount) unchanged · \(summary.exportedAt, style: .relative) ago")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondaryText)
                    if !summary.missingTrackTitles.isEmpty {
                        Text("\(summary.missingTrackTitles.count) missing file(s) skipped")
                            .font(.system(size: 10.5))
                            .foregroundColor(.orange)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.elevatedBg, in: RoundedRectangle(cornerRadius: 7))
            }

            HStack {
                if syncStore.destinationURL != nil && !syncStore.isSyncing {
                    Button {
                        syncStore.refreshCloudUploadStatus(pollUntilComplete: true)
                    } label: {
                        Image(systemName: "icloud.and.arrow.up")
                            .font(.system(size: 11))
                        Text("Check Upload")
                            .font(.system(size: 11))
                    }
                    .controlSize(.small)
                }
                Spacer()
                Button {
                    syncStore.syncNow(
                        listeningStore: listeningStore,
                        projects: store.projects,
                        metadataStore: metadataStore,
                        comparisonMarkers: comparisonMarkers
                    )
                } label: {
                    HStack(spacing: 6) {
                        if syncStore.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                            Text("Syncing…")
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Sync Now")
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.playBtnFg)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.playBtnBg, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(syncStore.isSyncing || syncStore.destinationURL == nil)
            }
        }
        .padding(16)
        .frame(width: 350)
        .background(Color.appBg)
        .onAppear {
            syncStore.refreshCloudUploadStatus(pollUntilComplete: true)
        }
    }
}

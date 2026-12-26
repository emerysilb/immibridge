import Foundation
import UniformTypeIdentifiers

public struct FileImmichSyncOptions: Sendable {
    public var sources: [URL]
    public var immich: ImmichUploadOptions
    public var updateChanged: Bool
    public var requestTimeoutSeconds: TimeInterval
    public var includeHiddenFiles: Bool
    public var followSymlinks: Bool
    public var dryRun: Bool

    public init(
        sources: [URL],
        immich: ImmichUploadOptions,
        updateChanged: Bool,
        requestTimeoutSeconds: TimeInterval,
        includeHiddenFiles: Bool = false,
        followSymlinks: Bool = false,
        dryRun: Bool = false
    ) {
        self.sources = sources
        self.immich = immich
        self.updateChanged = updateChanged
        self.requestTimeoutSeconds = requestTimeoutSeconds
        self.includeHiddenFiles = includeHiddenFiles
        self.followSymlinks = followSymlinks
        self.dryRun = dryRun
    }
}

public struct FileImmichSyncResult: Sendable {
    public var scannedFiles: Int
    public var uploadedFiles: Int
    public var skippedExisting: Int
    public var replacedFiles: Int
    public var errorCount: Int

    public init(scannedFiles: Int, uploadedFiles: Int, skippedExisting: Int, replacedFiles: Int, errorCount: Int) {
        self.scannedFiles = scannedFiles
        self.uploadedFiles = uploadedFiles
        self.skippedExisting = skippedExisting
        self.replacedFiles = replacedFiles
        self.errorCount = errorCount
    }
}

private func isSupportedMediaFile(_ url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()

    // Use UTType to check if the file is an image or video
    if let type = UTType(filenameExtension: ext) {
        if type.conforms(to: .image) || type.conforms(to: .movie) {
            return true
        }
    }

    // Fallback: check against a whitelist of supported extensions
    let supportedExtensions: Set<String> = [
        // Images
        "jpg", "jpeg", "png", "gif", "webp", "tiff", "tif", "bmp",
        "heic", "heif", "avif",
        // Raw image formats
        "cr2", "nef", "arw", "dng", "orf", "raf", "rw2", "pef", "srw",
        // Videos
        "mp4", "mov", "avi", "mkv", "webm", "m4v", "3gp", "flv", "wmv"
    ]

    return supportedExtensions.contains(ext)
}

public final class FileImmichSyncer {
    public init() {}

    public func run(
        options: FileImmichSyncOptions,
        progress: @escaping @Sendable (PhotoBackupProgress) -> Void,
        runState: @escaping @Sendable () -> BackupRunState
    ) -> FileImmichSyncResult {
        let fm = FileManager.default
        let immich = options.immich

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = options.requestTimeoutSeconds
        config.timeoutIntervalForResource = options.requestTimeoutSeconds
        config.httpMaximumConnectionsPerHost = immich.uploadConcurrency
        let session = URLSession(configuration: config)
        let client = ImmichClient(
            serverURL: immich.serverURL,
            apiKey: immich.apiKey,
            session: session,
            logger: { progress(.message($0)) }
        )

        var files: [(root: URL, url: URL, relPath: String, createdAt: Date, modifiedAt: Date)] = []
        var scanned = 0

        progress(.fileScanning)

        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isHiddenKey
        ]
        let enumOpts: FileManager.DirectoryEnumerationOptions = options.includeHiddenFiles ? [] : [.skipsHiddenFiles]

        for root in options.sources {
            if runState() == .cancelled { break }
            let standardizedRoot = root.standardizedFileURL
            guard let e = fm.enumerator(at: standardizedRoot, includingPropertiesForKeys: keys, options: enumOpts) else { continue }
            for case let url as URL in e {
                if runState() == .cancelled { break }
                if runState() == .paused { break }

                if !options.followSymlinks {
                    if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                        continue
                    }
                }

                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isHiddenKey])
                guard values?.isRegularFile == true else { continue }
                if !options.includeHiddenFiles, values?.isHidden == true { continue }

                let rel = url.path.replacingOccurrences(of: standardizedRoot.path, with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if rel.isEmpty { continue }

                let attrs = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
                let createdAt = (attrs[.creationDate] as? Date) ?? (attrs[.modificationDate] as? Date) ?? Date()
                let modifiedAt = (attrs[.modificationDate] as? Date) ?? createdAt

                guard isSupportedMediaFile(url) else { continue }

                files.append((root: standardizedRoot, url: url, relPath: rel, createdAt: createdAt, modifiedAt: modifiedAt))
            }
        }

        progress(.fileWillCopy(totalFiles: files.count))

        func deviceAssetId(for file: (root: URL, url: URL, relPath: String, createdAt: Date, modifiedAt: Date)) -> String {
            // Stable across runs on the same machine for “already synced?” checks.
            // If you want multiple roots to coexist, prefix with the root lastPathComponent.
            return "file:\(file.relPath)"
        }

        // Immich v3 removed POST /assets/exist. On v3 the sweep below would answer "nothing
        // exists" for every file, so we skip it and fall back to per-file checksum dedup
        // (bulk-upload-check, which both majors serve). v2 keeps the cheap batch API and never
        // hashes a file it can skip outright.
        let serverIsLegacyV2 = (try? runSync { await client.isLegacyV2() }) ?? false

        // Batch exist check
        var existingIds = Set<String>()
        let deviceIds = files.map { deviceAssetId(for: $0) }
        if serverIsLegacyV2, !deviceIds.isEmpty {
            let batchSize = max(1, immich.existBatchSize)
            var checked = 0
            while checked < deviceIds.count {
                if runState() == .cancelled { break }
                let end = min(deviceIds.count, checked + batchSize)
                let batch = Array(deviceIds[checked..<end])
                do {
                    let exist = try runSync { try await client.checkExistingAssets(deviceId: immich.deviceId, deviceAssetIds: batch) }
                    existingIds.formUnion(exist)
                } catch {
                    progress(.message("ERROR Immich: /assets/exist failed for file sync: \(error)"))
                }
                checked = end
                progress(.immichExistingCheck(checked: checked, total: deviceIds.count))
            }
        }

        var uploaded = 0
        var skipped = 0
        var replaced = 0
        var errors = 0

        for (idx, file) in files.enumerated() {
            if runState() == .cancelled { break }
            if runState() == .paused { break }
            scanned += 1
            progress(.fileCopying(index: idx + 1, total: files.count, relativePath: file.relPath))

            let id = deviceAssetId(for: file)
            var replacing = false
            // Only reachable on v2 — `existingIds` is empty on v3 (no /assets/exist there).
            if existingIds.contains(id) {
                if options.updateChanged {
                    do {
                        if let immichId = try runSync({ try await client.getAssetIdByDeviceId(deviceId: immich.deviceId, deviceAssetId: id) }) {
                            if !options.dryRun {
                                try runSync({ try await client.deleteAssets(assetIds: [immichId]) })
                            }
                            replacing = true
                        } else {
                            skipped += 1
                            progress(.message("Immich: exists, skipping upload (\(id))"))
                            progress(.uploadOutcome(source: id, result: .skipped))
                            continue
                        }
                    } catch {
                        errors += 1
                        progress(.uploadOutcome(source: id, result: .failed))
                        progress(.message("ERROR Immich: failed to replace existing file \(file.relPath): \(error)"))
                        continue
                    }
                } else {
                    skipped += 1
                    progress(.message("Immich: exists, skipping upload (\(id))"))
                    progress(.uploadOutcome(source: id, result: .skipped))
                    continue
                }
            }

            if options.dryRun {
                uploaded += 1
                continue
            }

            do {
                // iCloud Drive: download on demand; then best-effort re-evict.
                try ensureUbiquitousItemIsDownloaded(file.url, timeoutSeconds: options.requestTimeoutSeconds)

                // v3 duplicate gate. Hash *after* the download above, otherwise an evicted
                // iCloud placeholder would be digested instead of the real bytes.
                // ponytail: one bulk-upload-check per file rather than a batched pre-pass —
                // this loop is serial anyway, so it's one small JSON round-trip against the
                // full multipart upload it can save. Ceiling: no batching, no parallelism.
                let sha1Hex: String?
                if serverIsLegacyV2 {
                    sha1Hex = nil
                } else {
                    let sha1 = try sha1HexFile(file.url)
                    sha1Hex = sha1
                    let results = try runSync {
                        try await client.bulkUploadCheck(items: [AssetBulkUploadCheckItem(checksum: sha1, id: id)])
                    }
                    if let first = results.first, first.action == "reject", first.reason == "duplicate" {
                        skipped += 1
                        progress(.message("Immich: exists, skipping upload (\(id))"))
                        progress(.uploadOutcome(source: id, result: .skipped))
                        evictUbiquitousItemIfPossible(file.url)
                        continue
                    }
                }

                let filename = file.url.lastPathComponent
                let meta: [[String: Any]] = [[
                    "key": "mobile-app",
                    "value": [
                        "source": "file-sync",
                        "filename": filename,
                        "type": "file",
                        "filePath": file.relPath,
                        "createdAt": iso8601String(file.createdAt),
                        "modifiedAt": iso8601String(file.modifiedAt),
                    ] as [String: Any]
                ]]
                let response = try runSync {
                    try await client.uploadAsset(
                        fileURL: file.url,
                        sha1Hex: sha1Hex,
                        deviceId: immich.deviceId,
                        deviceAssetId: id,
                        filename: filename,
                        fileCreatedAt: file.createdAt,
                        fileModifiedAt: file.modifiedAt,
                        durationSeconds: nil,
                        isFavorite: nil,
                        livePhotoVideoId: nil,
                        metadata: meta
                    )
                }
                let outcome: UploadOutcome
                if response.status == "duplicate" {
                    skipped += 1
                    outcome = .skipped
                } else if replacing {
                    replaced += 1
                    outcome = .replaced
                } else {
                    uploaded += 1
                    outcome = .uploaded
                }
                progress(.message("Immich: upload \(response.status) (\(id))"))
                progress(.uploadOutcome(source: id, result: outcome))
                evictUbiquitousItemIfPossible(file.url)
            } catch {
                errors += 1
                progress(.uploadOutcome(source: id, result: .failed))
                progress(.message("ERROR Immich: upload failed for file \(file.relPath): \(error)"))
            }
        }

        return FileImmichSyncResult(
            scannedFiles: scanned,
            uploadedFiles: uploaded,
            skippedExisting: skipped,
            replacedFiles: replaced,
            errorCount: errors
        )
    }
}

private func iso8601String(_ date: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: date)
}

private func runSync<T>(_ op: @escaping @Sendable () async throws -> T) throws -> T {
    let sema = DispatchSemaphore(value: 0)
    var out: Result<T, Error>?
    Task.detached {
        do {
            let value = try await op()
            out = .success(value)
        } catch {
            out = .failure(error)
        }
        sema.signal()
    }
    sema.wait()
    return try out!.get()
}

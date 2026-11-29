import CryptoKit
import Darwin
import Foundation

struct JobHistoryLoadResult: Sendable {
  var jobs: [JobRecord]
  var diagnostics: PersistenceLoadDiagnostics
  var recoverySource: Data?
}

struct JobHistoryStore {
  struct RestoredChange: Sendable {
    let expected: JobRecord
    let updated: JobRecord
  }
  static let currentVersion = 3
  var inlineByteLimit = 8 * 1_024 * 1_024

  func load(from url: URL) throws -> [JobRecord]? {
    try loadRecovering(from: url)?.jobs
  }

  func loadRecovering(from url: URL) throws -> JobHistoryLoadResult? {
    try withHistoryLock(at: url, writing: false) {
      try loadUnlocked(from: url, normalizingInterrupted: true)
    }
  }

  private func loadUnlocked(from url: URL, normalizingInterrupted: Bool) throws -> JobHistoryLoadResult? {
    guard let data = try PersistenceFileAccess.readData(from: url, options: []) else { return nil }
    return try decodeHistory(data, at: url, normalizingInterrupted: normalizingInterrupted)
  }

  private func decodeHistory(
    _ data: Data, at url: URL, normalizingInterrupted: Bool
  ) throws -> JobHistoryLoadResult {
    let object = try PersistenceFileAccess.jsonObject(from: data, kind: "job history")
    let version = try PersistenceFileAccess.schemaVersion(
      in: object,
      kind: "job history",
      currentVersion: Self.currentVersion
    )
    let segmented = try segmentedIndex(object, at: url)
    guard segmented != nil || object["jobs"] is [Any] else {
      throw PersistenceStoreError.missingCollection("job history")
    }

    var diagnostics = PersistenceLoadDiagnostics(
      kind: "job history",
      sourceVersion: version,
      currentVersion: Self.currentVersion,
      recoveredItemCount: 0,
      discardedItemCount: 0,
      duplicateIdentifierCount: 0,
      normalizedInterruptedCount: 0,
      messages: []
    )
    var jobs: [JobRecord] = []
    var indexesByID: [JobRecord.ID: Int] = [:]

    let decoded: [Result<JobRecord, Error>]
    if let segmented {
      // A missing segment leaves the index untouched so it can be restored and retried.
      decoded = segmented.order.map { id in
        Result {
          guard let digest = segmented.segments[id] else { throw SegmentUnavailable(identifier: id.uuidString) }
          return try readSegment(id: id, digest: digest, for: url)
        }
      }
    } else {
      decoded = (object["jobs"] as? [Any] ?? []).map { raw in
        Result { try PersistenceFileAccess.decode(JobRecord.self, from: raw) }
      }
    }
    for (offset, record) in decoded.enumerated() {
      do {
        var job = try record.get()
        let normalization = Self.normalizedLoadedJob(job, normalizingInterrupted: normalizingInterrupted)
        job = normalization.job
        diagnostics.duplicateIdentifierCount += normalization.removedDuplicateIdentifiers
        diagnostics.normalizedInterruptedCount += normalization.normalizedInterrupted ? 1 : 0

        if let existingIndex = indexesByID[job.id] {
          diagnostics.duplicateIdentifierCount += 1
          if Self.evidenceDate(job) > Self.evidenceDate(jobs[existingIndex]) {
            jobs[existingIndex] = job
          }
        } else {
          indexesByID[job.id] = jobs.count
          jobs.append(job)
        }
      } catch {
        if let segmented {
          diagnostics.unavailableSegmentCount += 1
          diagnostics.messages.append("Could not read job \(segmented.order[offset]). Its index reference was retained.")
        } else {
          diagnostics.discardedItemCount += 1
          diagnostics.messages.append("Job record \(offset + 1) could not be decoded.")
        }
      }
    }

    jobs.sort { $0.createdAt > $1.createdAt }
    diagnostics.recoveredItemCount = jobs.count
    return JobHistoryLoadResult(jobs: jobs, diagnostics: diagnostics,
                                recoverySource: diagnostics.requiresRewrite ? data : nil)
  }

  func persist(jobs: [JobRecord], to url: URL) throws {
    try withHistoryLock(at: url, writing: true) {
      try PersistenceFileAccess.validateWriteTarget(url)
      try write(jobs, to: url)
    }
  }

  func upsert(
    _ job: JobRecord, at url: URL, insertIfMissing: Bool = true, restored: [RestoredChange] = []
  ) throws {
    try withHistoryLock(at: url, writing: true) {
      let previous = try PersistenceFileAccess.readData(from: url)
      if let previous, let index = try segmentedIndex(
        PersistenceFileAccess.jsonObject(from: previous, kind: "job history"), at: url
      ) {
        var updated = index
        guard insertIfMissing || updated.segments[job.id] != nil else { return }
        let protected = archiveSegmentProtection(at: url)
        for change in restored where change.updated.id != job.id {
          let id = change.updated.id
          if let digest = updated.segments[id],
             (try? readSegment(id: id, digest: digest, for: url)) == change.expected {
            updated.segments[id] = try writeSegment(change.updated, for: url, protection: protected)
          }
        }
        if updated.segments[job.id] == nil { updated.order.insert(job.id, at: 0) }
        updated.segments[job.id] = try writeSegment(
          Self.deduplicatedIdentifiers(in: job).job, for: url, protection: protected
        )
        try writeIndex(updated, at: url, protecting: protected)
        return
      }
      let loaded = try loadUnlocked(from: url, normalizingInterrupted: false)
      var records = loaded?.jobs ?? []
      let restoredByID = Dictionary(uniqueKeysWithValues: restored.map { ($0.updated.id, $0) })
      records = records.map { record in
        guard let change = restoredByID[record.id], record == change.expected else { return record }
        return change.updated
      }
      if let index = records.firstIndex(where: { $0.id == job.id }) {
        records[index] = job
      } else {
        guard insertIfMissing else { return }
        records.insert(job, at: 0)
      }
      if let loaded, loaded.diagnostics.requiresRewrite, let previous {
        let reason = loaded.diagnostics.sourceVersion == Self.currentVersion
          ? "recovery" : "migration-v\(loaded.diagnostics.sourceVersion)"
        _ = try preserveOriginal(at: url, source: previous, reason: reason)
      }
      try write(records, to: url)
    }
  }

  func rewriteRecovered(_ result: JobHistoryLoadResult, source: Data, at url: URL) throws -> URL {
    try withHistoryLock(at: url, writing: true) {
      let reason = result.diagnostics.sourceVersion == Self.currentVersion
        ? "recovery" : "migration-v\(result.diagnostics.sourceVersion)"
      let archiveURL = try preserveOriginal(at: url, source: source, reason: reason)
      let document = try PersistenceFileAccess.jsonObject(from: source, kind: "job history")
      if var index = try segmentedIndex(document, at: url) {
        let protected = archiveSegmentProtection(at: url)
        for job in result.jobs {
          index.segments[job.id] = try writeSegment(job, for: url, protection: protected)
        }
        try writeIndex(index, at: url, protecting: protected)
      } else {
        try write(result.jobs, to: url)
      }
      return archiveURL
    }
  }

  func recoverUnreadable(at url: URL) throws -> URL? {
    try withHistoryLock(at: url, writing: true) {
      guard let source = try PersistenceFileAccess.readData(from: url, options: []) else { return nil }
      do {
        _ = try decodeHistory(source, at: url, normalizingInterrupted: false)
        return nil
      } catch let error as PersistenceStoreError where error.canRecoverByArchiving {
        let archive = try preserveOriginal(at: url, source: source, reason: "corrupt")
        try write([], to: url)
        return archive
      }
    }
  }

  private func preserveOriginal(at url: URL, source: Data, reason: String) throws -> URL {
    guard try PersistenceFileAccess.readData(from: url) == source else {
      throw PersistenceStoreError.changedDuringRecovery(url.path)
    }
    let archiveURL = try PersistenceRecoveryArchive().preserveOriginal(at: url, reason: reason)
    guard try PersistenceFileAccess.readData(from: archiveURL) == source,
          try PersistenceFileAccess.readData(from: url) == source else {
      throw PersistenceStoreError.changedDuringRecovery(url.path)
    }
    return archiveURL
  }

  private func write(_ jobs: [JobRecord], to url: URL) throws {
    let protected = archiveSegmentProtection(at: url)
    let normalized = Self.uniqueJobs(jobs).map(\.job)
    let payload = JobHistoryPayload(
      version: Self.currentVersion,
      generatedAt: Date(),
      jobs: normalized
    )
    let data = try JSONEncoder.scientificWorkbench.encode(payload)
    if data.count <= inlineByteLimit {
      try data.write(to: url, options: [.atomic])
      pruneSegments(at: url, referencedBy: nil, protecting: protected)
    } else {
      var index = SegmentedIndex()
      for job in normalized {
        index.order.append(job.id)
        index.segments[job.id] = try writeSegment(job, for: url, protection: protected)
      }
      try writeIndex(index, at: url, protecting: protected)
    }
  }

  private struct SegmentedIndex: Codable {
    var version = JobHistoryStore.currentVersion
    var segments: [UUID: String] = [:]
    var order: [UUID] = []
  }

  private struct SegmentUnavailable: LocalizedError {
    let identifier: String
    var errorDescription: String? { "The retained job history segment is missing or unreadable: \(identifier)." }
  }

  private func segmentedIndex(_ object: [String: Any], at url: URL) throws -> SegmentedIndex? {
    guard object["segments"] != nil else { return nil }
    let version = try PersistenceFileAccess.schemaVersion(in: object, kind: "job history", currentVersion: Self.currentVersion)
    guard version == 3, let index = try? PersistenceFileAccess.decode(SegmentedIndex.self, from: object),
          index.order.count == index.segments.count, Set(index.order) == Set(index.segments.keys) else {
      throw SegmentUnavailable(identifier: url.lastPathComponent)
    }
    return index
  }

  private func segmentURL(id: UUID, digest: String, for url: URL) throws -> URL {
    guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
      throw SegmentUnavailable(identifier: id.uuidString)
    }
    let directory = url.deletingLastPathComponent().appendingPathComponent("job-records", isDirectory: true)
    if let values = try? directory.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
       values.isSymbolicLink == true || values.isDirectory == false {
      throw PersistenceStoreError.unsafeFileType(directory.path)
    }
    return directory.appendingPathComponent("\(id.uuidString)-\(digest).json")
  }

  private func readSegment(id: UUID, digest: String, for url: URL) throws -> JobRecord {
    let file = try segmentURL(id: id, digest: digest, for: url)
    guard let data = try PersistenceFileAccess.readData(from: file), fingerprint(data) == digest,
          let record = try? JSONDecoder.scientificWorkbench.decode(JobRecord.self, from: data), record.id == id else {
      throw SegmentUnavailable(identifier: id.uuidString)
    }
    return record
  }

  private func writeSegment(_ job: JobRecord, for url: URL, protection: SegmentProtection?) throws -> String {
    let data = try JSONEncoder.scientificWorkbench.encode(job)
    let digest = fingerprint(data)
    let file = try segmentURL(id: job.id, digest: digest, for: url)
    try PersistenceFileAccess.validateSize(data.count, at: file)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let previous = try PersistenceFileAccess.readData(from: file)
    if previous != data {
      try PersistenceFileAccess.validateWriteTarget(file)
      try data.write(to: file, options: [.atomic])
      if previous == nil, let epochs = protection?.unreadableArchiveEpochs, !epochs.isEmpty {
        setSegmentEpochs(epochs, on: file)
      }
    }
    return digest
  }

  private func writeIndex(_ index: SegmentedIndex, at url: URL, protecting protected: SegmentProtection?) throws {
    let data = try JSONEncoder.scientificWorkbench.encode(index)
    try PersistenceFileAccess.validateSize(data.count, at: url)
    try data.write(to: url, options: [.atomic])
    pruneSegments(at: url, referencedBy: index, protecting: protected)
  }

  private struct ArchiveSegmentSnapshot: Codable {
    let archiveSHA256: String
    let epoch: UUID?
  }

  private struct SegmentProtection {
    var referencedFiles: Set<String> = []
    var unreadableArchiveEpochs: Set<UUID> = []
  }

  // Start archive epochs before writing derived segments, under the history lock.
  private func archiveSegmentProtection(at url: URL) -> SegmentProtection? {
    let manager = FileManager.default
    let recovery = url.deletingLastPathComponent().appendingPathComponent("recovery", isDirectory: true)
    guard manager.fileExists(atPath: recovery.path) else { return SegmentProtection() }
    guard let metadata = try? recovery.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
          metadata.isDirectory == true, metadata.isSymbolicLink != true,
          let archives = try? manager.contentsOfDirectory(at: recovery, includingPropertiesForKeys: nil) else { return nil }
    let prefix = url.deletingPathExtension().lastPathComponent + "."
    var protected = SegmentProtection()
    for archive in archives where archive.pathExtension == "json" && archive.lastPathComponent.hasPrefix(prefix) {
      guard let data = try? PersistenceFileAccess.readData(from: archive) else { return nil }
      if let object = try? PersistenceFileAccess.jsonObject(from: data, kind: "job history archive") {
        if let index = try? segmentedIndex(object, at: archive) {
          protected.referencedFiles.formUnion(segmentNames(in: index))
          continue
        }
        if object["segments"] == nil, object["jobs"] is [Any],
           (try? PersistenceFileAccess.schemaVersion(in: object, kind: "job history archive",
                                                     currentVersion: Self.currentVersion)) != nil {
          continue
        }
      }
      guard let epoch = try? protectionEpoch(for: archive, data: data) else { return nil }
      protected.unreadableArchiveEpochs.insert(epoch)
    }
    return protected
  }

  private func protectionEpoch(for archive: URL, data: Data) throws -> UUID {
    let marker = archive.appendingPathExtension("segment-protection")
    let digest = fingerprint(data)
    if let retained = try PersistenceFileAccess.readData(from: marker),
       let snapshot = try? JSONDecoder.scientificWorkbench.decode(ArchiveSegmentSnapshot.self, from: retained),
       snapshot.archiveSHA256 == digest, let epoch = snapshot.epoch {
      return epoch
    }
    // Older filename snapshots could not account for segments restored later.
    let epoch = UUID()
    let snapshot = ArchiveSegmentSnapshot(archiveSHA256: digest, epoch: epoch)
    try PersistenceFileAccess.validateWriteTarget(marker)
    let payload = try JSONEncoder.scientificWorkbench.encode(snapshot)
    try PersistenceFileAccess.validateSize(payload.count, at: marker)
    try payload.write(to: marker, options: [.atomic])
    return epoch
  }

  private static let segmentEpochAttribute = "org.scientific-workbench.job-segment-epochs"

  private func setSegmentEpochs(_ epochs: Set<UUID>, on file: URL) {
    let data = Data(epochs.map(\.uuidString).sorted().joined(separator: "\n").utf8)
    data.withUnsafeBytes { bytes in
      _ = setxattr(file.path, Self.segmentEpochAttribute, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
    }
  }

  private func segmentWasWritten(_ file: URL, after epochs: Set<UUID>) -> Bool {
    guard !epochs.isEmpty else { return true }
    var bytes = [UInt8](repeating: 0, count: 8192)
    let count = bytes.withUnsafeMutableBytes { buffer in
      getxattr(file.path, Self.segmentEpochAttribute, buffer.baseAddress, buffer.count, 0, XATTR_NOFOLLOW)
    }
    guard count > 0, let text = String(bytes: bytes.prefix(count), encoding: .utf8) else { return false }
    let marked = Set(text.split(separator: "\n").compactMap { UUID(uuidString: String($0)) })
    return epochs.isSubset(of: marked)
  }

  private func generatedSegments(at url: URL) throws -> [URL] {
    let manager = FileManager.default
    let directory = url.deletingLastPathComponent().appendingPathComponent("job-records", isDirectory: true)
    guard manager.fileExists(atPath: directory.path) else { return [] }
    guard let values = try? directory.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
          values.isSymbolicLink != true, values.isDirectory == true else {
      throw PersistenceStoreError.unsafeFileType(directory.path)
    }
    return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      .filter { file in
        guard file.lastPathComponent.range(
          of: #"\A[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}-[0-9a-f]{64}\.json\z"#, options: .regularExpression
        ) != nil else { return false }
        let metadata = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return metadata.isRegularFile == true && metadata.isSymbolicLink != true
      }
  }

  private func segmentNames(in index: SegmentedIndex) -> [String] {
    index.segments.map { "\($0.key.uuidString)-\($0.value).json" }
  }

  private func pruneSegments(
    at url: URL, referencedBy current: SegmentedIndex?, protecting protected: SegmentProtection?
  ) {
    guard let protected, let files = try? generatedSegments(at: url) else { return }
    let liveFiles = protected.referencedFiles.union(current.map(segmentNames(in:)) ?? [])
    for file in files where !liveFiles.contains(file.lastPathComponent) {
      guard segmentWasWritten(file, after: protected.unreadableArchiveEpochs) else { continue }
      try? FileManager.default.removeItem(at: file)
    }
  }

  private func fingerprint(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private func withHistoryLock<T>(at url: URL, writing: Bool, _ operation: () throws -> T) throws -> T {
    let directory = url.deletingLastPathComponent()
    if writing {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let lock = directory.appendingPathComponent("jobs.lock")
    let access = writing ? O_CREAT | O_RDWR : O_RDONLY
    let fd = open(lock.path, access | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
    if fd < 0, !writing, errno == ENOENT { return try operation() }
    guard fd >= 0 else { throw CocoaError(writing ? .fileWriteUnknown : .fileReadUnknown) }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      throw PersistenceStoreError.unsafeFileType(lock.path)
    }
    while flock(fd, writing ? LOCK_EX : LOCK_SH) != 0 {
      guard errno == EINTR else { throw CocoaError(writing ? .fileWriteUnknown : .fileReadUnknown) }
    }
    return try operation()
  }

  private static func uniqueJobs(_ jobs: [JobRecord]) -> [(job: JobRecord, index: Int)] {
    var retained: [(job: JobRecord, index: Int)] = []
    var indexesByID: [JobRecord.ID: Int] = [:]
    for (index, rawJob) in jobs.enumerated() {
      let job = deduplicatedIdentifiers(in: rawJob).job
      if let retainedIndex = indexesByID[job.id] {
        if evidenceDate(job) > evidenceDate(retained[retainedIndex].job) {
          retained[retainedIndex] = (job, index)
        }
      } else {
        indexesByID[job.id] = retained.count
        retained.append((job, index))
      }
    }
    return retained.sorted { $0.index < $1.index }
  }

  private static func normalizedLoadedJob(
    _ source: JobRecord, normalizingInterrupted: Bool
  ) -> (job: JobRecord, removedDuplicateIdentifiers: Int, normalizedInterrupted: Bool) {
    let deduplication = deduplicatedIdentifiers(in: source)
    var job = deduplication.job

    let wasInterrupted = normalizingInterrupted && (job.status == .queued || job.status == .running)
    if wasInterrupted {
      job.status = .cancelled
      job.finishedAt = job.finishedAt ?? Date()
      job.message = job.message ?? "Run was interrupted before the app closed."
    }
    return (job, deduplication.removed, wasInterrupted)
  }

  private static func deduplicatedIdentifiers(
    in source: JobRecord
  ) -> (job: JobRecord, removed: Int) {
    var job = source
    var removed = 0
    var artifactIDs: Set<Artifact.ID> = []
    job.artifacts = job.artifacts.filter { artifact in
      let inserted = artifactIDs.insert(artifact.id).inserted
      if !inserted { removed += 1 }
      return inserted
    }
    var nextActionIDs: Set<String> = []
    job.nextActions = job.nextActions.filter { action in
      let inserted = nextActionIDs.insert(action.id).inserted
      if !inserted { removed += 1 }
      return inserted
    }
    return (job, removed)
  }

  private static func evidenceDate(_ job: JobRecord) -> Date {
    job.finishedAt ?? job.startedAt ?? job.createdAt
  }
}

private struct JobHistoryPayload: Codable {
  var version: Int
  var generatedAt: Date
  var jobs: [JobRecord]
}

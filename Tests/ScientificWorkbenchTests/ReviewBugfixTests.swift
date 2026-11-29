import Foundation
@testable import ScientificWorkbench
import Testing

extension ScientificWorkbenchTests {
  @Test
  @MainActor
  func isolatedEnvironmentCredentialsAreRedactedWithoutAuthenticating() throws {
    let defaults = try #require(UserDefaults(suiteName: "Scientific-Workbench-Redaction-\(UUID())"))
    let names = ["OPENAI_API_KEY", "XAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY"]
    let environment = Dictionary(uniqueKeysWithValues: names.map { ($0, UUID().uuidString) })
    let store = WorkbenchStore(loadSecrets: false, defaults: defaults, loadPersistedState: false,
      credentialStore: SessionCloudCredentialStore(), environment: environment)
    #expect(store.openAIAPIKey.isEmpty && store.grokAPIKey.isEmpty && store.geminiAPIKey.isEmpty)
    for value in environment.values {
      #expect(store.redactedPreviewText("Test \(value)") == "Test [REDACTED]")
    }
  }

  @Test
  func jobHistoryArchivesLegacyBytesAndUpdatesLargeHistoriesAtomically() throws {
    let root = try makeScenarioFixture(name: "segmented-job-history", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let index = root.appendingPathComponent("jobs.json")
    var old = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("old").path,
                        createdAt: Date(timeIntervalSince1970: 1_000))
    old.status = .succeeded
    old.stdout = String(repeating: "legacy capture\n", count: 400)
    let encodedJob = try JSONSerialization.jsonObject(with: JSONEncoder.scientificWorkbench.encode(old))
    let legacy = try JSONSerialization.data(withJSONObject: ["version": 2, "jobs": [encodedJob]])
    try legacy.write(to: index, options: .withoutOverwriting)

    let store = JobHistoryStore(inlineByteLimit: 1_024)
    var recent = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("new").path,
                           createdAt: Date(timeIntervalSince1970: 2_000))
    recent.status = .running
    try store.upsert(recent, at: index)

    let archive = try #require(FileManager.default.contentsOfDirectory(
      at: root.appendingPathComponent("recovery"), includingPropertiesForKeys: nil
    ).first)
    #expect(try Data(contentsOf: archive) == legacy)
    let originalIndex = try Data(contentsOf: index)
    #expect(originalIndex.count < 1_024)

    let badTarget = root.appendingPathComponent("job-records")
    let files = try FileManager.default.contentsOfDirectory(at: badTarget, includingPropertiesForKeys: nil)
    let away = root.appendingPathComponent("held-records")
    try FileManager.default.moveItem(at: badTarget, to: away)
    try Data().write(to: badTarget, options: .withoutOverwriting)
    recent.status = .succeeded
    #expect(throws: (any Error).self) { try store.upsert(recent, at: index) }
    #expect(try Data(contentsOf: index) == originalIndex)
    try FileManager.default.moveItem(at: badTarget, to: root.appendingPathComponent("failed-target"))
    try FileManager.default.moveItem(at: away, to: badTarget)
    try store.upsert(recent, at: index)
    let records = try #require(try store.load(from: index))
    #expect(records.map(\.id) == [recent.id, old.id])
    #expect(records.map(\.status) == [.succeeded, .succeeded])
    #expect(records.last?.stdout == old.stdout)
    #expect(files.count == 2)
  }

  @Test
  @MainActor
  func damagedHistoryLoadsHealthyJobsAndKeepsReferencesAcrossSaveAndRecovery() async throws {
    let root = try makeScenarioFixture(name: "partial-segmented-history", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let state = root.appendingPathComponent(".scientificworkbench")
    let index = state.appendingPathComponent("jobs.json")
    let segments = state.appendingPathComponent("job-records")
    let history = JobHistoryStore(inlineByteLimit: 250)
    func makeJob(_ name: String, status: JobStatus) -> JobRecord {
      var job = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent(name).path)
      job.status = status
      return job
    }
    let damaged = makeJob("damaged", status: .succeeded)
    let healthy = makeJob("healthy", status: .succeeded)
    let interrupted = makeJob("interrupted", status: .running)
    try history.persist(jobs: [damaged, healthy, interrupted], to: index)
    let files = try FileManager.default.contentsOfDirectory(at: segments, includingPropertiesForKeys: nil)
    let damagedFile = try #require(files.first { $0.lastPathComponent.hasPrefix(damaged.id.uuidString) })
    let originalSegment = try Data(contentsOf: damagedFile)
    try Data("unreadable".utf8).write(to: damagedFile, options: .atomic)
    let partial = try #require(try history.loadRecovering(from: index))
    #expect(partial.diagnostics.unavailableSegmentCount == 1)
    #expect(Set(partial.jobs.map(\.id)) == Set([healthy.id, interrupted.id]))
    let defaults = try #require(UserDefaults(suiteName: "Scientific-Workbench-Followup-\(UUID())"))
    defaults.set(root.path, forKey: "outputRootPath")
    let store = WorkbenchStore(loadSecrets: false, defaults: defaults, deferJobHistoryHydration: true)
    await store.waitForJobHistoryRestore()
    #expect(store.unavailableJobHistoryNotice?.contains("1 unavailable") == true)
    #expect(store.jobs.first { $0.id == interrupted.id }?.status == .cancelled)
    let new = makeJob("new", status: .succeeded)
    try history.upsert(new, at: index)
    let again = try #require(try history.loadRecovering(from: index))
    #expect(again.diagnostics.unavailableSegmentCount == 1)
    #expect(Set(again.jobs.map(\.id)) == Set([new.id, healthy.id, interrupted.id]))
    #expect(try Data(contentsOf: damagedFile) == Data("unreadable".utf8))
    try originalSegment.write(to: damagedFile, options: .atomic)
    store.reloadJobHistory()
    await store.waitForJobHistoryRestore()
    #expect(store.unavailableJobHistoryNotice == nil)
    #expect(Set(store.jobs.map(\.id)) == Set([damaged.id, healthy.id, interrupted.id, new.id]))
  }

  @Test
  @MainActor
  func healthyHistoryRemainsVisibleWhenRecoveryCannotWrite() async throws {
    let root = try makeScenarioFixture(name: "readable-unwritable-recovery", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let output = root.appendingPathComponent("Downloads")
    let state = output.appendingPathComponent(".scientificworkbench")
    let index = state.appendingPathComponent("jobs.json")
    let segments = state.appendingPathComponent("job-records")
    let history = JobHistoryStore(inlineByteLimit: 250)
    var completed = JobRecord(capability: sampleCapability(), runDirectory: output.appendingPathComponent("complete").path)
    completed.status = .succeeded
    let waiting = JobRecord(capability: sampleCapability(), runDirectory: output.appendingPathComponent("waiting").path)
    let missing = JobRecord(capability: sampleCapability(), runDirectory: output.appendingPathComponent("missing").path)
    try history.persist(jobs: [completed, waiting, missing], to: index)
    let files = try FileManager.default.contentsOfDirectory(at: segments, includingPropertiesForKeys: nil)
    let absent = try #require(files.first { $0.lastPathComponent.hasPrefix(missing.id.uuidString) })
    try FileManager.default.moveItem(at: absent, to: root.appendingPathComponent("held-segment"))
    let original = try Data(contentsOf: index)
    var latest: WorkbenchStore?
    for deferred in [false, true] {
      let defaults = try #require(UserDefaults(suiteName: "Scientific-Workbench-Rewrite-\(UUID())"))
      defaults.set(output.path, forKey: "outputRootPath")
      let store = WorkbenchStore(loadSecrets: false, defaults: defaults, deferJobHistoryHydration: deferred,
                                 filesystemSafetyPolicy: FilesystemSafetyPolicy(homeDirectory: root))
      await store.waitForJobHistoryRestore()
      #expect(Set(store.jobs.map(\.id)) == [completed.id, waiting.id])
      #expect(store.jobs.first { $0.id == waiting.id }?.status == .cancelled)
      #expect(store.unavailableJobHistoryNotice?.contains("1 unavailable") == true)
      #expect(store.jobHistorySaveError?.contains("Could not save recovered job history") == true)
      #expect(try Data(contentsOf: index) == original)
      latest = store
    }
    let store = try #require(latest)
    store.outputRootRiskApproved = true
    store.reloadJobHistory()
    await store.waitForJobHistoryRestore()
    #expect(store.jobHistorySaveError == nil)
    #expect(store.unavailableJobHistoryNotice?.contains("1 unavailable") == true)
    #expect(try Data(contentsOf: index) != original)
    let archived = try #require(store.lastPersistenceRecoveryArchivePath)
    #expect(try Data(contentsOf: URL(fileURLWithPath: archived)) == original)
  }

  @Test
  @MainActor
  func historyRecoveryReloadsTheIndexWhenAnotherWriterReplacesIt() async throws {
    for deferred in [false, true] {
      let root = try makeScenarioFixture(name: "history-recovery-conflict", files: [:])
      defer { try? FileManager.default.removeItem(at: root) }
      let index = root.appendingPathComponent(".scientificworkbench/jobs.json")
      let interrupted = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("old").path)
      var completed = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("new").path)
      completed.status = .succeeded
      let replacement = completed
      try JobHistoryStore().persist(jobs: [interrupted], to: index)
      let defaults = try #require(UserDefaults(suiteName: "Scientific-Workbench-Conflict-\(UUID())"))
      defaults.set(root.path, forKey: "outputRootPath")
      let store = WorkbenchStore(
        loadSecrets: false, defaults: defaults, deferJobHistoryHydration: deferred,
        rewriteJobHistory: { result, source, url in
          let writer = JobHistoryStore()
          try writer.persist(jobs: [replacement], to: url)
          return try writer.rewriteRecovered(result, source: source, at: url)
        }
      )
      await store.waitForJobHistoryRestore()
      #expect(store.jobs.map(\.id) == [replacement.id])
      #expect(store.selectedJobID == replacement.id)
      #expect(store.jobHistorySaveError == nil)
      #expect(store.lastPersistenceRecoveryArchivePath == nil)
      #expect(try JobHistoryStore().load(from: index)?.map(\.id) == [replacement.id])
    }
  }

  @Test
  func unreadableHistoryRecoveryKeepsAnIndexReplacedByAnotherWriter() throws {
    let root = try makeScenarioFixture(name: "unreadable-history-conflict", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let index = root.appendingPathComponent("jobs.json")
    let history = JobHistoryStore()
    try Data("{incomplete".utf8).write(to: index)
    #expect(throws: PersistenceStoreError.invalidDocument("job history")) {
      try history.loadRecovering(from: index)
    }
    var completed = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("job").path)
    completed.status = .succeeded
    try history.persist(jobs: [completed], to: index)
    let replacement = try Data(contentsOf: index)
    #expect(try history.recoverUnreadable(at: index) == nil)
    #expect(try Data(contentsOf: index) == replacement)
    #expect(try history.load(from: index)?.map(\.id) == [completed.id])
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("recovery").path))
  }

  @Test
  @MainActor
  func reloadingMissingHistoryClearsPreviouslyShownJobs() async throws {
    let root = try makeScenarioFixture(name: "missing-history-reload", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let index = root.appendingPathComponent(".scientificworkbench/jobs.json")
    var job = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("job").path)
    job.status = .succeeded
    try JobHistoryStore().persist(jobs: [job], to: index)
    let defaults = try #require(UserDefaults(suiteName: "Scientific-Workbench-Missing-History-\(UUID())"))
    defaults.set(root.path, forKey: "outputRootPath")
    let store = WorkbenchStore(loadSecrets: false, defaults: defaults)
    #expect(store.selectedJobID == job.id)
    try FileManager.default.moveItem(at: index, to: root.appendingPathComponent("held-index.json"))
    store.reloadJobHistory()
    await store.waitForJobHistoryRestore()
    #expect(store.jobs.isEmpty)
    #expect(store.selectedJobID == nil)
    #expect(store.unavailableJobHistoryNotice == nil)
    #expect(!FileManager.default.fileExists(atPath: index.path))
  }

  @Test
  @MainActor
  func corruptHistoryBackupProtectsOldSegmentsWithoutBlockingLaterCleanup() throws {
    let root = try makeScenarioFixture(name: "corrupt-history-retention", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let state = root.appendingPathComponent(".scientificworkbench")
    let index = state.appendingPathComponent("jobs.json")
    let segments = state.appendingPathComponent("job-records")
    let history = JobHistoryStore(inlineByteLimit: 250)
    var first = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("first").path)
    first.status = .succeeded
    var absent = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("absent").path)
    absent.status = .succeeded
    try history.persist(jobs: [first, absent], to: index)
    func segmentNames() throws -> Set<String> {
      try Set(FileManager.default.contentsOfDirectory(atPath: segments.path))
    }
    let missingName = try #require(try segmentNames().first { $0.hasPrefix(absent.id.uuidString) })
    let missing = segments.appendingPathComponent(missingName)
    let held = root.appendingPathComponent("held-segment.json")
    try FileManager.default.moveItem(at: missing, to: held)
    let retainedBytes = try Data(contentsOf: held)
    let beforeCorruption = try segmentNames()
    let broken = Data("{incomplete index".utf8)
    try broken.write(to: index, options: .atomic)
    let defaults = try #require(UserDefaults(suiteName: "Scientific-Workbench-Corrupt-\(UUID())"))
    defaults.set(root.path, forKey: "outputRootPath")
    let store = WorkbenchStore(loadSecrets: false, defaults: defaults)
    let corruptArchive = try #require(store.lastPersistenceRecoveryArchivePath)
    #expect(try Data(contentsOf: URL(fileURLWithPath: corruptArchive)) == broken)
    #expect(try segmentNames() == beforeCorruption)

    try FileManager.default.copyItem(at: held, to: missing)
    let historicalSegments = beforeCorruption.union([missingName])
    var later = JobRecord(capability: sampleCapability(), runDirectory: root.appendingPathComponent("next").path)
    later.status = .succeeded
    try history.upsert(later, at: index)
    let referencedByValidArchive = try segmentNames().subtracting(historicalSegments)
    _ = try PersistenceRecoveryArchive().preserveOriginal(at: index, reason: "check")
    later.stdout = "Version two"
    try history.upsert(later, at: index)
    let unreferencedNext = try segmentNames().subtracting(historicalSegments.union(referencedByValidArchive))
    later.stdout = "Version three"
    try history.upsert(later, at: index)
    let after = try segmentNames()
    #expect(historicalSegments.isSubset(of: after))
    #expect(try Data(contentsOf: missing) == retainedBytes)
    #expect(referencedByValidArchive.count == 1)
    #expect(referencedByValidArchive.isSubset(of: after))
    #expect(unreferencedNext.count == 1)
    #expect(unreferencedNext.isDisjoint(with: after))
    #expect(try history.load(from: index)?.first?.stdout == later.stdout)
    #expect(try Data(contentsOf: URL(fileURLWithPath: corruptArchive)) == broken)
  }

  @Test
  func clearingHistoryPrunesGeneratedSegmentsButKeepsRecoverySnapshots() throws {
    let root = try makeScenarioFixture(name: "history-prune", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let index = root.appendingPathComponent("jobs.json")
    let segments = root.appendingPathComponent("job-records")
    let history = JobHistoryStore(inlineByteLimit: 250)
    var job = JobRecord(capability: sampleCapability(), runDirectory: root.path)
    job.status = .succeeded
    try history.upsert(job, at: index)
    let first = try #require(FileManager.default.contentsOfDirectory(at: segments, includingPropertiesForKeys: nil).first)
    let archive = try PersistenceRecoveryArchive().preserveOriginal(at: index, reason: "test")
    let archivedIndex = try Data(contentsOf: archive)
    let retainedBytes = try Data(contentsOf: first)
    job.stdout = "Current version"
    try history.upsert(job, at: index)
    #expect(try FileManager.default.contentsOfDirectory(atPath: segments.path).count == 2)
    job.stdout = "Another version"
    try history.upsert(job, at: index)
    #expect(try FileManager.default.contentsOfDirectory(atPath: segments.path).count == 2)
    let note = segments.appendingPathComponent("retained-note.txt")
    try Data("Local note".utf8).write(to: note, options: .withoutOverwriting)
    try JobHistoryStore().persist(jobs: [], to: index)
    #expect(try history.load(from: index)?.isEmpty == true)
    #expect(try Set(FileManager.default.contentsOfDirectory(atPath: segments.path)) == [first.lastPathComponent, note.lastPathComponent])
    #expect(try Data(contentsOf: first) == retainedBytes)
    #expect(try Data(contentsOf: archive) == archivedIndex)
  }

  @Test
  func cancellationFinishesWithPartialLogsWhenEscalationCannotStopTheGroup() async throws {
    let root = try makeScenarioFixture(name: "cancellation-escalation-exhausted", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let launched = root.appendingPathComponent("launch")
    let exited = root.appendingPathComponent("exit")
    let clock = ReviewDeadlineClock()
    let group = UnstoppableReviewGroup()
    defer { group.exit() }
    let runner = ProcessRunner(defaultTimeoutSeconds: 1, deadlineClock: { clock.now() },
      makeGroup: { _, _, _, stdout, _ in
        try stdout.write(contentsOf: Data("partial output\n".utf8))
        try Data().write(to: launched, options: .withoutOverwriting)
        return group
      })
    let run = Task {
      try await runner.run(ProcessCommand(executable: "/unused", arguments: [], workingDirectory: root.path),
        retainingLogs: RunLogArchive(runDirectory: root.path, secrets: []),
        onProcessExit: { try? Data().write(to: exited, options: .withoutOverwriting) })
    }
    defer { run.cancel() }
    try await waitForReviewMarker(launched)
    await runner.cancelAll()
    clock.expire()
    try await waitForReviewMarker(exited)
    let result = try await run.value
    #expect(result.wasCancelled && result.processGroupStillRunning)
    #expect(result.stdout == "partial output\n")
    #expect(result.retainedLogs.contains(.stdout))
    let job = await JobRunBundleService().finalize(JobRecord(capability: sampleCapability(), runDirectory: root.path),
                                                  completion: .finished(result), secrets: [])
    #expect(job.status == .cancelled)
    #expect(job.message?.contains("still running") == true)
    #expect(group.terminationStatus == nil)
    group.exit()
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    while group.terminationStatus == nil && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(group.terminationStatus == 0)
  }

  @Test
  func rejectedFullLogArchiveKeepsTheRedactedToolOutcome() async throws {
    let root = try makeScenarioFixture(name: "log-archive-outcome", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("stdout.txt"), withIntermediateDirectories: false)
    let sample = "synthetic-test-credential-for-redaction"
    let result = try await ProcessRunner().run(
      ProcessCommand(executable: "/usr/bin/printf", arguments: [
        "%s", #"{"tool":"profile_table","status":"BLOCKED","message":"SEED"}"#
          .replacingOccurrences(of: "SEED", with: sample)
      ], workingDirectory: root.path),
      retainingLogs: RunLogArchive(runDirectory: root.path, secrets: [sample])
    )
    #expect(result.exitCode == 0)
    #expect(result.logRetentionFailures == [.stdout])
    #expect(result.retainedLogs == [.stderr])
    #expect(!result.stdout.contains(sample))
    let job = await JobRunBundleService().finalize(
      JobRecord(capability: sampleCapability(), runDirectory: root.path),
      completion: .finished(result), secrets: [sample]
    )
    #expect(job.status == .blocked)
    #expect(job.warnings.contains { $0.contains("full stdout.txt") })
    #expect(!job.stdout.contains(sample))
    try Data(#"{"tool":"profile_table","status":"BLOCKED","warnings":[{"message":"Tool warning"}]}"#.utf8)
      .write(to: root.appendingPathComponent("summary.json"), options: .withoutOverwriting)
    let historyURL = root.appendingPathComponent("snapshot/jobs.json")
    try JobHistoryStore().persist(jobs: [job], to: historyURL)
    var reopened = try #require(try JobHistoryStore().load(from: historyURL)?.first)
    JobRunBundleService().hydrate(&reopened)
    let artifactIDs = reopened.artifacts.map(\.id)
    JobRunBundleService().hydrate(&reopened)
    #expect(reopened.artifacts.map(\.id) == artifactIDs)
    #expect(reopened.warnings.filter { $0.contains("full stdout.txt") }.count == 1)
    #expect(reopened.warnings.contains("Tool warning"))
  }

  @Test
  func cancellationAfterObservedExitPreservesTheSuccessfulResult() async throws {
    let runner = ProcessRunner()
    let command = ProcessCommand(executable: "/usr/bin/printf",
                                 arguments: ["%s", "terminal output"], workingDirectory: nil)
    let result = try await runner.run(command, onProcessExit: { await runner.cancelAll() })
    #expect(result.exitCode == 0)
    #expect(result.stdout == "terminal output")
    #expect(!result.wasCancelled)
  }

  @Test
  func processRunnerKeepsTheFirstTerminalEventAcrossSignalEscalation() async throws {
    for cancelBeforeDeadline in [true, false] {
      let root = try makeScenarioFixture(name: "cancel-timeout-precedence", files: [:])
      defer { try? FileManager.default.removeItem(at: root) }
      let ready = root.appendingPathComponent("ready")
      let term = root.appendingPathComponent("term")
      let clock = ReviewDeadlineClock()
      let runner = ProcessRunner(defaultTimeoutSeconds: 1, deadlineClock: { clock.now() })
      let command = ProcessCommand(executable: "/bin/sh", arguments: [
        "-c", """
          trap 'printf term > "$2"' TERM
          trap ':' INT
          printf 'partial output\n'
          printf ready > "$1"
          while :; do /bin/sleep 0.1; done
          """, "fixture", ready.path, term.path
      ], workingDirectory: root.path)
      let partial = ReviewInterruptedOutput()
      let run = Task {
        try await runner.run(command, retainingLogs: RunLogArchive(runDirectory: root.path, secrets: []),
          onInterrupted: { await partial.record($0) })
      }
      defer { run.cancel() }
      try await waitForReviewMarker(ready)
      if cancelBeforeDeadline {
        let cancellation = Task { await runner.cancelAll() }
        try await waitForReviewMarker(term)
        clock.expire()
        await cancellation.value
        let result = try await run.value
        #expect(result.wasCancelled)
        #expect(result.stdout.contains("partial output"))
      } else {
        clock.expire()
        await runner.cancelAll()
        await #expect(throws: ProcessRunnerError.timedOut(1)) { try await run.value }
        #expect(await partial.snapshot()?.stdout.contains("partial output") == true)
      }
    }
  }

  private func waitForReviewMarker(_ url: URL) async throws {
    for _ in 0..<100 {
      if FileManager.default.fileExists(atPath: url.path) { return }
      try await Task.sleep(for: .milliseconds(30))
    }
    throw CocoaError(.fileNoSuchFile)
  }

  @Test
  func declaredDirectoryDoesNotMaskChangedFilesThatFollowIt() throws {
    let root = try makeScenarioFixture(name: "directory-contract", files: [
      "summary.json": #"{"tool":"profile_table","status":"ok"}"#,
      "artifacts/table.csv": "a,b\n1,2\n",
      "manifest.json": """
        {"outputs":[{"path":"artifacts","exists":true,"sha256":null},
        {"path":"artifacts/table.csv","exists":true,"size_bytes":8,
        "sha256":"492d5ea496056f1a6a6592241032fab764c321596317930b4fa0e1e8bc3b7470"}]}
        """
    ])
    defer { try? FileManager.default.removeItem(at: root) }
    var job = JobRecord(capability: sampleCapability(), runDirectory: root.path)
    job.status = .succeeded
    let service = JobEvidenceAssessmentService()
    #expect(service.assess(job: job).stages.first { $0.title == "Artifact contract" }?.level == .incomplete)
    try Data("x,y\n1,2\n".utf8).write(to: root.appendingPathComponent("artifacts/table.csv"))
    #expect(service.assess(job: job).stages.first { $0.title == "Artifact contract" }?.level == .fail)
  }
}

private final class ReviewDeadlineClock: @unchecked Sendable {
  private let lock = NSLock()
  private var instant = ContinuousClock.Instant.now

  func now() -> ContinuousClock.Instant {
    lock.withLock { instant }
  }

  func expire() {
    lock.withLock { instant = instant.advanced(by: .seconds(2)) }
  }
}

private actor ReviewInterruptedOutput {
  private var output: InterruptedProcessOutput?

  func record(_ value: InterruptedProcessOutput) { output = value }
  func snapshot() -> InterruptedProcessOutput? { output }
}

private final class UnstoppableReviewGroup: ProcessGroupControlling, @unchecked Sendable {
  private let lock = NSLock()
  private var exited = false
  private var reaped = false

  var terminationStatus: Int32? { lock.withLock { reaped ? 0 : nil } }

  func poll() throws -> Bool {
    lock.withLock {
      reaped = exited
      return !reaped
    }
  }

  func exit() { lock.withLock { exited = true } }
  func groupIsAlive() -> Bool { lock.withLock { !exited } }
  func signalGroup(_ signal: Int32) throws { throw CocoaError(.fileWriteNoPermission) }
}

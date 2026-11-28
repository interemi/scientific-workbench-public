import Foundation
@testable import ScientificWorkbench
import Testing

extension ScientificWorkbenchTests {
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
  }

  @Test
  func cancellationAfterObservedExitPreservesTheSuccessfulResult() async throws {
    let runner = ProcessRunner()
    let command = ProcessCommand(executable: "/usr/bin/printf",
                                 arguments: ["%s", "terminal output"], workingDirectory: nil)
    let result = try await runner.run(command, onProcessExit: { await runner.cancelAll() })
    #expect(result.exitCode == 0)
    #expect(result.stdout == "terminal output")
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

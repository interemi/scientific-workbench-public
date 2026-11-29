import Foundation
@testable import ScientificWorkbench
import Testing

extension ScientificWorkbenchTests {
  @Test
  func portableRunSharesSelectedEvidenceAndVerifiesHashesWithoutExtraction() async throws {
    let root = try makeScenarioFixture(
      name: "portable-run-package",
      files: [
        "run/publish.csv": "id,flux\n1234567890123456789,0.42\n",
        "run/private.csv": "name,source\nexample,/Users/synthetic/private.fits\n",
        "run/command.txt": "synthetic-secret-credential",
        "run/notes.json": "{\"prompt\":\"private background text\"}",
      ]
    )
    defer { try? FileManager.default.removeItem(at: root) }
    let run = root.appendingPathComponent("run")
    let source = try FirstRunExampleService().create(.table, at: root.appendingPathComponent("example"))
    let capability = sampleCapability()
    var job = JobRecord(capability: capability, runDirectory: run.path)
    job.status = .succeeded
    job.requestInputPaths = source.inputPaths
    job.requestRawArguments = "private argument from another scope"
    job.artifacts = ArtifactDiscovery().discover(in: run.path)
    let service = RunProvenanceService()
    let start = await service.captureStart(
      request: .init(capabilityID: job.capabilityID, inputPaths: job.requestInputPaths, outputDirectory: run.path,
                     rawArguments: job.requestRawArguments),
      capability: capability, skillRoot: root.path, outputRootConfirmationUsed: false, secrets: []
    )
    let original = try service.write(start: start, job: job)
    let originalEvidence = try Data(contentsOf: original.url)
    job.artifacts.append(original)

    let packages = PortableRunPackageService()
    let destination = root.appendingPathComponent("portable.zip")
    let share = try #require(job.artifacts.first { $0.relativePath == "publish.csv" })
    let privateOutput = try #require(job.artifacts.first { $0.relativePath == "private.csv" })
    #expect(packages.exportAvailability(for: job).fixtures.map(\.input) == [1])
    let exported = try packages.export(job: job, selection: .init(outputIDs: [share.id], fixtureIDs: [1]),
                                       to: destination, secrets: ["synthetic-secret-credential"])
    let archive = try Data(contentsOf: destination)
    var files = try PortableRunZIP.decode(archive)
    #expect(Set(files.keys) == [
      "manifest.json", "summary.json", "readme.md", "scripts/verify_package.py", "scripts/verify_tool.py",
      "fixtures/input-1.csv", "outputs/output-1.csv",
    ])
    #expect(files["outputs/output-1.csv"] == Data("id,flux\n1234567890123456789,0.42\n".utf8))
    #expect(!String(decoding: archive, as: UTF8.self).contains(root.path))
    #expect(!String(decoding: archive, as: UTF8.self).contains("private argument from another scope"))
    #expect(!String(decoding: archive, as: UTF8.self).contains("synthetic-secret-credential"))
    #expect(!String(decoding: archive, as: UTF8.self).contains("private background text"))
    let beforeReview = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    let verified = try packages.review(at: destination)
    #expect(verified.summary.sourceJobID == job.id)
    #expect(verified.includesSelectedData)
    #expect(verified.entries.map(\.sha256) == exported.entries.map(\.sha256))
    #expect(verified.dependencyWarnings(capabilities: [], environment: nil).contains {
      $0.contains("capability is missing")
    })
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == beforeReview)
    #expect(try Data(contentsOf: original.url) == originalEvidence)
    #expect(try Data(contentsOf: destination) == archive)

    let omitted = root.appendingPathComponent("omitted.zip")
    let withoutData = try packages.export(job: job, selection: .init(), to: omitted, secrets: [])
    #expect(!withoutData.includesSelectedData)
    #expect(!withoutData.entries.contains { $0.kind == .syntheticFixture })
    let privateDestination = root.appendingPathComponent("private.zip")
    #expect(throws: PortableRunPackageService.Unavailable.unsafeContent) {
      try packages.export(job: job, selection: .init(outputIDs: [privateOutput.id]), to: privateDestination, secrets: [])
    }
    #expect(!FileManager.default.fileExists(atPath: privateDestination.path))
    #expect(throws: PortableRunPackageService.Unavailable.outputLocation) {
      try packages.export(job: job, selection: .init(), to: destination, secrets: [])
    }

    files["outputs/output-1.csv"] = Data("id,flux\n1234567890123456789,0.43\n".utf8)
    let changed = root.appendingPathComponent("changed.zip")
    try PortableRunZIP.encode(files).write(to: changed, options: .withoutOverwriting)
    #expect(throws: PortableRunPackageService.Unavailable.package) { try packages.review(at: changed) }
  }

  @Test
  func portableRunPreservesUnitsAndRejectsAnotherOutputsBytesAtTheSelectedPath() async throws {
    let header = """
      # %ECSV 1.0
      # ---
      # datatype:
      # - {name: speed, unit: km / s, datatype: float64}
      # - {name: motion, unit: mas / yr, datatype: float64}
      # - {name: name, datatype: string}
      # delimiter: ','
      # schema: astropy-2.0
      speed,motion,name

      """
    let aBytes = Data((header + "1,2,A / B\n").utf8)
    let bBytes = Data((header + "3,4,A / B\n").utf8)
    let root = try makeScenarioFixture(name: "portable-verified-units", files: [
      "run/a.ecsv": String(decoding: aBytes, as: UTF8.self),
      "run/b.ecsv": String(decoding: bBytes, as: UTF8.self)
    ])
    defer { try? FileManager.default.removeItem(at: root) }
    let run = root.appendingPathComponent("run")
    let capability = sampleCapability()
    var job = JobRecord(capability: capability, runDirectory: run.path)
    job.status = .succeeded
    job.artifacts = ArtifactDiscovery().discover(in: run.path)
    let a = try #require(job.artifacts.first { $0.relativePath == "a.ecsv" })
    let b = try #require(job.artifacts.first { $0.relativePath == "b.ecsv" })
    let provenance = RunProvenanceService()
    let start = await provenance.captureStart(
      request: .init(capabilityID: capability.id, inputPaths: [], outputDirectory: run.path, rawArguments: ""),
      capability: capability, skillRoot: root.path, outputRootConfirmationUsed: false, secrets: []
    )
    job.artifacts.append(try provenance.write(start: start, job: job))

    let table = TablePreviewService()
    let scope = TableSynthesisScope(cursor: .first, rows: 2...2, columns: 1...2)
    #expect(try await table.readEvidence(a, in: job, scope: scope, redact: { $0 }).cells.map(\.value) == ["1", "2"])
    let packages = PortableRunPackageService()
    let exported = root.appendingPathComponent("verified.zip")
    let report = try packages.export(job: job, selection: .init(outputIDs: [a.id]), to: exported, secrets: [])
    #expect(try PortableRunZIP.decode(Data(contentsOf: exported))["outputs/output-1.ecsv"] == aBytes)
    #expect(report.entries.first { $0.kind == .selectedOutput }?.originalSHA256 ==
      RunFileFingerprint.read(a.url, maximumBytes: RunFileFingerprint.defaultReadBudget).sha256)
    #expect(try packages.review(at: exported).includesSelectedData)

    try bBytes.write(to: a.url, options: .atomic)
    await #expect(throws: RunEvidenceUnavailable.changedArtifact) {
      try await table.readEvidence(a, in: job, scope: scope, redact: { $0 })
    }
    #expect(throws: PortableRunPackageService.Unavailable.changedArtifact) {
      try packages.export(job: job, selection: .init(outputIDs: [a.id]),
                          to: root.appendingPathComponent("changed.zip"), secrets: [])
    }
    #expect(try await table.readEvidence(b, in: job, scope: scope, redact: { $0 }).cells.map(\.value) == ["3", "4"])
    #expect(!PortableRunContent.isShareableText(Data("example,/Users/fixture/private.csv\n".utf8), secrets: []))
  }

  @Test
  func legacyDuckDBPreviewWithoutPathEvidenceIsNotOfferedForExport() async throws {
    let root = try makeScenarioFixture(name: "legacy-duckdb-preview", files: [
      "run/tables/duckdb_preview.csv": "id,flux\n1,0.42\n",
      "run/summary.json": #"{"tool":"duckdb_workbench","status":"ok"}"#
    ])
    defer { try? FileManager.default.removeItem(at: root) }
    let run = root.appendingPathComponent("run")
    let capability = CapabilityEntry(id: "duckdb_workbench", label: "DuckDB", script: "scripts/duckdb_workbench.py",
      visibleBlock: "tables", kind: "golden_path", supportLevel: "stable", platform: "portable",
      requiresDatanalysis: false, preflightMode: "none", smokeTier: "full", shortDescription: "Query tables.")
    var job = JobRecord(capability: capability, runDirectory: run.path)
    job.status = .succeeded
    job.artifacts = ArtifactDiscovery().discover(in: run.path)
    let service = RunProvenanceService()
    let start = await service.captureStart(
      request: .init(capabilityID: capability.id, inputPaths: [], outputDirectory: run.path, rawArguments: ""),
      capability: capability, skillRoot: root.path, outputRootConfirmationUsed: false, secrets: []
    )
    let provenance = try service.write(start: start, job: job)
    job.artifacts.append(provenance)
    let artifact = try #require(job.artifacts.first { $0.relativePath == "tables/duckdb_preview.csv" })
    let packages = PortableRunPackageService()
    #expect(packages.exportAvailability(for: job).candidates.map(\.id) == [artifact.id])

    var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: provenance.url)) as? [String: Any])
    let records = try #require(object["outputs"] as? [[String: Any]])
    object["outputs"] = records.map { $0.filter { $0.key != "relativePathSHA256" } }
    try JSONSerialization.data(withJSONObject: object).write(to: provenance.url, options: .atomic)
    let legacyChoice = packages.exportAvailability(for: job)
    #expect(legacyChoice.canExportEvidence)
    #expect(legacyChoice.candidates.isEmpty && legacyChoice.unavailableCount == 1)
    #expect(throws: RunEvidenceUnavailable.missingProvenance) {
      try packages.export(job: job, selection: .init(outputIDs: [artifact.id]),
                          to: root.appendingPathComponent("legacy.zip"), secrets: [])
    }
    let metadata = try packages.export(job: job, selection: .init(),
      to: root.appendingPathComponent("evidence-only.zip"), secrets: [])
    #expect(!metadata.includesSelectedData)
  }

  @Test
  func evidenceOnlyExportRequiresReadableRunProvenance() throws {
    let root = try makeScenarioFixture(name: "portable-run-no-provenance", files: ["run/preview.csv": "x\n1\n"])
    defer { try? FileManager.default.removeItem(at: root) }
    let run = root.appendingPathComponent("run")
    let index = run.appendingPathComponent(JobRunProvenance.filename)
    var job = JobRecord(capability: sampleCapability(), runDirectory: run.path)
    job.status = .succeeded
    job.artifacts = ArtifactDiscovery().discover(in: run.path)
    let packages = PortableRunPackageService()
    let destination = root.appendingPathComponent("evidence.zip")
    for unreadable in [false, true] {
      if unreadable { try Data("unfinished JSON".utf8).write(to: index, options: .withoutOverwriting) }
      let availability = packages.exportAvailability(for: job)
      #expect(!availability.canExportEvidence)
      #expect(availability.candidates.isEmpty && availability.fixtures.isEmpty)
      #expect(throws: PortableRunPackageService.Unavailable.provenance) {
        try packages.export(job: job, selection: .init(), to: destination, secrets: [])
      }
      #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
  }

  @Test
  func portableZIPKeepsBinaryBytesAndRejectsUnsupportedMemberNames() throws {
    let members = ["readme.md": Data("Verified members\n".utf8), "outputs/output-1.png": Data([0, 0x80, 0xFF, 0])]
    let canonical = try PortableRunZIP.encode(members)
    #expect(try PortableRunZIP.decode(canonical) == members)
    #expect(throws: PortableRunZIP.Invalid.archive) { try PortableRunZIP.decode(Data(canonical.dropLast())) }
    #expect(throws: PortableRunZIP.Invalid.archive) { try PortableRunZIP.encode(["outer/../summary.json": Data()]) }
    #expect(throws: PortableRunZIP.Invalid.archive) { try PortableRunZIP.encode(["/summary.json": Data()]) }
  }
}

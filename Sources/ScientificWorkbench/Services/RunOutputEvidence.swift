import Foundation

enum RunEvidenceUnavailable: Error, Sendable {
  case unfinishedJob, missingArtifact, missingSummary, ambiguousSummary, missingProvenance, changedArtifact, invalidSummary
  case invalidTableRange, noNumericCells

  var reason: String {
    switch self {
    case .unfinishedJob: "The linked job did not succeed."
    case .missingArtifact: "The registered artifact is missing or unreadable."
    case .missingSummary: "The registered summary is missing or unreadable."
    case .ambiguousSummary: "Multiple registered summaries match. Select a single artifact to review."
    case .missingProvenance: "The retained provenance cannot identify this output. Rerun the job to record its output identity."
    case .changedArtifact: "The current artifact does not match a recorded output hash."
    case .invalidSummary: "The summary did not contain usable measurements or diagnostics for this tool."
    case .invalidTableRange: "The selected table range is unavailable or exceeds the supported size."
    case .noNumericCells: "The selected range contains no retained finite numeric cells."
    }
  }
}

struct RunOutputEvidence {
  let url: URL
  let source: String
  private let output: JobRunProvenance.Output

  init(artifact: Artifact, job: JobRecord, provenance: JobRunProvenance? = nil) throws {
    guard job.status == .succeeded else { throw RunEvidenceUnavailable.unfinishedJob }
    let inspection = ArtifactInspectionService()
    guard job.artifacts.contains(artifact), let preview = inspection.previewURL(for: artifact, in: job) else {
      throw RunEvidenceUnavailable.missingArtifact
    }
    let root = FilesystemPath.canonicalURL(job.runDirectory)
    let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
    url = FilesystemPath.canonicalURL(preview.path)
    guard url.path.hasPrefix(prefix),
          url.path.dropFirst(prefix.count) == artifact.relativePath else {
      throw RunEvidenceUnavailable.missingArtifact
    }
    source = String(url.path.dropFirst(prefix.count))

    guard let provenance = provenance ?? Self.provenance(for: job), provenance.status == .succeeded,
          provenance.jobID == job.id, provenance.tool.capabilityID == job.capabilityID else {
      throw RunEvidenceUnavailable.missingProvenance
    }
    let candidates: [JobRunProvenance.Output]
    if provenance.outputs.contains(where: { $0.relativePathSHA256 != nil }) {
      guard let digest = RunProvenanceService.outputPathDigest(url, under: root) else {
        throw RunEvidenceUnavailable.missingProvenance
      }
      candidates = provenance.outputs.filter { $0.relativePathSHA256 == digest }
    } else {
      // Older provenance has no path binding. Require a manifest whose bytes were also retained.
      let hashes = Set(provenance.outputs.compactMap(\.fingerprint.sha256))
      guard let hash = inspection.inspect(artifact, in: job, trustedManifestHashes: hashes).recordedSHA256 else {
        throw RunEvidenceUnavailable.missingProvenance
      }
      candidates = provenance.outputs.filter { $0.fingerprint.sha256 == hash }
    }
    guard candidates.count == 1, let recorded = candidates.first else {
      throw RunEvidenceUnavailable.missingProvenance
    }
    output = recorded
  }

  static func provenance(for job: JobRecord) -> JobRunProvenance? {
    let inspection = ArtifactInspectionService()
    let root = FilesystemPath.canonicalURL(job.runDirectory)
    let name = JobRunProvenance.filename
    let record = Artifact(path: root.appendingPathComponent(name).path, relativePath: name, byteCount: 0)
    guard let recordURL = inspection.previewURL(for: record, in: job),
          let data = Self.readJSON(at: recordURL),
          let provenance = try? JSONDecoder.scientificWorkbench.decode(JobRunProvenance.self, from: data),
          provenance.schemaVersion == 1, provenance.jobID == job.id,
          provenance.tool.capabilityID == job.capabilityID else { return nil }
    return provenance
  }

  func matches(_ fingerprint: RunFileFingerprint) -> Bool {
    fingerprint.state == .recorded && output.fingerprint == fingerprint
  }

  static func readJSON(at url: URL) -> Data? {
    guard let captured = BoundedProcessOutput.read(at: url, maximumBytes: ScientificMeasurementSummary.maximumBytes),
          !captured.wasTruncated else { return nil }
    let data = Data(captured.text.utf8)
    return data.count == captured.totalBytes ? data : nil
  }
}

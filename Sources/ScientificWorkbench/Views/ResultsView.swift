import SwiftUI

struct ResultsView: View {
  @ObservedObject var store: WorkbenchStore
  @State private var pendingMixedFollowUpJob: JobRecord?
  @State private var isReplacingInputSelection = false
  @State private var comparisonSource: ArtifactComparisonSource?
  @State private var artifactPageIndex = 0

  private let inspectionService = ArtifactInspectionService()

  var body: some View {
    HSplitView {
      VStack(alignment: .leading, spacing: 12) {
        Text("Artifacts")
          .font(.title2)
          .fontWeight(.semibold)
          .padding(.horizontal)
          .padding(.top)

        if let job = store.selectedJob {
          Text(store.redactedPreviewText(job.runDirectory))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal)

          JobEvidenceStagesView(job: job, compact: true)
            .padding(.horizontal)

          JobIdentityView(store: store, job: job)
            .padding(.horizontal)

          if let folder = store.mixedDataFollowUpFolder(for: job) {
            let folderAvailable = store.canPrepareMixedDataFollowUp(for: job)
            VStack(alignment: .leading, spacing: 6) {
              Button("Inspect folder data") {
                if !store.inputPaths.isEmpty && store.inputPaths.map(FilesystemPath.canonicalURL) != [folder] {
                  pendingMixedFollowUpJob = job
                  isReplacingInputSelection = true
                } else {
                  store.prepareMixedDataFollowUp(for: job)
                }
              }
              .accessibilityIdentifier("results.mixed-data-follow-up")
              .disabled(store.hasActiveJob || !folderAvailable)
              Text(folderAvailable
                ? "Prepares a separate table and data inventory with the same folder. Review it before running."
                : "Reconnect or restore the original input folder to prepare a follow-up.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
          }

          let relatedJobs = store.relatedFirstRunJobs(to: job)
          if !relatedJobs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
              Text("Related runs for this input")
                .font(.caption)
                .fontWeight(.semibold)
              ForEach(relatedJobs.prefix(3)) { related in
                Button("\(related.capabilityLabel) · \(related.status.title)") {
                  store.selectedJobID = related.id
                }
                .accessibilityIdentifier("results.related-job.\(related.id.uuidString)")
              }
            }
            .padding(.horizontal)
          }

          if let artifact = selectedArtifact {
            Button {
              comparisonSource = ArtifactComparisonSource(job: job, artifact: artifact)
            } label: {
              Label("Compare two artifacts", systemImage: "square.split.2x1")
            }
            .disabled(!store.jobs.contains { candidate in
              candidate.artifacts.contains { $0.id != artifact.id }
            })
            .accessibilityIdentifier("results.compare-artifacts")
            .padding(.horizontal)
          }

          if job.artifacts.isEmpty {
            ContentUnavailableView {
              Label("No Recorded Artifacts", systemImage: "doc.questionmark")
            } description: {
              Text("Inspect the job status and logs, or refresh its run bundle after the process stops.")
            }
          } else {
            artifactList(for: job)
          }
        } else if store.isRestoringJobHistory {
          ProgressView("Restoring job history")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ContentUnavailableView {
            Label("No Results Yet", systemImage: "doc.richtext")
          } description: {
            Text("Complete a workflow or capability run to inspect its preserved artifacts.")
          } actions: {
            Button("Open Chat") {
              store.selectedSection = .agent
            }
            .accessibilityIdentifier("results.empty.open-chat")
          }
        }
      }
      .frame(minWidth: 320, idealWidth: 360, maxWidth: 420)

      Group {
        if let job = store.selectedJob {
          if let artifact = selectedArtifact {
            ArtifactPreview(store: store, job: job, artifact: artifact)
          } else {
            JobCaptureDetail(store: store, job: job) { detailed in
              ResultsSummaryView(store: store, job: detailed)
            }
          }
        } else if store.isRestoringJobHistory {
          Text("Saved results will appear after job history is restored.")
            .foregroundStyle(.secondary)
        } else {
          ContentUnavailableView {
            Label("Run a Capability", systemImage: "play")
          } description: {
            Text("Results remain linked to their job, run folder, logs, and provenance metadata.")
          } actions: {
            Button("Browse Capabilities") {
              store.selectedSection = .capabilities
            }
            .accessibilityIdentifier("results.empty.open-capabilities")
          }
        }
      }
      .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
    }
    .navigationTitle("Results")
    .onAppear {
      selectPreferredArtifact()
    }
    .onChange(of: store.selectedJobID) {
      comparisonSource = nil
      selectPreferredArtifact()
    }
    .onChange(of: store.jobsRevision) {
      selectPreferredArtifact()
    }
    .sheet(item: $comparisonSource) { source in
      ArtifactComparisonSheet(store: store, source: source)
    }
    .confirmationDialog(
      "Replace the current input selection?",
      isPresented: $isReplacingInputSelection
    ) {
      Button("Use This Job's Folder") {
        if let pendingMixedFollowUpJob {
          store.prepareMixedDataFollowUp(for: pendingMixedFollowUpJob)
        }
        pendingMixedFollowUpJob = nil
      }
      Button("Cancel", role: .cancel) {
        pendingMixedFollowUpJob = nil
      }
    } message: {
      Text("The current session selection will change to this job's folder. No input file will be changed or deleted.")
    }
  }

  private var selectedArtifact: Artifact? {
    guard
      let job = store.selectedJob,
      let selectedArtifactID = store.selectedResultArtifactID(for: job)
    else {
      return nil
    }
    return job.artifacts.first { $0.id == selectedArtifactID }
  }

  private func artifactSelection(for job: JobRecord, page: HistoryPage) -> Binding<UUID?> {
    let visible = job.artifacts[page.range]
    return Binding(
      get: {
        let selected = store.selectedResultArtifactID(for: job)
        return visible.contains { $0.id == selected } ? selected : nil
      },
      set: { artifactID in
        guard store.selectedJob?.id == job.id, artifactPageIndex == page.index else { return }
        let selected = store.selectedResultArtifactID(for: job)
        if artifactID != nil || visible.contains(where: { $0.id == selected }) {
          store.selectResultArtifact(artifactID, for: job)
        }
      }
    )
  }

  private func artifactList(for job: JobRecord) -> some View {
    let page = HistoryPage(total: job.artifacts.count, index: artifactPageIndex)
    return VStack(alignment: .leading, spacing: 6) {
      HistoryPageControls(page: page, identifier: "results.page", index: $artifactPageIndex)
        .padding(.horizontal)
      List(selection: artifactSelection(for: job, page: page)) {
        ForEach(job.artifacts[page.range]) { artifact in
          HStack {
            Image(systemName: icon(for: artifact))
              .foregroundStyle(.secondary)
              .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
              Text(store.redactedPreviewText(artifact.label ?? artifact.relativePath))
                .lineLimit(1)
                .truncationMode(.middle)
              Text(artifactDetail(for: artifact))
                .font(.caption)
                .foregroundStyle(.secondary)
              Text(inspectionService.role(for: artifact).rawValue)
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
          }
          .tag(Optional(artifact.id))
        }
      }
      .id(page.index)
    }
  }

  private func icon(for artifact: Artifact) -> String {
    switch artifact.artifactType {
    case "preview_png", "app_preview": return "photo"
    case "edited_document": return "doc.badge.checkmark"
    case "manifest_json", "summary_json", "metadata_json": return "curlybraces"
    case "table_csv", "table_ecsv": return "tablecells"
    case "report_md", "log_txt": return "doc.text"
    case "handoff_bundle": return "shippingbox"
    case "fits_product", "fits_visual": return "waveform.path.ecg.rectangle"
    default: break
    }
    switch artifact.url.pathExtension.lowercased() {
    case "png", "jpg", "jpeg", "tif", "tiff": return "photo"
    case "pdf": return "doc.richtext"
    case "json": return "curlybraces"
    case "csv", "tsv", "ecsv": return "tablecells"
    case "md", "txt", "log": return "doc.text"
    default: return "doc"
    }
  }

  private func artifactDetail(for artifact: Artifact) -> String {
    let size = ByteCountFormatter.string(fromByteCount: artifact.byteCount, countStyle: .file)
    guard let artifactType = artifact.artifactType, !artifactType.isEmpty else {
      return size
    }
    return "\(artifactType) - \(size)"
  }

  private func selectPreferredArtifact() {
    guard let job = store.selectedJob else {
      artifactPageIndex = 0
      return
    }
    store.selectPreferredResultArtifact(for: job)
    let selected = store.selectedResultArtifactID(for: job)
    artifactPageIndex = HistoryPage.containing(
      job.artifacts.firstIndex { $0.id == selected }, total: job.artifacts.count
    )
  }
}

struct ResultsSummaryView: View {
  @ObservedObject var store: WorkbenchStore
  let job: JobRecord

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text(job.capabilityLabel)
            .font(.title2)
            .fontWeight(.semibold)
          Spacer()
          StatusBadge(status: job.displaySeverity)
        }
        Text(job.artifacts.isEmpty
          ? "No artifact is recorded for this job. Inspect its logs and recovery advice; a running job may still have partial files in its separate run folder."
          : "Select an artifact to preview it, or reveal the run folder for the full bundle.")
          .foregroundStyle(.secondary)

        if let shortSummary = job.shortSummary {
          Text(shortSummary)
            .font(.headline)
            .textSelection(.enabled)
        }

        HStack {
          if job.artifacts.isEmpty {
            Button("Open Job") { store.selectedSection = .jobs }
          }
          Button {
            store.revealRunDirectory(job)
          } label: {
            Label("Reveal Run Folder", systemImage: "folder")
          }
          Button {
            Task { await store.refreshRunBundle(for: job) }
          } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
          }
          .disabled(store.isSavingJobHistory || store.isRefreshingRunBundle)
          Button {
            store.exportJobSupportBundle(job)
          } label: {
            Label("Support Bundle", systemImage: "lifepreserver")
          }
        }

        JobFindingsView(
          warnings: job.warnings,
          errors: job.structuredErrors,
          nextActions: job.nextActions
        )
        LogBlock(store: store, job: job, stream: .stdout)
        LogBlock(store: store, job: job, stream: .stderr)
      }
      .padding(24)
    }
  }
}

struct ArtifactPreview: View {
  private struct RequestID: Hashable {
    let job: UUID
    let runDirectory: String
    let artifact: Artifact
    let showTableText: Bool
  }

  @ObservedObject var store: WorkbenchStore
  let job: JobRecord
  let artifact: Artifact
  var allowsMeasurementSynthesis = true
  @State private var loadedPreview: (id: RequestID, snapshot: ArtifactPreviewSnapshot)?
  @State private var showTableText = false
  @State private var showFITSJSON = false
  @State private var showMeasurementJSON = false
  @State private var showMeasurementSynthesis = false
  private var isTable: Bool { TablePreviewService.supports(artifact) }
  private var requestID: RequestID {
    RequestID(job: job.id, runDirectory: job.runDirectory, artifact: artifact,
              showTableText: isTable && showTableText)
  }

  var body: some View {
    let snapshot = loadedPreview?.id == requestID ? loadedPreview?.snapshot : nil
    let inspection = snapshot?.inspection
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(store.redactedPreviewText(artifact.relativePath))
            .font(.title2)
            .fontWeight(.semibold)
            .lineLimit(1)
            .truncationMode(.middle)
          Text(store.redactedPreviewText(artifact.path))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
        Spacer()
        if allowsMeasurementSynthesis, ScientificMeasurementSummary.supports(job.capabilityID),
           RunMeasurementEvidenceService.isSummary(artifact) {
          Button("Summarize evidence") { showMeasurementSynthesis = true }
            .accessibilityIdentifier("results.measurements.synthesize")
        }
        if ScientificMeasurementSummary.supports(job.capabilityID),
           let summary = job.artifacts.first(where: { $0.relativePath == "summary.json" }),
           summary.id != artifact.id {
          Button("Open run summary") {
            store.selectResultArtifact(summary.id, for: job)
          }
          .accessibilityIdentifier("results.measurements.open-summary")
        }
        Button {
          Task { await store.revealArtifact(artifact) }
        } label: {
          Label("Reveal", systemImage: "folder")
        }
        .accessibilityLabel("Reveal artifact \(store.redactedPreviewText(artifact.relativePath))")
        .accessibilityHint("Shows the selected artifact in Finder.")
        .disabled(inspection?.canPreview != true)
      }

      if let inspection {
        ArtifactMetadataView(store: store, job: job, artifact: artifact, inspection: inspection)
      }
      if isTable {
        Toggle("Text sample", isOn: $showTableText)
          .controlSize(.small)
          .accessibilityIdentifier("results.table.text-sample")
      }
      if isTable && !showTableText {
        TableArtifactPreview(store: store, job: job, artifact: artifact,
                             allowsSynthesis: allowsMeasurementSynthesis)
          .id(requestID)
      } else if let fits = snapshot?.fitsInspection {
        Toggle("Raw JSON", isOn: $showFITSJSON)
          .controlSize(.small)
          .accessibilityIdentifier("results.fits.raw-json")
        if showFITSJSON {
          preview(snapshot)
        } else {
          let capability = store.fitsFollowUpCapability(for: job)
          let source = capability == nil ? nil : fits.attachedSource(in: job)
          FITSInspectionView(
            summary: fits, redact: store.redactedPreviewText,
            canLookup: source != nil && capability?.supportsFITSPixelLookup == true,
            canCrop: source != nil && capability?.supportsBoundedFITSPreview == true,
            busy: store.hasActiveOperation
          ) { hdu, action in
            Task { await runFITSFollowUp(fits, hdu: hdu, action: action) }
          }
          .id(requestID)
        }
      } else if let measurements = snapshot?.measurementSummary {
        Toggle("Raw JSON", isOn: $showMeasurementJSON)
          .controlSize(.small)
          .accessibilityIdentifier("results.measurements.raw-json")
        if showMeasurementJSON {
          preview(snapshot)
        } else {
          ScientificMeasurementSummaryView(summary: measurements, redact: store.redactedPreviewText)
        }
      } else {
        preview(snapshot)
      }
    }
    .padding(24)
    .sheet(isPresented: $showMeasurementSynthesis) {
      MeasurementSynthesisSheet(store: store, jobID: job.id, artifact: artifact)
    }
    .task(id: requestID) {
      guard !Task.isCancelled else { return }
      let id = requestID
      loadedPreview = nil
      showFITSJSON = false
      showMeasurementJSON = false
      showMeasurementSynthesis = false
      guard var result = await ArtifactPreviewLoader.shared.load(
        artifact, in: job, includePreview: !isTable || id.showTableText, redact: store.previewRedactor()
      ), !Task.isCancelled else { return }
      if let text = result.payload?.text {
        result.payload?.text = store.redactedPreviewText(text)
      }
      loadedPreview = (id, result)
    }
  }

  @ViewBuilder
  private func preview(_ snapshot: ArtifactPreviewSnapshot?) -> some View {
    if let snapshot, let payload = snapshot.payload {
      VStack(alignment: .leading, spacing: 10) {
        Text(payload.title)
          .font(.headline)

        if let image = displayImage(payload.image) {
          Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let text = payload.text {
          ScrollView {
            Text(text)
              .font(.system(.caption, design: .monospaced))
              .textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(12)
          }
        } else {
          ContentUnavailableView("Preview unavailable", systemImage: "doc")
        }

        if let note = payload.note {
          Text(note)
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        if artifact.artifactType == "preview_png",
           job.capabilityID == "inspect_fits" {
          switch snapshot.fitsPreviewCoordinates {
          case "wcs":
            Text("Rendered with WCS axes. See the FITS summary for the coordinate frame and units.").font(.caption)
          case "pixel":
            Text("Rendered in image pixel coordinates.").font(.caption)
          default:
            Text("The run did not record the coordinate mode of this preview.").font(.caption)
          }
          Text("Display-scaled quicklook only. Check summary.json for WCS and units when present; this image does not establish astrometric calibration.")
            .font(.caption)
            .foregroundStyle(.secondary)
          if let summary = job.artifacts.first(where: { $0.relativePath == "summary.json" }) {
            Button("Inspect FITS summary") {
              store.selectResultArtifact(summary.id, for: job)
            }
            .accessibilityIdentifier("results.fits.open-summary")
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    } else {
      ProgressView("Loading preview...")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func displayImage(_ preview: ArtifactPreviewImage?) -> NSImage? {
    switch preview {
    case .raster(let image), .pdfThumbnail(let image): NSImage(cgImage: image, size: .zero)
    case nil: nil
    }
  }

  private func runFITSFollowUp(_ fits: FITSInspectionSummary, hdu: Int, action: FITSInspectionAction) async {
    let outcome = await store.runFITSFollowUp(from: job, summary: fits, hdu: hdu, action: action)
    guard action.isPixelLookup, let outcome, store.selectedJobID == outcome.id,
          let summary = outcome.artifacts.first(where: { $0.relativePath == "summary.json" }) else { return }
    store.selectResultArtifact(summary.id, for: outcome)
  }
}

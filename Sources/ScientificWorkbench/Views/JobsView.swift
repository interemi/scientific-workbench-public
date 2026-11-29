import SwiftUI

struct JobsView: View {
  private struct SearchRequest: Equatable {
    let revision: UInt64
    let filter: RecentJobFilter
  }

  @ObservedObject var store: WorkbenchStore
  @State private var searchIndex = RecentJobSearchIndex()
  @State private var searchResult: (request: SearchRequest, offsets: [Int])?
  @State private var pageIndex = 0
  @State private var showsPortableInspection = false
  @State private var showsReportRegeneration = false

  private var recentFilter: Binding<RecentJobFilter> { $store.recentJobFilter }

  var body: some View {
    let request = SearchRequest(revision: store.jobsRevision, filter: store.recentJobFilter)
    let offsets = searchResult?.request == request ? searchResult?.offsets : nil
    let searching = request.filter.isActive && offsets == nil
    let count = searching ? 0 : offsets?.count ?? store.jobs.count
    let page = HistoryPage(total: count, index: pageIndex)
    let visibleRows = page.range.map { store.jobs[offsets?[$0] ?? $0] }
    let selected = selectedJobOffset.flatMap { index in
      offsets?.contains(index) == false ? nil : store.jobs[index]
    }
    HStack(spacing: 0) {
      jobList(page: page, rows: visibleRows, searching: searching)
        .frame(width: 360)

      Divider()

      if store.isRestoringJobHistory {
        ProgressView("Restoring job history")
          .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
      } else if store.jobs.isEmpty {
        ContentUnavailableView {
          Label("No Jobs Yet", systemImage: "list.bullet.rectangle")
        } description: {
          Text("Plan a workflow in Chat or run a capability. Its logs, recovery advice, and artifacts will appear here.")
        } actions: {
          Button("Open Chat") { store.selectedSection = .agent }
            .accessibilityIdentifier("jobs.empty.open-chat")
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
      } else if searching {
        ProgressView("Searching job history…")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if count == 0 {
        ContentUnavailableView {
          Label("No Matching Jobs", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
          Text("Change the search, date, status, or artifact type. Your job history has not been changed.")
        } actions: {
          Button("Clear Search and Filters") { store.recentJobFilter = RecentJobFilter() }
            .accessibilityIdentifier("jobs.clear-search")
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
      } else if let job = selected {
        JobCaptureDetail(store: store, job: job) { detailed in
          JobDetailView(store: store, job: detailed)
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ContentUnavailableView {
          Label("Select a Matching Job", systemImage: "list.bullet.rectangle")
        } description: {
          Text("Choose a job from the filtered list to inspect its logs, recovery advice, and artifacts.")
        } actions: {
          Button("Clear Search and Filters") { store.recentJobFilter = RecentJobFilter() }
            .accessibilityIdentifier("jobs.clear-search")
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: request) {
      guard store.jobsRevision == request.revision, store.recentJobFilter == request.filter else { return }
      if !request.filter.isActive {
        searchResult = nil
        revealSelection(in: nil)
        return
      }
      let jobs = store.jobs
      do {
        if !request.filter.query.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        let matches = try await searchIndex.matchingOffsets(
          in: jobs, revision: request.revision, filter: request.filter
        )
        try Task.checkCancellation()
        guard store.jobsRevision == request.revision, store.recentJobFilter == request.filter else { return }
        searchResult = (request, matches)
        revealSelection(in: matches)
      } catch {
        return
      }
    }
    .onChange(of: store.selectedJobID) {
      revealSelection(in: offsets)
    }
    .sheet(isPresented: $showsPortableInspection) {
      PortableRunInspectionSheet(store: store)
    }
    .sheet(isPresented: $showsReportRegeneration) {
      TechnicalRunReportRegenerationSheet()
    }
  }

  private var selectedJobOffset: Int? {
    if let id = store.selectedJobID {
      return store.jobs.firstIndex { $0.id == id }
    }
    return store.jobs.indices.first
  }

  private func revealSelection(in offsets: [Int]?) {
    let selected = selectedJobOffset
    if let offsets {
      pageIndex = HistoryPage.containing(selected.flatMap { offsets.firstIndex(of: $0) }, total: offsets.count)
    } else {
      pageIndex = HistoryPage.containing(selected, total: store.jobs.count)
    }
  }

  private func jobList(page: HistoryPage, rows: [JobRecord], searching: Bool) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Jobs")
          .font(.title2)
          .fontWeight(.semibold)
        Text("Queue, logs, and status")
          .foregroundStyle(.secondary)
        Button("Inspect Portable ZIP", systemImage: "doc.zipper") { showsPortableInspection = true }
          .accessibilityIdentifier("jobs.inspect-portable")
        Button("Regenerate Report PDF…", systemImage: "doc.richtext") { showsReportRegeneration = true }
          .accessibilityIdentifier("jobs.regenerate-report")
      }
      .padding(.horizontal, 16)
      .padding(.top, 18)

      TextField("Search jobs, capabilities, dates, or artifacts", text: recentFilter.query)
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("jobs.search")

      HStack(spacing: 8) {
        Picker("Date", selection: recentFilter.window) {
          ForEach(RecentJobWindow.allCases, id: \.self) { window in
            Text(window.title).tag(window)
          }
        }
        .accessibilityIdentifier("jobs.filter.date")

        Picker("Status", selection: recentFilter.status) {
          Text("Any status").tag(Optional<JobStatus>.none)
          ForEach(JobStatus.allCases, id: \.self) { status in
            Text(status.title).tag(Optional(status))
          }
        }
        .accessibilityIdentifier("jobs.filter.status")
      }
      .padding(.horizontal, 16)

      Picker("Artifact type", selection: recentFilter.artifactType) {
        ForEach(RecentArtifactType.allCases, id: \.self) { artifactType in
          Text(artifactType.title).tag(artifactType)
        }
      }
      .padding(.horizontal, 16)
      .accessibilityIdentifier("jobs.filter.artifact")

      HStack {
        Text(store.isRestoringJobHistory ? "Restoring history…" :
          searching ? "Searching job history…" : "\(page.total) of \(store.jobs.count) jobs")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        if store.recentJobFilter.isActive {
          Button("Clear") { store.recentJobFilter = RecentJobFilter() }
            .font(.caption)
            .accessibilityIdentifier("jobs.clear-filters")
        }
      }
      .padding(.horizontal, 16)

      HStack(spacing: 8) {
        Button {
          store.reloadJobHistory()
        } label: {
          Label("Reload", systemImage: "arrow.clockwise")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel("Reload job history")
        .accessibilityIdentifier("jobs.reload-history")
        .help("Reload persisted job history from disk.")
        .disabled(store.isRestoringJobHistory || store.isSavingJobHistory || store.hasActiveJob)

        Button {
          store.revealJobHistory()
        } label: {
          Label("Reveal History", systemImage: "folder")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel("Reveal job history")
        .accessibilityIdentifier("jobs.reveal-history")
        .help("Reveal the persisted job history JSON.")

        Button(role: .destructive) {
          Task { await store.clearJobHistory() }
        } label: {
          Label("Clear History", systemImage: "trash")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel("Clear job history")
        .accessibilityHint("Removes the visible persisted history after all active jobs have finished.")
        .accessibilityIdentifier("jobs.clear-history")
        .help("Clear the visible and persisted job history.")
        .disabled(store.jobs.isEmpty || store.hasActiveJob || store.isRunningAgentWorkflow
          || store.isRestoringJobHistory || store.isSavingJobHistory)
      }
      .padding(.horizontal, 16)

      if let error = store.jobHistorySaveError {
        Label(error, systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(.primary)
          .padding(.horizontal, 16)
          .accessibilityIdentifier("jobs.history-save-error")
      }

      if let notice = store.unavailableJobHistoryNotice {
        Label(notice, systemImage: "externaldrive.badge.exclamationmark")
          .font(.caption)
          .textSelection(.enabled)
          .padding(.horizontal, 16)
      }

      if let notice = store.persistenceRecoveryNotice {
        VStack(alignment: .leading, spacing: 6) {
          Label("Persisted state recovered", systemImage: "externaldrive.badge.checkmark")
            .font(.caption)
            .fontWeight(.semibold)
          Text(notice)
            .font(.caption2)
            .textSelection(.enabled)
          if store.lastPersistenceRecoveryArchivePath != nil {
            Button("Reveal preserved original") {
              store.revealPersistenceRecoveryArchive()
            }
            .font(.caption)
          }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
      }

      if store.isRestoringJobHistory {
        Text("Saved jobs and their evidence are loading.")
          .foregroundStyle(.secondary)
          .padding(.horizontal, 16)
      } else if store.jobs.isEmpty {
        Text("No jobs have run yet. Open Chat or Capabilities to start a reproducible run.")
          .foregroundStyle(.secondary)
          .padding(.horizontal, 16)
      } else if searching {
        Spacer(minLength: 0)
      } else if rows.isEmpty {
        Text("No jobs match these filters. Clear them to see the preserved history.")
          .foregroundStyle(.secondary)
          .padding(.horizontal, 16)
      } else {
        HistoryPageControls(page: page, identifier: "jobs.page", index: $pageIndex)
        ScrollView {
          LazyVStack(spacing: 4) {
            ForEach(rows) { job in
              Button {
                store.selectedJobID = job.id
              } label: {
                VStack(alignment: .leading, spacing: 5) {
                  HStack {
                    Text(job.capabilityLabel)
                      .lineLimit(1)
                    Spacer()
                    StatusBadge(status: job.displaySeverity)
                  }
                  Text(DateFormatters.timestamp.string(from: job.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background {
                  if store.selectedJobID == job.id {
                    RoundedRectangle(cornerRadius: 8)
                      .fill(.tint.opacity(0.15))
                  }
                }
              }
              .buttonStyle(.plain)
              .accessibilityLabel("\(job.capabilityLabel), \(job.displaySeverity)")
              .accessibilityHint("Created \(DateFormatters.timestamp.string(from: job.createdAt)). Select to review logs and artifacts.")
              .accessibilityAddTraits(store.selectedJobID == job.id ? .isSelected : [])
              .accessibilityIdentifier("jobs.row.\(job.id.uuidString)")
            }
          }
          .padding(.horizontal, 8)
        }
        .id(page.index)
      }
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .background(.bar)
  }
}

struct JobDetailView: View {
  @ObservedObject var store: WorkbenchStore
  let job: JobRecord
  @State private var showsVerification = false
  @State private var showsPortableExport = false
  @State private var showsTechnicalReport = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text(job.capabilityLabel)
              .font(.title2)
              .fontWeight(.semibold)
            Text(job.capabilityID)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Spacer()
          StatusBadge(status: job.displaySeverity)
          if job.status != .queued && job.status != .running {
            Button { showsVerification = true } label: {
              Label("Verify Run", systemImage: "checkmark.shield")
            }
            .fixedSize(horizontal: true, vertical: false)
            .disabled(store.hasActiveOperation)
            .accessibilityIdentifier("jobs.verify-run")
          }
        }

        if job.status == .queued || job.status == .running {
          if store.isFinalizingJobEvidence {
            ProgressView("Saving run evidence…")
              .controlSize(.small)
          }
          if store.canCancelActiveRun {
            Button(role: .cancel) {
              store.cancelActiveRun()
            } label: {
              Label(store.isCancellationRequested ? "Cancelling..." : "Cancel Run", systemImage: "xmark.circle")
            }
            .disabled(store.isCancellationRequested)
            .accessibilityIdentifier("jobs.cancel-run")
          }
        }

        JobJourneyView(store: store, job: job)

        HStack(spacing: 10) {
          if job.status != .queued && job.status != .running {
            Button {
              Task { await store.retryJob(job) }
            } label: {
              Label("Retry Job", systemImage: "arrow.counterclockwise")
            }
            .disabled(store.hasActiveJob || store.isFinalizingJobEvidence)
          }

          if store.workflowRecoveryState?.stoppedJobID == job.id, store.canResumeAgentPlan {
            Button {
              Task { await store.resumeAgentPlanFromLastSuccess() }
            } label: {
              Label("Run Remaining", systemImage: "play.forward")
            }
            .disabled(store.hasActiveJob)
            .help("Resume the workflow after its last successful step.")
          }

          Button {
            Task { await store.refreshRunBundle(for: job) }
          } label: {
            Label("Refresh Bundle", systemImage: "arrow.clockwise")
          }
          .disabled(store.isSavingJobHistory || store.isRefreshingRunBundle)
          .help("Re-read summary, manifest, logs, next steps, and artifacts from the run folder.")

          Button {
            store.exportJobSupportBundle(job)
          } label: {
            Label("Support Bundle", systemImage: "lifepreserver")
          }
          .help("Export a redacted diagnostic bundle for this job.")

          if job.status == .succeeded {
            Button("Portable ZIP", systemImage: "doc.zipper") { showsPortableExport = true }
              .help("Choose which evidence to include in a portable run package.")
              .accessibilityIdentifier("jobs.export-portable")
          }
        }

        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
          GridRow {
            MetadataPill(label: "Exit Code", value: job.exitCode.map(String.init) ?? "-")
            MetadataPill(label: "Duration", value: job.durationText)
          }
          GridRow {
            MetadataPill(label: "Parsed Tool", value: job.parsedTool ?? "-")
            MetadataPill(label: "Parsed Status", value: job.parsedStatus ?? "-")
          }
          GridRow {
            MetadataPill(label: "Inputs", value: "\(job.requestInputPaths.count)")
            MetadataPill(label: "Retry Of", value: job.retryOfJobID?.uuidString.prefix(8).description ?? "-")
          }
          GridRow {
            MetadataPill(label: "Contract", value: job.contractVersion ?? "-")
            MetadataPill(label: "Original Modified", value: job.originalModified ?? "unknown")
          }
        }

        JobEvidenceStagesView(job: job)

        if job.status == .succeeded {
          Button("Technical Report", systemImage: "doc.text") { showsTechnicalReport = true }
            .accessibilityIdentifier("jobs.technical-report")
        }

        if let shortSummary = job.shortSummary {
          Text(shortSummary)
            .font(.headline)
            .textSelection(.enabled)
        }

        if let message = job.message {
          let bytes = message.utf8.prefix(2_048)
          let summary = String(decoding: bytes, as: UTF8.self)
          Text(bytes.endIndex == message.utf8.endIndex ? summary : summary + "…")
            .foregroundStyle(.primary)
            .textSelection(.enabled)
        }

        if let issue = job.recoveryIssue {
          JobRecoveryIssueView(store: store, job: job, issue: issue)
            .id(job.id)
        } else {
          RecoveryAdviceView(advice: job.recoveryAdvice)
        }
        JobFindingsView(
          warnings: job.warnings,
          errors: job.structuredErrors,
          nextActions: job.nextActions
        )

        VStack(alignment: .leading, spacing: 8) {
          Text("Command")
            .font(.headline)
          Text(job.command.isEmpty ? "Command was not built." : job.command)
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        }

        LogBlock(store: store, job: job, stream: .stdout)
        LogBlock(store: store, job: job, stream: .stderr)

      }
      .padding(24)
    }
    .sheet(isPresented: $showsVerification) {
      RunVerificationSheet(store: store, job: job)
        .id(job.id)
    }
    .sheet(isPresented: $showsPortableExport) {
      PortableRunExportSheet(store: store, job: job)
    }
    .sheet(isPresented: $showsTechnicalReport) {
      TechnicalRunReportSheet(store: store, job: job)
    }
  }
}

private struct JobRecoveryIssueView: View {
  @ObservedObject var store: WorkbenchStore
  let job: JobRecord
  let issue: JobRecoveryIssue
  @State private var isRechecking = false
  @State private var recheckResult: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(issue.title(for: job), systemImage: "cross.case")
        .font(.headline)
      Text(issue.guidance(for: job))
        .font(.callout)
        .textSelection(.enabled)

      HStack(spacing: 10) {
        Button(issue.actionLabel(for: job)) {
          if issue.opensCapability(for: job) {
            store.openOptionalCapability(job.capabilityID)
          } else {
            store.settingsRecoverySection = issue.settingsSection(for: job)
            store.selectedSection = .settings
          }
        }
        .accessibilityIdentifier("jobs.recovery.action")

        if issue.offersFilesystemRecheck {
          Button("Recheck Current Files") {
            isRechecking = true
            recheckResult = nil
            let outputRootPath = store.outputRootPath
            Task {
              let result = await Task.detached(priority: .userInitiated) {
                JobRecoveryFilesystemProbe().inspect(
                  issue: issue,
                  job: job,
                  outputRootPath: outputRootPath
                )
              }.value
              recheckResult = store.outputRootPath == outputRootPath
                ? result
                : "The output root changed during this check. Recheck Current Files again."
              isRechecking = false
            }
          }
          .disabled(isRechecking)
          .accessibilityIdentifier("jobs.recovery.recheck-files")
        } else if issue == .pythonEnvironment {
          Button("Recheck Python") {
            isRechecking = true
            recheckResult = nil
            Task {
              await store.refreshEnvironment()
              recheckResult = JobRecoveryEnvironmentCheck.summary(diagnosis: store.environmentDiagnosis)
              isRechecking = false
            }
          }
          .disabled(isRechecking || store.isCheckingEnvironment)
          .accessibilityIdentifier("jobs.recovery.recheck-python")
        } else if issue == .optionalBackend,
                  job.capabilityID == "stilts_workbench" || job.capabilityID == "apt_workbench" {
          Button("Recheck Backends") {
            isRechecking = true
            recheckResult = nil
            Task {
              await store.refreshOptionalAstronomyBackends()
              let status = store.optionalAstronomyBackendStatus
              recheckResult = job.capabilityID == "apt_workbench"
                ? "Current APT check: \(status.aptOverallStatus). \(status.aptSummary)"
                : "Current STILTS check: \(status.overallStatus). \(status.summary)"
              isRechecking = false
            }
          }
          .disabled(isRechecking || store.isCheckingOptionalAstronomyBackends)
          .accessibilityIdentifier("jobs.recovery.recheck-backends")
        } else if issue == .optionalBackend {
          Button("Recheck Named Dependencies") {
            isRechecking = true
            recheckResult = nil
            Task {
              await store.refreshEnvironment()
              recheckResult = JobRecoveryEnvironmentCheck.summary(
                diagnosis: store.environmentDiagnosis, job: job
              )
              isRechecking = false
            }
          }
          .disabled(isRechecking || store.isCheckingEnvironment)
          .accessibilityIdentifier("jobs.recovery.recheck-dependencies")
        } else if issue.offersLocalAIRecheck(for: job) {
          Button("Recheck Local AI") {
            isRechecking = true
            recheckResult = nil
            Task {
              await store.refreshOllamaSetup()
              let status = store.ollamaSetupStatus
              recheckResult = status.checkedAt == nil
                ? "Current Local AI check was interrupted. Open Settings and check the selected model again."
                : "Current Local AI setup for \(status.targetModel): \(status.message)"
              isRechecking = false
            }
          }
          .disabled(isRechecking || store.isCheckingOllamaSetup)
          .accessibilityIdentifier("jobs.recovery.recheck-local-ai")
        } else if issue == .network {
          Button("Recheck Network Path") {
            isRechecking = true
            recheckResult = nil
            Task {
              recheckResult = await JobRecoveryNetworkProbe().inspect().summary
              isRechecking = false
            }
          }
          .disabled(isRechecking)
          .accessibilityIdentifier("jobs.recovery.recheck-network")
        }
      }

      if isRechecking {
        ProgressView("Checking current setup")
          .controlSize(.small)
      } else if let recheckResult {
        Text(recheckResult)
          .font(.caption)
          .textSelection(.enabled)
        Text("This check does not rerun or change the original job.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
  }
}

struct RecoveryAdviceView: View {
  let advice: [String]

  var body: some View {
    if !advice.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text("Recovery")
          .font(.headline)
        VStack(alignment: .leading, spacing: 6) {
          ForEach(advice, id: \.self) { line in
            Label(line, systemImage: "lightbulb")
              .font(.caption)
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
      }
    }
  }
}

struct JobFindingsView: View {
  let warnings: [String]
  let errors: [JobStructuredError]
  let nextActions: [JobNextAction]

  var body: some View {
    if !warnings.isEmpty || !errors.isEmpty || !nextActions.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        if !warnings.isEmpty {
          findingSection(
            title: "Warnings",
            systemImage: "exclamationmark.triangle",
            lines: warnings
          )
        }
        if !errors.isEmpty {
          findingSection(
            title: "Errors",
            systemImage: "xmark.octagon",
            lines: errors.map { error in
              [error.kind, error.message, error.recoveryHint].compactMap(\.self).joined(separator: ": ")
            }
          )
        }
        if !nextActions.isEmpty {
          findingSection(
            title: "Next Actions",
            systemImage: "arrow.right.circle",
            lines: nextActions.map(\.label)
          )
        }
      }
    }
  }

  private func findingSection(title: String, systemImage: String, lines: [String]) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(title)
        .font(.headline)
      ForEach(lines, id: \.self) { line in
        Label(line, systemImage: systemImage)
          .font(.caption)
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
    }
  }
}

struct LogBlock: View {
  let store: WorkbenchStore
  let job: JobRecord
  let stream: RunLogStream

  var body: some View {
    let excerpt = RunLogExcerpt(stream.output(in: job))
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(stream.rawValue)
          .font(.headline)
        Spacer()
        if let artifact = job.artifacts.first(where: { $0.relativePath == stream.fileName }) {
          Menu("Log File", systemImage: "doc.text") {
            Button("Open in TextEdit") { Task { await store.openRunLog(artifact, stream: stream) } }
            Button("Reveal in Finder") { Task { await store.revealArtifact(artifact) } }
          }
          .accessibilityLabel("\(stream.rawValue) log file")
          .accessibilityIdentifier("run.log.file.\(stream.rawValue)")
        }
      }
      if excerpt.isTruncated {
        Text("Showing recent output. Open the retained log file to search or copy more text.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("run.log.excerpt.\(stream.rawValue)")
      }
      ScrollView {
        Text(excerpt.text.isEmpty ? "-" : excerpt.text)
          .font(.system(.caption, design: .monospaced))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(10)
      }
      .frame(minHeight: 120, maxHeight: 220)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
  }
}

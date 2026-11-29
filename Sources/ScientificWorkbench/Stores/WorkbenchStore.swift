import Foundation
import AppKit
import Darwin
import OSLog
import UniformTypeIdentifiers

private let environmentCheckLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "com.emilio.scientific-workbench",
  category: "EnvironmentChecks"
)

private actor InterruptedProcessOutputCapture {
  private var output: InterruptedProcessOutput?

  func record(_ output: InterruptedProcessOutput) {
    self.output = output
  }

  func snapshot() -> InterruptedProcessOutput? {
    output
  }
}

@MainActor
final class WorkbenchStore: ObservableObject {
  typealias JobHistoryRewrite = @Sendable (JobHistoryLoadResult, Data, URL) throws -> URL

  @Published var selectedSection: AppSection? = .agent
  @Published var settingsRecoverySection: SettingsRecoverySection?
  @Published var capabilities: [CapabilityEntry] = [] {
    didSet {
      capabilitySearchRevision &+= 1
      capabilitySearchIndex = CapabilitySearchIndex(entries: capabilities.userFacing)
      maintenanceSearchIndex = CapabilitySearchIndex(entries: capabilities.maintainerOnly, maintenance: true)
    }
  }
  private(set) var capabilitySearchRevision: UInt64 = 0
  private(set) var capabilitySearchIndex = CapabilitySearchIndex(entries: [])
  private(set) var maintenanceSearchIndex = CapabilitySearchIndex(entries: [], maintenance: true)
  @Published var selectedCapabilityID: String?
  @Published var selectedMaintenanceCapabilityID: String?
  @Published var capabilityCatalogMode: CapabilityCatalogMode = .normal
  @Published var capabilityDiscoveryFilters = CapabilityDiscoveryFilters()
  @Published var maintenanceSearchText = ""
  @Published private(set) var capabilityArgumentDrafts: [String: String] = [:]
  @Published private var selectedResultArtifactPaths: [UUID: String] = [:]
  @Published private(set) var previousWorkflowDraft: WorkflowDraftBackup?
  @Published private(set) var workflowExecutionIdentity: WorkflowExecutionIdentity?
  @Published var workflowNavigationNotice: String?
  @Published private(set) var workflowPlanRevealRequest: UUID?
  @Published var jobs: [JobRecord] = [] {
    didSet { jobsRevision &+= 1 }
  }
  private(set) var jobsRevision: UInt64 = 0
  private(set) var historyCaptureRevision: UInt64 = 0
  private var deferredJobCaptureIDs: Set<JobRecord.ID> = []
  @Published private(set) var isRestoringJobHistory = false
  @Published private(set) var isSavingJobHistory = false
  @Published private(set) var isFinalizingJobEvidence = false
  @Published private(set) var isRefreshingRunBundle = false
  @Published private(set) var jobHistorySaveError: String?
  @Published var recentJobFilter = RecentJobFilter()
  @Published var selectedJobID: UUID?
  @Published var inputPaths: [String] = [] {
    didSet {
      if oldValue != inputPaths {
        invalidateOutputRootRiskApprovalIfContextChanged()
      }
    }
  }
  @Published var preparedFirstRunExample: PreparedFirstRunExample?
  @Published var firstRunExampleError: String?
  @Published var searchText = ""
  @Published var skillRootPath: String {
    didSet {
      if skillRootPath != oldValue { invalidateEnvironmentCheck() }
    }
  }
  @Published var outputRootPath: String {
    didSet {
      if oldValue != outputRootPath {
        outputRootRiskApproved = false
        jobHistorySaveError = nil
      }
    }
  }
  @Published var outputRootRiskApproved = false {
    didSet {
      if outputRootRiskApproved {
        outputRootRiskApprovalFingerprint = currentOutputRootRiskApprovalFingerprint(
          inputPaths: inputPaths
        )
      } else {
        outputRootRiskApprovalFingerprint = nil
      }
    }
  }
  @Published var pythonExecutable: String {
    didSet {
      if pythonExecutable != oldValue { invalidateEnvironmentCheck() }
    }
  }
  @Published var externalProcessTimeoutMinutes: Int
  @Published var registryError: String?
  @Published var registryNotice: String?
  @Published var persistenceRecoveryNotice: String?
  @Published private(set) var unavailableJobHistoryNotice: String?
  @Published var lastPersistenceRecoveryArchivePath: String?
  @Published var environmentStatus: EnvironmentStatus
  @Published var environmentDiagnosis: EnvironmentDiagnosis = .unknown
  @Published private(set) var environmentCheckState: EnvironmentCheckState = .notChecked
  @Published var agentPrompt = ""
  @Published var agentPlan: AgentPlan?
  @Published var agentPlanStepExecutions: [AgentPlanStep.ID: AgentPlanStepExecution] = [:]
  @Published var agentStatusMessage = "Write a prompt, add optional inputs, then ask the agent to plan a workflow."
  @Published var agentChatMessages: [AgentChatMessage] = [
    AgentChatMessage(
      role: .assistant,
      text: "Tell me what you want to do, attach files or folders if useful, and I will decide whether to answer, plan a workflow, or suggest Codex for explicit coding-agent work. Outputs stay away from your originals unless you explicitly choose otherwise."
    )
  ]
  @Published var agentAutoRun = false
  @Published var agentMode: AgentRunMode = .auto
  @Published private(set) var isSubmittingAgentPrompt = false
  @Published var isPlanningAgentWorkflow = false
  @Published var isRunningAgentWorkflow = false
  @Published var isCancellationRequested = false
  @Published var lastWorkflowSummaryPath: String?
  @Published var lastExportedPlanPath: String?
  @Published var ollamaSetupStatus: OllamaSetupStatus
  @Published var isCheckingOllamaSetup = false
  @Published var isPullingOllamaModel = false
  @Published var isRunningCodexBridge = false
  @Published var aiProvider: AIProvider
  @Published var ollamaModel: String
  @Published var ollamaBaseURL: String
  @Published var openAIAPIKey: String
  @Published var openAIModel: String
  @Published var grokAPIKey: String
  @Published var grokModel: String
  @Published var geminiAPIKey: String
  @Published var geminiModel: String
  @Published var credentialSaveMessage: String? = nil
  @Published var credentialSaveFailed = false
  @Published var cloudAttachmentContextMode: CloudAttachmentContextMode
  @Published var pendingCloudConsentRequest: CloudConsentRequest?
  @Published var aiConnectionStatuses: [AIProvider: AIConnectionStatus] = Dictionary(
    uniqueKeysWithValues: AIProvider.allCases.map { ($0, .unknown) }
  )
  @Published var codexExecutablePath: String
  @Published var codexSandboxMode: String
  @Published var stiltsCommand: String
  @Published var stiltsJar: String
  @Published var topcatCommand: String
  @Published var topcatJar: String
  @Published var aptCommand: String
  @Published var aptPreferences: String
  @Published var optionalAstronomyBackendStatus: OptionalAstronomyBackendStatus = .unknown
  @Published var isCheckingOptionalAstronomyBackends = false
  @Published var radialVelocityReview: RadialVelocityTableReview?
  @Published var radialVelocityReviewError: String?
  @Published var isReviewingRadialVelocityInput = false
  @Published var radialVelocityTimeColumn: Int? {
    didSet {
      guard oldValue != radialVelocityTimeColumn else { return }
      let column = radialVelocityReview?.column(at: radialVelocityTimeColumn)
      radialVelocityTimeSystem = column?.declaredTimeSystem
      radialVelocityTimeScale = column?.declaredTimeScale
    }
  }
  @Published var radialVelocityValueColumn: Int? {
    didSet {
      guard oldValue != radialVelocityValueColumn else { return }
      radialVelocityUnit = radialVelocityReview?.column(at: radialVelocityValueColumn)?.declaredVelocityUnit
    }
  }
  @Published var radialVelocityUncertaintyColumn: Int? {
    didSet {
      guard oldValue != radialVelocityUncertaintyColumn else { return }
      radialVelocityUncertaintyUnit = radialVelocityReview?.column(at: radialVelocityUncertaintyColumn)?.declaredVelocityUnit
    }
  }
  @Published var radialVelocityTimeSystem: RadialVelocityTimeSystem?
  @Published var radialVelocityTimeScale: RadialVelocityTimeScale?
  @Published var radialVelocityUnit: RadialVelocityUnit?
  @Published var radialVelocityUncertaintyUnit: RadialVelocityUnit?
  @Published var photometricCalibrationReview: PhotometricCalibrationReview?
  @Published var photometricCalibrationError: String?
  @Published var isReviewingPhotometricCalibration = false
  @Published var photometricInstrumentalColumn: Int? {
    didSet { if oldValue != photometricInstrumentalColumn { photometricInputUnitsConfirmed = false } }
  }
  @Published var photometricCatalogColumn: Int? {
    didSet {
      guard oldValue != photometricCatalogColumn else { return }
      photometricInputUnitsConfirmed = false
      photometricMagnitudeSystem = photometricCalibrationReview?.column(at: photometricCatalogColumn)?.declaredMagnitudeSystem
      photometricCustomMagnitudeSystem = ""
    }
  }
  @Published var photometricAirmassColumn: Int? {
    didSet { if oldValue != photometricAirmassColumn { photometricInputUnitsConfirmed = false } }
  }
  @Published var photometricFilterColumn: Int?
  @Published var photometricFilterValue: String?
  @Published var photometricFilterValues: [String] = []
  @Published var photometricUncertaintyColumn: Int? {
    didSet {
      guard oldValue != photometricUncertaintyColumn else { return }
      photometricOffsetUncertaintyUnit = photometricCalibrationReview?.column(at: photometricUncertaintyColumn)?.declaredOffsetUncertaintyUnit
    }
  }
  @Published var photometricColorColumn: Int? {
    didSet { if oldValue != photometricColorColumn { photometricInputUnitsConfirmed = false } }
  }
  @Published var photometricIncludeColorTerm = false {
    didSet { if oldValue != photometricIncludeColorTerm { photometricInputUnitsConfirmed = false } }
  }
  @Published var photometricInputUnitsConfirmed = false
  @Published var photometricMagnitudeSystem: PhotometricMagnitudeSystem?
  @Published var photometricCustomMagnitudeSystem = ""
  @Published var photometricSinglePassband = ""
  @Published var photometricOffsetUncertaintyUnit: PhotometricMagnitudeUnit?
  @Published var documentStyleReview: DOCXStyleReview?
  @Published var documentStyleError: String?
  @Published var isReviewingDocumentStyles = false
  @Published var docxRequireBold = false
  @Published var docxRequireItalic = false
  @Published var docxRequireUnderline = false
  @Published var docxFindText = ""
  @Published var docxReplacementText = ""
  @Published var docxReplacementConfirmed = false
  @Published var keynotePreflightReview: KeynotePreflightReview?
  @Published var keynoteWorkflowError: String?
  @Published var isCheckingKeynote = false
  @Published var isExportingKeynote = false
  @Published var keynoteExportConfirmed = false

  private let registryLoader = CapabilityRegistryLoader()
  private let runner = ProcessRunner()
  private let supportRunner: ProcessRunner
  private let runBundleService = JobRunBundleService()
  private let environmentService: SkillEnvironmentService
  private let environmentCheckLifetime: Duration
  private var environmentRefresh: (id: UUID, task: Task<Void, Never>)?
  private var environmentCheckExpiration: ContinuousClock.Instant?
  private var environmentExpiryTask: Task<Void, Never>?
  private let agentPlanner: AgentPlanner
  private let agentRoutingService = AgentRoutingService()
  private let cloudAIClient: CloudAIClient
  private let aiConnectionService: AIConnectionService
  private let ollamaSetupService: OllamaSetupService
  private let configurationService = ConfigurationExportImportService()
  private let supportBundleService = SupportBundleService()
  private let launchTranscriptService = LaunchTranscriptService()
  private let workflowSummaryService = WorkflowSummaryService()
  private let workflowExecutionCoordinator = WorkflowExecutionCoordinator()
  private let jobHistoryStore = JobHistoryStore()
  private let rewriteJobHistory: JobHistoryRewrite
  private let agentStateStore = AgentStateStore()
  private let persistenceRecoveryArchive = PersistenceRecoveryArchive()
  private let setupChecklistService = SetupChecklistService()
  private let legacyWorkspacePolicy = LegacyWorkspacePolicy.shared
  private let workflowRecoveryService = WorkflowRecoveryService()
  private let workflowDryRunService = WorkflowDryRunService()
  private let optionalAstronomyBackendService: OptionalAstronomyBackendService
  private let radialVelocityInspectionService = RadialVelocityInspectionService()
  private let photometricCalibrationService = PhotometricCalibrationService()
  private let documentWorkflowService = DocumentWorkflowService()
  private let firstRunExampleService = FirstRunExampleService()
  private let firstRunExampleLibraryRoot: URL
  private let isolatedPersistenceDirectory: URL?
  private let filesystemSafetyPolicy: FilesystemSafetyPolicy
  private let runDirectoryFactory = RunDirectoryFactory()
  private let legacyReportProjectStagingService = LegacyReportProjectStagingService()
  private let defaults: UserDefaults
  private let credentialStore: any CloudCredentialStoring
  private let environmentSecretsForRedaction: [String]
  private var editedCredentialProviders: Set<AIProvider> = []
  private var handledLaunchAutomation = false
  private var forceLocalPlanner = false
  private var enableRestrictedStepsForLaunchAutomation = false
  private var rememberedCloudConsentScopes: Set<CloudConsentSessionScope> = []
  private var activePlanningEvidence: WorkflowPlanningEvidence?

  struct CloudSubmissionApproval {
    let request: CloudConsentRequest
    let scope: WorkflowPlanningEvidence.Consent.Scope

    var evidence: WorkflowPlanningEvidence.Consent {
      .init(scope: scope, attachmentContext: request.attachmentContextMode, categories: request.categories)
    }
  }
  private var outputRootRiskApprovalFingerprint: String?
  private var ollamaPullTask: Task<OllamaCommandResult, Error>?
  private var ollamaSetupCheck: (id: UUID, endpoint: String?, model: String, task: Task<Void, Never>)?
  private var pendingOllamaModelDownloadID: UUID?
  private var codexBridgeTask: Task<String, Error>?
  private var jobHistoryRestore: Task<Void, Never>?
  private var restoredHistoryChanges: (url: URL, changes: [JobHistoryStore.RestoredChange])?
  private var jobHistoryWrite: (id: UUID, task: Task<Result<Void, Error>, Never>)?
  @Published private(set) var isPreparingToQuit = false

  init(
    loadSecrets: Bool = true,
    defaults: UserDefaults = .standard,
    loadPersistedState: Bool = true,
    deferJobHistoryHydration: Bool = false,
    cloudAIClient: CloudAIClient = CloudAIClient(),
    credentialStore: any CloudCredentialStoring = KeychainCredentialStore(),
    filesystemSafetyPolicy: FilesystemSafetyPolicy = FilesystemSafetyPolicy(),
    firstRunExampleLibraryRoot: URL? = nil,
    isolatedPersistenceDirectory: URL? = nil,
    ollamaSetupService: OllamaSetupService? = nil,
    environmentCheckLifetime: Duration = .seconds(600),
    environment: [String: String] = ProcessInfo.processInfo.environment,
    rewriteJobHistory: @escaping JobHistoryRewrite = { result, source, url in
      try JobHistoryStore().rewriteRecovered(result, source: source, at: url)
    }
  ) {
    self.defaults = defaults
    self.rewriteJobHistory = rewriteJobHistory
    environmentSecretsForRedaction = ["OPENAI_API_KEY", "XAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY"]
      .compactMap { environment[$0] }
    self.cloudAIClient = cloudAIClient
    let supportRunner = ProcessRunner()
    self.supportRunner = supportRunner
    self.environmentService = SkillEnvironmentService(runner: supportRunner)
    self.optionalAstronomyBackendService = OptionalAstronomyBackendService(runner: supportRunner)
    self.ollamaSetupService = ollamaSetupService ?? OllamaSetupService(runner: supportRunner)
    self.environmentCheckLifetime = environmentCheckLifetime
    self.credentialStore = credentialStore
    self.isolatedPersistenceDirectory = isolatedPersistenceDirectory
    self.aiConnectionService = AIConnectionService(client: cloudAIClient)
    self.filesystemSafetyPolicy = filesystemSafetyPolicy
    self.firstRunExampleLibraryRoot = firstRunExampleLibraryRoot
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Scientific Workbench", isDirectory: true)
        .appendingPathComponent("Examples", isDirectory: true)
    self.agentPlanner = AgentPlanner(
      cloudAIClient: CloudAIPlannerClient(client: cloudAIClient),
      skillRouterClient: SkillWorkflowRouterClient(runner: supportRunner)
    )
    let skillRoot = defaults.string(forKey: "skillRootPath") ?? DefaultPaths.motherSkillRoot
    let persistedOutputRoot = defaults.string(forKey: "outputRootPath") ?? DefaultPaths.outputRoot
    let outputRoot = DefaultPaths.sanitizedPersistedOutputRoot(persistedOutputRoot)
    if outputRoot != persistedOutputRoot {
      defaults.set(outputRoot, forKey: "outputRootPath")
    }
    let python = defaults.string(forKey: "pythonExecutable") ?? DefaultPaths.systemPython
    let storedTimeoutMinutes = defaults.object(forKey: "externalProcessTimeoutMinutes") == nil
      ? ExternalProcessTimeoutPolicy.defaultMinutes
      : defaults.integer(forKey: "externalProcessTimeoutMinutes")
    let storedAIProvider = AIProvider(rawValue: defaults.string(forKey: "aiProvider") ?? "") ?? .ollama
    let keychainAPIKey = loadSecrets && storedAIProvider == .openAI ? credentialStore.readKey(for: .openAI) : ""
    let keychainGrokKey = loadSecrets && storedAIProvider == .grok ? credentialStore.readKey(for: .grok) : ""
    let keychainGeminiKey = loadSecrets && storedAIProvider == .gemini ? credentialStore.readKey(for: .gemini) : ""
    let environmentAPIKey = loadSecrets ? (environment["OPENAI_API_KEY"] ?? "") : ""
    let environmentGrokKey = loadSecrets ? (environment["XAI_API_KEY"] ?? "") : ""
    let environmentGeminiKey = loadSecrets
      ? (environment["GEMINI_API_KEY"]
        ?? environment["GOOGLE_API_KEY"]
        ?? "")
      : ""
    skillRootPath = skillRoot
    outputRootPath = outputRoot
    pythonExecutable = python
    externalProcessTimeoutMinutes = ExternalProcessTimeoutPolicy.normalized(minutes: storedTimeoutMinutes)
    aiProvider = storedAIProvider
    let storedOllamaModel = defaults.string(forKey: "ollamaModel") ?? OllamaModelProfile.recommended.model
    ollamaModel = storedOllamaModel
    ollamaBaseURL = defaults.string(forKey: "ollamaBaseURL") ?? AIProvider.ollama.defaultBaseURL ?? "http://localhost:11434"
    ollamaSetupStatus = .unknown(model: storedOllamaModel)
    openAIAPIKey = keychainAPIKey.isEmpty ? environmentAPIKey : keychainAPIKey
    openAIModel = defaults.string(forKey: "openAIModel") ?? AIProvider.openAI.defaultModel
    grokAPIKey = keychainGrokKey.isEmpty ? environmentGrokKey : keychainGrokKey
    grokModel = defaults.string(forKey: "grokModel") ?? AIProvider.grok.defaultModel
    geminiAPIKey = keychainGeminiKey.isEmpty ? environmentGeminiKey : keychainGeminiKey
    geminiModel = defaults.string(forKey: "geminiModel") ?? AIProvider.gemini.defaultModel
    cloudAttachmentContextMode = CloudAttachmentContextMode(
      rawValue: defaults.string(forKey: "cloudAttachmentContextMode") ?? ""
    ) ?? .filenamesOnly
    pendingCloudConsentRequest = nil
    codexExecutablePath = defaults.string(forKey: "codexExecutablePath") ?? "/Applications/Codex.app/Contents/Resources/codex"
    codexSandboxMode = Self.sanitizedCodexSandboxMode(
      defaults.string(forKey: "codexSandboxMode") ?? "read-only"
    )
    stiltsCommand = defaults.string(forKey: "stiltsCommand") ?? ""
    stiltsJar = defaults.string(forKey: "stiltsJar") ?? ""
    topcatCommand = defaults.string(forKey: "topcatCommand") ?? ""
    topcatJar = defaults.string(forKey: "topcatJar") ?? ""
    aptCommand = defaults.string(forKey: "aptCommand") ?? ""
    aptPreferences = defaults.string(forKey: "aptPreferences") ?? ""
    environmentStatus = .unknown(skillRoot: skillRoot)
    registryNotice = nil
    if loadPersistedState {
      loadJobHistory(deferHydration: deferJobHistoryHydration)
      loadAgentState()
    }
  }

  var userCapabilities: [CapabilityEntry] {
    capabilities.userFacing
  }

  var maintainerCapabilities: [CapabilityEntry] {
    capabilities.maintainerOnly
  }

  func userCapabilities(in mode: CapabilityCatalogMode) -> [CapabilityEntry] {
    userCapabilities.filter { $0.isVisible(in: mode) }
  }

  var selectedCapability: CapabilityEntry? {
    guard let selectedCapabilityID else { return nil }
    return capabilities.first { $0.id == selectedCapabilityID }
  }

  var selectedMaintenanceCapability: CapabilityEntry? {
    guard let selectedMaintenanceCapabilityID else { return nil }
    return maintainerCapabilities.first { $0.id == selectedMaintenanceCapabilityID }
  }

  var selectedJob: JobRecord? {
    guard let selectedJobID else { return jobs.first }
    return jobs.first { $0.id == selectedJobID }
  }

  func capabilityArgumentDraft(for capabilityID: String) -> String {
    capabilityArgumentDrafts[capabilityID] ?? ""
  }

  func setCapabilityArgumentDraft(_ arguments: String, for capabilityID: String) {
    capabilityArgumentDrafts[capabilityID] = arguments.isEmpty ? nil : arguments
  }

  func selectedResultArtifactID(for job: JobRecord) -> UUID? {
    guard let path = selectedResultArtifactPaths[job.id] else { return nil }
    return job.artifacts.first { $0.path == path }?.id
  }

  func selectResultArtifact(_ artifactID: UUID?, for job: JobRecord) {
    selectedResultArtifactPaths[job.id] = job.artifacts.first { $0.id == artifactID }?.path
  }

  func selectPreferredResultArtifact(for job: JobRecord) {
    guard selectedResultArtifactID(for: job) == nil else { return }
    let preferredTypes = job.previewArtifactTypes
      + ["preview_png", "preview_pdf", "app_preview", "report_md", "table_csv", "table_ecsv"]
    let preferred = preferredTypes.lazy.compactMap { type in
      job.artifacts.first { $0.artifactType == type }
    }.first ?? job.artifacts.first(where: { $0.primary == true }) ?? job.artifacts.first
    selectedResultArtifactPaths[job.id] = preferred?.path
  }

  func workflowRunID(for job: JobRecord) -> UUID? {
    guard let identity = workflowExecutionIdentity, identity.jobIDs.contains(job.id),
          jobs.contains(where: {
            $0.id == job.id && $0.capabilityID == job.capabilityID && $0.runDirectory == job.runDirectory
          }) else { return nil }
    return identity.id
  }

  var latestAPTJob: JobRecord? {
    jobs.first { $0.capabilityID == "apt_workbench" }
  }

  var latestDocumentStyleJob: JobRecord? {
    jobs.first {
      $0.capabilityID == "office_roundtrip.docx-style-inventory"
        || $0.capabilityID == "office_roundtrip.docx-styled-replace"
    }
  }

  var documentStyleDiff: [DOCXStyleDiff] {
    guard let documentStyleReview else { return [] }
    return documentWorkflowService.diff(
      review: documentStyleReview,
      find: docxFindText,
      replace: docxReplacementText
    )
  }

  var hasActiveJob: Bool {
    jobs.contains { $0.status == .queued || $0.status == .running }
  }

  var hasActiveOperation: Bool {
    isRunningAgentWorkflow || hasActiveJob || isFinalizingJobEvidence
      || isPullingOllamaModel || isRunningCodexBridge
  }

  var canCancelActiveRun: Bool {
    isRunningAgentWorkflow || (hasActiveJob && !isFinalizingJobEvidence)
      || isPullingOllamaModel || isRunningCodexBridge
  }

  var canChangeWorkflowContext: Bool {
    !isPreparingToQuit && !hasActiveOperation && !isSubmittingAgentPrompt
      && !isPlanningAgentWorkflow && !isReviewingRadialVelocityInput
      && !isReviewingPhotometricCalibration && !isReviewingDocumentStyles
      && !isCheckingKeynote && !isExportingKeynote
  }

  var canSubmitAgentChatPrompt: Bool {
    !isPreparingToQuit && !isSubmittingAgentPrompt && !isRunningAgentWorkflow
      && !isPlanningAgentWorkflow && pendingCloudConsentRequest == nil
      && !agentPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var hasAvailableWorkflowSummary: Bool {
    guard let lastWorkflowSummaryPath else { return false }
    return FileManager.default.fileExists(atPath: lastWorkflowSummaryPath)
  }

  @discardableResult
  func navigateWorkflow(to stage: WorkflowJourneyStage) -> Bool {
    guard stage != .results || selectedJob != nil else { return false }
    if stage == .plan, agentPlan != nil {
      workflowPlanRevealRequest = UUID()
    }
    if stage == .review, selectedCapability == nil || selectedCapability?.isMaintainerOnly == true {
      let planCapability = agentPlan?.steps.filter(\.isEnabled).compactMap { step in
        userCapabilities.first { $0.id == step.capabilityID }
      }.first
      if let capability = planCapability ?? userCapabilities.first {
        selectedCapabilityID = capability.id
        capabilityCatalogMode = capability.catalogMode ?? .normal
      }
    }
    selectedSection = stage.section
    return true
  }

  func navigateBackInWorkflow() {
    guard let previous = WorkflowJourneyStage.forSection(selectedSection)?.previous else { return }
    navigateWorkflow(to: previous)
  }

  @discardableResult
  func beginNewWorkflow() -> Bool {
    guard canChangeWorkflowContext else {
      workflowNavigationNotice = "Finish or cancel the active operation before starting a new workflow."
      return false
    }
    if hasWorkflowDraft {
      guard let backup = archiveCurrentWorkflowDraft() else { return false }
      previousWorkflowDraft = backup
    }
    cancelPendingCloudRequest()
    rememberedCloudConsentScopes.removeAll()
    inputPaths = []
    agentPrompt = ""
    agentPlan = nil
    activePlanningEvidence = nil
    agentPlanStepExecutions = [:]
    lastWorkflowSummaryPath = nil
    workflowExecutionIdentity = nil
    workflowPlanRevealRequest = nil
    selectedCapabilityID = nil
    selectedJobID = nil
    capabilityArgumentDrafts = [:]
    capabilityDiscoveryFilters = CapabilityDiscoveryFilters()
    searchText = ""
    preparedFirstRunExample = nil
    firstRunExampleError = nil
    agentAutoRun = false
    outputRootRiskApproved = false
    resetWorkflowReviews()
    agentChatMessages = [AgentChatMessage(role: .assistant,
      text: "Choose a task in Dashboard, attach your inputs, and review setup and the plan before running. Your originals and previous jobs are retained.")]
    agentStatusMessage = "New workflow: choose a task and attach inputs. Auto-run is off."
    workflowNavigationNotice = previousWorkflowDraft == nil
      ? "New workflow ready. Choose a task or open Chat; no job has been started."
      : "New workflow ready. The previous draft is archived in Workflow Drafts and can be restored in this session."
    selectedSection = .home
    persistAgentState()
    return true
  }

  @discardableResult
  func restorePreviousWorkflowDraft() -> Bool {
    guard canChangeWorkflowContext, let backup = previousWorkflowDraft else { return false }
    let checkpoint = backup.checkpoint
    guard FilesystemPath.canonicalURL(checkpoint.outputRootPath)
      == FilesystemPath.canonicalURL(outputRootPath) else {
      workflowNavigationNotice = "Return to the previous draft's output folder before restoring it. No context was changed."
      return false
    }
    var currentBackup: WorkflowDraftBackup?
    if hasWorkflowDraft {
      guard let archived = archiveCurrentWorkflowDraft() else { return false }
      currentBackup = archived
    }
    cancelPendingCloudRequest()
    rememberedCloudConsentScopes.removeAll()
    let restoredInputs = checkpoint.inputPaths.filter { FileManager.default.fileExists(atPath: $0) }
    inputPaths = restoredInputs
    agentPrompt = checkpoint.prompt
    agentPlan = checkpoint.plan.map { sanitizedAgentPlanForCurrentRegistry($0).plan }
    activePlanningEvidence = backup.planningEvidence
    let eligibleStepIDs = Set(agentPlan?.steps.filter(\.isEnabled).map(\.id) ?? [])
    agentPlanStepExecutions = restoredInputs == checkpoint.inputPaths
      ? Dictionary(uniqueKeysWithValues: checkpoint.stepExecutions.filter {
        eligibleStepIDs.contains($0.stepID)
      }.map { ($0.stepID, $0) }) : [:]
    lastWorkflowSummaryPath = checkpoint.summaryPath
    workflowExecutionIdentity = nil
    selectedCapabilityID = capabilities.first { $0.id == checkpoint.selectedCapabilityID && !$0.isMaintainerOnly }?.id
    selectedJobID = jobs.first { $0.id == checkpoint.selectedJobID }?.id
    capabilityArgumentDrafts = checkpoint.argumentDrafts
    agentChatMessages = checkpoint.messages
    agentAutoRun = false
    outputRootRiskApproved = false
    resetWorkflowReviews()
    previousWorkflowDraft = currentBackup
    let missingCount = checkpoint.inputPaths.count - restoredInputs.count
    agentStatusMessage = missingCount == 0
      ? "Previous draft restored. Review inputs, setup, and the plan before running; auto-run is off."
      : "Draft restored with \(missingCount) missing input path(s). Reattach them and review the plan; execution checkpoints were cleared."
    workflowNavigationNotice = agentStatusMessage
    selectedSection = .agent
    persistAgentState()
    return true
  }

  private var hasWorkflowDraft: Bool {
    !inputPaths.isEmpty || agentPlan != nil || !agentPrompt.isEmpty
      || !capabilityArgumentDrafts.isEmpty || selectedJobID != nil
      || lastWorkflowSummaryPath != nil || agentChatMessages.contains { $0.role == .user }
  }

  private func archiveCurrentWorkflowDraft() -> WorkflowDraftBackup? {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else {
      workflowNavigationNotice = "Choose and approve a safe output folder before archiving this draft. No context was cleared."
      return nil
    }
    let checkpoint = WorkflowDraftCheckpoint(outputRootPath: outputRootPath,
      inputPaths: inputPaths, prompt: agentPrompt, plan: agentPlan,
      stepExecutions: Array(agentPlanStepExecutions.values), summaryPath: lastWorkflowSummaryPath,
      selectedCapabilityID: selectedCapabilityID, selectedJobID: selectedJobID,
      argumentDrafts: capabilityArgumentDrafts, messages: agentChatMessages)
    do {
      let url = try WorkflowDraftArchiveService().write(checkpoint: checkpoint, redact: redactSecrets)
      return WorkflowDraftBackup(
        checkpoint: checkpoint, archivePath: url.path, planningEvidence: agentPlan.flatMap(planningEvidence(for:))
      )
    } catch {
      workflowNavigationNotice = "Could not archive the draft: \(redactSecrets(error.localizedDescription)). No context was cleared."
      return nil
    }
  }

  private func resetWorkflowReviews() {
    resetDocumentWorkflow()
    resetKeynoteWorkflow()
    radialVelocityReview = nil
    radialVelocityReviewError = nil
    photometricCalibrationReview = nil
    photometricCalibrationError = nil
  }

  var selectedAIModel: String {
    model(for: aiProvider)
  }

  var selectedAIAPIKey: String {
    apiKey(for: aiProvider)
  }

  var selectedAIBaseURL: String? {
    baseURL(for: aiProvider)
  }

  var externalProcessTimeoutSeconds: TimeInterval {
    ExternalProcessTimeoutPolicy.seconds(for: externalProcessTimeoutMinutes)
  }

  var selectedAIIsConfigured: Bool {
    isAIConfigured(aiProvider)
  }

  var effectiveAttachmentContextMode: CloudAttachmentContextMode {
    aiProvider.requiresAPIKey ? cloudAttachmentContextMode : .previews
  }

  var enabledAgentPlanSteps: [AgentPlanStep] {
    agentPlan?.steps.filter(\.isEnabled) ?? []
  }

  var canResumeAgentPlan: Bool {
    workflowRecoveryService.canResume(
      plan: agentPlan,
      stepExecutions: agentPlanStepExecutions,
      isRunningWorkflow: isRunningAgentWorkflow
    )
  }

  var setupChecklistItems: [SetupChecklistItem] {
    setupChecklistService.items(context: setupChecklistContext)
  }

  var setupChecklistIsReady: Bool {
    setupChecklistService.isReady(items: setupChecklistItems)
  }

  var setupRecoveryState: SetupRecoveryState? {
    setupChecklistService.recoveryState(items: setupChecklistItems)
  }

  var legacyWorkspaceNotice: String? {
    legacyWorkspacePolicy.notice(for: outputRootPath)
  }

  var outputRootRisk: FilesystemRisk {
    filesystemSafetyPolicy.assessOutputRoot(outputRootPath, inputPaths: inputPaths)
  }

  var hasNativeCatalogAlternative: Bool {
    capabilities.contains { $0.id == "catalog_workbench.crossmatch-sky" }
  }

  var radialVelocitySelectionValidation: RadialVelocitySelectionValidation? {
    guard let radialVelocityReview else { return nil }
    return radialVelocityInspectionService.validate(
      review: radialVelocityReview,
      selection: radialVelocitySelection
    )
  }

  private var radialVelocitySelection: RadialVelocitySelection {
    RadialVelocitySelection(
      timeColumn: radialVelocityTimeColumn,
      velocityColumn: radialVelocityValueColumn,
      uncertaintyColumn: radialVelocityUncertaintyColumn,
      timeSystem: radialVelocityTimeSystem,
      timeScale: radialVelocityTimeScale,
      velocityUnit: radialVelocityUnit,
      uncertaintyUnit: radialVelocityUncertaintyUnit
    )
  }

  var photometricCalibrationValidation: PhotometricCalibrationValidation? {
    guard let photometricCalibrationReview else { return nil }
    return photometricCalibrationService.validate(
      review: photometricCalibrationReview,
      selection: photometricCalibrationSelection
    )
  }

  var photometricNeedsInputUnitConfirmation: Bool {
    guard let photometricCalibrationReview else { return false }
    return photometricCalibrationService.needsInputUnitConfirmation(
      review: photometricCalibrationReview, selection: photometricCalibrationSelection
    )
  }

  private var photometricCalibrationSelection: PhotometricCalibrationSelection {
    PhotometricCalibrationSelection(
      instrumentalColumn: photometricInstrumentalColumn,
      catalogColumn: photometricCatalogColumn,
      airmassColumn: photometricAirmassColumn,
      filterColumn: photometricFilterColumn,
      filterValue: photometricFilterValue,
      uncertaintyColumn: photometricUncertaintyColumn,
      colorColumn: photometricColorColumn,
      includeColorTerm: photometricIncludeColorTerm,
      inputUnitsConfirmed: photometricInputUnitsConfirmed,
      magnitudeSystem: photometricMagnitudeSystem,
      customMagnitudeSystem: photometricCustomMagnitudeSystem,
      singlePassband: photometricSinglePassband,
      offsetUncertaintyUnit: photometricOffsetUncertaintyUnit
    )
  }

  var isCheckingEnvironment: Bool { environmentCheckState == .checking }

  var environmentSummaryStatus: String {
    switch environmentCheckState {
    case .checking: "checking"
    case .expired: "expired"
    default: environmentStatus.status
    }
  }

  private var setupChecklistContext: SetupChecklistContext {
    SetupChecklistContext(
      environmentStatus: environmentStatus,
      environmentDiagnosis: environmentCheckState == .expired ? .unknown : environmentDiagnosis,
      outputRootPath: outputRootPath,
      userCapabilityCount: userCapabilities.count,
      ollamaModel: model(for: .ollama),
      ollamaSetupStatus: ollamaSetupStatus,
      ollamaConnectionStatus: connectionStatus(for: .ollama),
      cloudProviderReadiness: Dictionary(
        uniqueKeysWithValues: AIProvider.allCases
          .filter(\.requiresAPIKey)
          .map { ($0, connectionStatus(for: $0)) }
      ),
      configuredCloudProviders: Set(
        AIProvider.allCases
          .filter { $0.requiresAPIKey && isAIConfigured($0) }
      ),
      codexExecutablePath: codexExecutablePath
    )
  }

  var userGuideURL: URL? {
    guideURL(named: "Scientific_Workbench_User_Guide.md")
  }

  func firstRunGuideURL(for kind: FirstRunExampleKind) -> URL? {
    guideURL(named: kind.guideFilename)
  }

  var currentWorkflowGuideKind: FirstRunExampleKind? {
    let capabilityID: String?
    switch selectedSection ?? .agent {
    case .jobs, .results:
      capabilityID = selectedJob?.capabilityID
    case .agent:
      if let plan = agentPlan {
        return plan.steps.lazy.filter(\.isEnabled).compactMap { step in
          FirstRunExampleKind.guideKind(for: step.capabilityID)
        }.first
      }
      capabilityID = selectedCapabilityID
    default:
      capabilityID = selectedCapabilityID
    }
    return capabilityID.flatMap(FirstRunExampleKind.guideKind)
  }

  private func guideURL(named filename: String) -> URL? {
    if let bundledGuideURL = Bundle.main.resourceURL?
      .appendingPathComponent("Guides", isDirectory: true)
      .appendingPathComponent(filename),
      FileManager.default.fileExists(atPath: bundledGuideURL.path) {
      return bundledGuideURL
    }

    let sourceGuideURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Guides", isDirectory: true)
      .appendingPathComponent(filename)
    guard FileManager.default.fileExists(atPath: sourceGuideURL.path) else {
      return nil
    }
    return sourceGuideURL
  }

  var workflowRecoveryState: WorkflowRecoveryState? {
    workflowRecoveryService.state(
      plan: agentPlan,
      stepExecutions: agentPlanStepExecutions,
      jobs: jobs,
      isRunningWorkflow: isRunningAgentWorkflow
    )
  }

  func execution(for step: AgentPlanStep) -> AgentPlanStepExecution? {
    agentPlanStepExecutions[step.id]
  }

  func model(for provider: AIProvider) -> String {
    switch provider {
    case .ollama:
      return ollamaModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? provider.defaultModel : ollamaModel
    case .openAI:
      return openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? provider.defaultModel : openAIModel
    case .grok:
      return grokModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? provider.defaultModel : grokModel
    case .gemini:
      return geminiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? provider.defaultModel : geminiModel
    }
  }

  func apiKey(for provider: AIProvider) -> String {
    switch provider {
    case .ollama: return ""
    case .openAI: return openAIAPIKey
    case .grok: return grokAPIKey
    case .gemini: return geminiAPIKey
    }
  }

  func isAIConfigured(_ provider: AIProvider) -> Bool {
    guard provider.requiresAPIKey else { return true }
    return !apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func baseURL(for provider: AIProvider) -> String? {
    switch provider {
    case .ollama:
      return ollamaBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? provider.defaultBaseURL
        : ollamaBaseURL
    case .openAI, .grok, .gemini:
      return provider.defaultBaseURL
    }
  }

  func connectionStatus(for provider: AIProvider) -> AIConnectionStatus {
    aiConnectionStatuses[provider] ?? .unknown
  }

  func setModel(_ model: String, for provider: AIProvider) {
    switch provider {
    case .ollama:
      ollamaModel = model
      invalidateOllamaSetupCheck()
    case .openAI: openAIModel = model
    case .grok: grokModel = model
    case .gemini: geminiModel = model
    }
    invalidateAIConnectionStatus(for: provider)
  }

  func setAPIKey(_ apiKey: String, for provider: AIProvider) {
    switch provider {
    case .ollama:
      return
    case .openAI:
      openAIAPIKey = apiKey
    case .grok:
      grokAPIKey = apiKey
    case .gemini:
      geminiAPIKey = apiKey
    }
    editedCredentialProviders.insert(provider)
    credentialSaveMessage = nil
    credentialSaveFailed = false
    invalidateAIConnectionStatus(for: provider)
  }

  func applyOllamaModelProfile(_ profile: OllamaModelProfile) {
    setModel(profile.model, for: .ollama)
    persistSettings()
  }

  func setBaseURL(_ baseURL: String, for provider: AIProvider) {
    switch provider {
    case .ollama:
      ollamaBaseURL = baseURL
      invalidateOllamaSetupCheck()
    case .openAI, .grok, .gemini:
      break
    }
    invalidateAIConnectionStatus(for: provider)
  }

  private func replaceAgentPlan(_ plan: AgentPlan, planningEvidence: WorkflowPlanningEvidence? = nil) {
    agentPlan = plan
    activePlanningEvidence = planningEvidence
    agentPlanStepExecutions = [:]
    workflowExecutionIdentity = nil
    lastWorkflowSummaryPath = nil
  }

  private func planningEvidence(for plan: AgentPlan) -> WorkflowPlanningEvidence? {
    guard let evidence = activePlanningEvidence, evidence.applies(to: plan) else { return nil }
    return evidence.sanitized(secrets: configuredSecrets)
  }

  func updateAgentPlanTitle(_ title: String) {
    guard !isRunningAgentWorkflow, !isPlanningAgentWorkflow else { return }
    agentPlan?.title = title
    persistAgentState()
  }

  func updateAgentPlanRationale(_ rationale: String) {
    guard !isRunningAgentWorkflow, !isPlanningAgentWorkflow else { return }
    agentPlan?.rationale = rationale
    persistAgentState()
  }

  func updateAgentPlanStep(_ stepID: AgentPlanStep.ID, mutate: (inout AgentPlanStep) -> Void) {
    guard !isRunningAgentWorkflow, !isPlanningAgentWorkflow else { return }
    guard var plan = agentPlan,
          let index = plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
    mutate(&plan.steps[index])
    agentPlan = plan
    for staleStep in plan.steps[index...] {
      agentPlanStepExecutions[staleStep.id] = nil
    }
    persistAgentState()
  }

  @discardableResult
  func exportAgentPlan() -> String? {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return nil }
    guard let agentPlan else {
      agentStatusMessage = "Create a plan before exporting."
      return nil
    }

    let url = exportedPlansDirectory
      .appendingPathComponent(
        "\(DateFormatters.runFolder.string(from: Date()))_agent_plan_\(UUID().uuidString.lowercased()).json"
      )
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      let payload = ExportedAgentPlanPayload(
        version: ExportedAgentPlanPayload.currentVersion,
        generatedAt: Date(),
        outputRootPath: outputRootPath,
        inputPaths: inputPaths.map(redactSecrets),
        aiProvider: aiProvider,
        aiModel: selectedAIModel,
        mode: agentMode,
        autoRun: agentAutoRun,
        plan: redactedPlan(agentPlan)
      )
      let data = try JSONEncoder.scientificWorkbench.encode(payload)
      try data.write(to: url, options: [.atomic])
      lastExportedPlanPath = url.path
      agentStatusMessage = "Exported plan to \(url.lastPathComponent)."
      return url.path
    } catch {
      agentStatusMessage = "Could not export plan: \(error.localizedDescription)"
      return nil
    }
  }

  func revealExportedPlans() {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return }
    try? FileManager.default.createDirectory(
      at: exportedPlansDirectory,
      withIntermediateDirectories: true
    )
    NSWorkspace.shared.open(exportedPlansDirectory)
  }

  @discardableResult
  func exportConfiguration(to path: String? = nil, revealInFinder: Bool = true) -> String? {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return nil }
    let approvedPath: String?
    if let path {
      guard let destination = approvedExportDestination(path) else { return nil }
      approvedPath = destination.path
    } else {
      approvedPath = nil
    }
    let snapshot = WorkbenchConfigurationSnapshot(
      generatedAt: Date(),
      appName: "Scientific Workbench",
      skillRootPath: skillRootPath,
      outputRootPath: outputRootPath,
      pythonExecutable: pythonExecutable,
      aiProvider: aiProvider,
      ollamaModel: ollamaModel,
      ollamaBaseURL: ollamaBaseURL,
      openAIModel: openAIModel,
      grokModel: grokModel,
      geminiModel: geminiModel,
      cloudAttachmentContextMode: cloudAttachmentContextMode,
      codexExecutablePath: codexExecutablePath,
      codexSandboxMode: codexSandboxMode,
      externalProcessTimeoutMinutes: externalProcessTimeoutMinutes
    )

    do {
      let url = try configurationService.export(
        snapshot: snapshot,
        to: approvedPath,
        configurationDirectory: configurationDirectory,
        redact: redactSecrets
      )
      agentStatusMessage = "Exported configuration to \(url.lastPathComponent)."
      if revealInFinder {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      }
      return url.path
    } catch {
      agentStatusMessage = "Could not export configuration: \(redactSecrets(error.localizedDescription))"
      return nil
    }
  }

  func chooseConfigurationFile() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.json]
    panel.prompt = "Import"
    panel.message = "Choose a Scientific Workbench configuration export."
    if panel.runModal() == .OK, let url = panel.url {
      importConfiguration(from: url.path)
    }
  }

  @discardableResult
  func importConfiguration(from path: String) -> Bool {
    do {
      let payload = try configurationService.importPayload(from: path)

      aiProvider = payload.aiProvider
      ollamaModel = nonEmpty(payload.ollamaModel, fallback: AIProvider.ollama.defaultModel)
      ollamaBaseURL = nonEmpty(payload.ollamaBaseURL, fallback: AIProvider.ollama.defaultBaseURL ?? "http://localhost:11434")
      openAIModel = nonEmpty(payload.openAIModel, fallback: AIProvider.openAI.defaultModel)
      grokModel = nonEmpty(payload.grokModel, fallback: AIProvider.grok.defaultModel)
      geminiModel = nonEmpty(payload.geminiModel, fallback: AIProvider.gemini.defaultModel)
      cloudAttachmentContextMode = payload.cloudAttachmentContextMode ?? .filenamesOnly
      if let importedTimeoutMinutes = payload.externalProcessTimeoutMinutes {
        externalProcessTimeoutMinutes = ExternalProcessTimeoutPolicy.normalized(minutes: importedTimeoutMinutes)
      }
      invalidateOllamaSetupCheck()
      aiConnectionStatuses = Dictionary(
        uniqueKeysWithValues: AIProvider.allCases.map { ($0, .unknown) }
      )
      persistSettings(saveSecrets: false)
      agentStatusMessage = "Imported portable preferences from \(URL(fileURLWithPath: path).lastPathComponent). Local paths, executables, the Codex sandbox, and API keys were not imported or changed."
      return true
    } catch {
      agentStatusMessage = "Could not import configuration: \(redactSecrets(error.localizedDescription))"
      return false
    }
  }

  func revealOutputRoot() {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return }
    let outputRootURL = URL(fileURLWithPath: outputRootPath, isDirectory: true)
    try? FileManager.default.createDirectory(
      at: outputRootURL,
      withIntermediateDirectories: true
    )
    NSWorkspace.shared.open(outputRootURL)
  }

  func openUserGuide() {
    guard let userGuideURL else {
      agentStatusMessage = "Could not find the bundled Scientific Workbench guide."
      return
    }
    openTextDocument(userGuideURL)
  }

  func openFirstRunGuide(for kind: FirstRunExampleKind) {
    guard let url = firstRunGuideURL(for: kind) else {
      agentStatusMessage = "Could not find the bundled \(kind.launcherTitle) workflow guide."
      return
    }
    openTextDocument(url)
  }

  @discardableResult
  func exportSupportBundle(revealInFinder: Bool = true) -> String? {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return nil }
    let generatedAt = Date()
    do {
      let payload = supportBundlePayload(generatedAt: generatedAt)
      let result = try supportBundleService.export(
        generatedAt: generatedAt,
        supportBundlesDirectory: supportBundlesDirectory,
        payload: payload,
        latestWorkflowSummaryPath: lastWorkflowSummaryPath,
        redact: redactSecrets
      )

      agentStatusMessage = "Exported support bundle to \(result.bundleURL.lastPathComponent)."
      if revealInFinder {
        NSWorkspace.shared.activateFileViewerSelecting([result.bundleURL])
      }
      return result.bundleURL.path
    } catch {
      agentStatusMessage = "Could not export support bundle: \(redactSecrets(error.localizedDescription))"
      return nil
    }
  }

  @discardableResult
  func exportJobSupportBundle(_ job: JobRecord, revealInFinder: Bool = true) -> String? {
    guard ensureOutputRootWriteApproved(inputPaths: job.requestInputPaths) else { return nil }
    do {
      let result = try supportBundleService.exportJob(
        job: job,
        redactedJob: redactedJob(job),
        supportBundlesDirectory: supportBundlesDirectory,
        redact: redactSecrets
      )
      agentStatusMessage = "Exported support bundle for \(job.capabilityLabel)."
      if revealInFinder {
        NSWorkspace.shared.activateFileViewerSelecting([result.bundleURL])
      }
      return result.bundleURL.path
    } catch {
      agentStatusMessage = "Could not export job support bundle: \(redactSecrets(error.localizedDescription))"
      return nil
    }
  }

  func chooseAgentPlanFile() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.allowedContentTypes = [.json]
    panel.prompt = "Import"
    panel.message = "Choose an exported Scientific Workbench agent plan."
    if panel.runModal() == .OK, let url = panel.url {
      importAgentPlan(from: url.path)
    }
  }

  func exportPortableRun(
    _ job: JobRecord, selection: PortableRunPackageService.Selection, destination: URL
  ) async throws -> PortableRunPackageService.Review {
    let secrets = configuredSecrets
    let operation = Task.detached(priority: .userInitiated) {
      try PortableRunPackageService().export(job: job, selection: selection, to: destination, secrets: secrets)
    }
    return try await withTaskCancellationHandler {
      try await operation.value
    } onCancel: {
      operation.cancel()
    }
  }

  func exportTechnicalRunReport(_ job: JobRecord, question: String, parent: URL) async throws -> URL {
    let secrets = configuredSecrets
    let operation = Task.detached(priority: .userInitiated) {
      try TechnicalRunReportService().export(job: job, question: question, parent: parent, secrets: secrets)
    }
    return try await withTaskCancellationHandler {
      try await operation.value
    } onCancel: {
      operation.cancel()
    }
  }

  @discardableResult
  func importAgentPlan(from path: String) -> AgentPlan? {
    guard canChangeWorkflowContext else {
      agentStatusMessage = "Finish or cancel the active operation before importing a plan."
      return nil
    }
    do {
      let data = try Data(contentsOf: URL(fileURLWithPath: path))
      let payload = try JSONDecoder.scientificWorkbench.decode(ExportedAgentPlanPayload.self, from: data)
      guard (1...ExportedAgentPlanPayload.currentVersion).contains(payload.version) else {
        throw PersistenceStoreError.unsupportedVersion(
          kind: "exported agent plan",
          version: payload.version
        )
      }
      let identifierRecovery = deduplicatedPersistedPlan(payload.plan)
      var importedPlan = redactedPlan(identifierRecovery.plan)
      let sanitization = sanitizedAgentPlanForCurrentRegistry(importedPlan)
      importedPlan = sanitization.plan

      let restoredInputs = payload.inputPaths.filter { FileManager.default.fileExists(atPath: $0) }
      if !restoredInputs.isEmpty {
        inputPaths = restoredInputs
      }
      replaceAgentPlan(importedPlan)
      agentMode = .workflow
      agentAutoRun = false
      selectedSection = .agent
      let missingText = sanitization.disabledMissing == 0
        ? "" : " Disabled \(sanitization.disabledMissing) missing step\(sanitization.disabledMissing == 1 ? "" : "s")."
      let restrictedText = sanitization.disabledRestricted == 0
        ? "" : " Disabled \(sanitization.disabledRestricted) restricted step\(sanitization.disabledRestricted == 1 ? "" : "s")."
      let hiddenText = sanitization.omittedHidden == 0
        ? "" : " Omitted \(sanitization.omittedHidden) non-planner step\(sanitization.omittedHidden == 1 ? "" : "s")."
      let inputText: String
      if payload.inputPaths.isEmpty {
        inputText = " No inputs were stored in the plan."
      } else if restoredInputs.count == payload.inputPaths.count {
        inputText = " Restored \(restoredInputs.count) input path\(restoredInputs.count == 1 ? "" : "s")."
      } else {
        inputText = " Restored \(restoredInputs.count)/\(payload.inputPaths.count) input path\(payload.inputPaths.count == 1 ? "" : "s"); attach any missing inputs before running."
      }
      let migrationText = payload.version == ExportedAgentPlanPayload.currentVersion
        ? ""
        : " Migrated plan schema \(payload.version) to \(ExportedAgentPlanPayload.currentVersion)."
      let duplicateText = identifierRecovery.removed == 0
        ? ""
        : " Removed \(identifierRecovery.removed) duplicate step identifier\(identifierRecovery.removed == 1 ? "" : "s")."
      agentStatusMessage = "Imported plan '\(importedPlan.title)' with \(importedPlan.steps.count) step\(importedPlan.steps.count == 1 ? "" : "s").\(migrationText)\(duplicateText)\(missingText)\(restrictedText)\(hiddenText)\(inputText)"
      persistAgentState()
      return importedPlan
    } catch {
      agentStatusMessage = "Could not import plan: \(error.localizedDescription)"
      return nil
    }
  }

  func dryRunAgentPlan() -> String {
    let result = workflowDryRunService.buildReport(
      request: WorkflowDryRunService.Request(
        plan: agentPlan,
        capabilities: capabilities,
        inputPaths: inputPaths,
        pythonExecutable: pythonExecutable,
        timeoutSeconds: externalProcessTimeoutSeconds,
        skillRootPath: skillRootPath,
        makeRunDirectory: { self.makeRunDirectory(for: $0) },
        resolveRawArguments: { rawArguments, runDirectory, previousRunDirectory, completedRunDirectories in
          self.resolveAgentRawArguments(
            rawArguments,
            runDirectory: runDirectory,
            previousRunDirectory: previousRunDirectory,
            completedRunDirectories: completedRunDirectories
          )
        },
        redact: redactSecrets
      )
    )
    agentStatusMessage = result.statusMessage
    return result.report
  }

  @discardableResult
  func retryJob(_ job: JobRecord) async -> String {
    guard !hasActiveJob else {
      agentStatusMessage = "Wait for the active job to finish before retrying."
      return agentStatusMessage
    }
    guard job.status != .queued && job.status != .running else {
      agentStatusMessage = "This job is still active and cannot be retried yet."
      return agentStatusMessage
    }
    guard let capability = capabilities.first(where: { $0.id == job.capabilityID }) else {
      agentStatusMessage = "Cannot retry \(job.capabilityLabel): capability is not available in the current registry."
      return agentStatusMessage
    }

    selectedSection = .jobs
    agentStatusMessage = "Retrying \(job.capabilityLabel)..."
    let retried = await run(
      capability: capability,
      rawArguments: job.requestRawArguments,
      inputPathsOverride: job.requestInputPaths,
      retryOfJobID: job.id
    )
    if let retried {
      agentStatusMessage = "Retry finished for \(job.capabilityLabel): \(retried.status.title)."
    } else {
      agentStatusMessage = "Could not retry \(job.capabilityLabel)."
    }
    return agentStatusMessage
  }

  func verifyJob(_ job: JobRecord) async -> RunVerificationReport? {
    guard let current = jobs.first(where: { $0.id == job.id }), !hasActiveOperation else { return nil }
    let settings = runVerificationSettings
    let task = Task.detached(priority: .userInitiated) {
      await RunVerificationService().verify(job: current, settings: settings)
    }
    let report = await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
    guard !Task.isCancelled, settings == runVerificationSettings,
          jobs.first(where: { $0.id == job.id }) == current else { return nil }
    return report
  }

  func replayJob(_ job: JobRecord) async -> String? {
    guard let original = jobs.first(where: { $0.id == job.id }), !hasActiveOperation, !isPreparingToQuit else {
      return "Wait for active work to finish and open a fresh verification."
    }
    let settings = runVerificationSettings
    let destination = runDirectoryFactory.makePath(
      root: legacyWorkspacePolicy.runRoot(for: original.capabilityID, preferredOutputRoot: settings.outputRoot),
      capabilityID: original.capabilityID + "-replay"
    )
    let task = Task.detached(priority: .userInitiated) {
      try await RunReplayService().prepare(job: original, settings: settings, destination: destination)
    }
    do {
      let plan = try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
      guard !Task.isCancelled, settings == runVerificationSettings,
            jobs.first(where: { $0.id == original.id }) == original, !hasActiveOperation else {
        return "The job or execution settings changed. Open a fresh verification."
      }
      let replayed = await run(
        capability: plan.capability, rawArguments: plan.rawArguments, inputPathsOverride: plan.inputPaths,
        runDirectoryOverride: plan.directory.path, prepareGuidedArtifactsDirectory: true,
        appliedApproval: plan.approvals.first, replay: plan
      )
      return replayed == nil ? agentStatusMessage : nil
    } catch let reason as RunReplayService.Unavailable {
      return reason.localizedDescription
    } catch is CancellationError {
      return "Replay was cancelled."
    } catch {
      return "Could not safely prepare the replay folder or command."
    }
  }

  private var runVerificationSettings: RunVerificationService.Settings {
    .init(skillRoot: skillRootPath, pythonExecutable: pythonExecutable,
          timeoutSeconds: externalProcessTimeoutSeconds, outputRoot: outputRootPath,
          secrets: configuredSecrets)
  }

  func testAIConnection(_ provider: AIProvider? = nil) async {
    let provider = provider ?? aiProvider
    loadSavedSecretIfNeeded(for: provider)
    persistSettings()
    let request = aiConnectionRequest(for: provider)
    let startingStatus = aiConnectionService.startingStatus(for: request)
    aiConnectionStatuses[provider] = startingStatus
    guard startingStatus.state == .testing else { return }
    let result = await aiConnectionService.test(request)
    guard aiConnectionRequest(for: provider).hasSameConnectionTarget(as: request) else {
      invalidateAIConnectionStatus(for: provider)
      return
    }
    aiConnectionStatuses[provider] = result
  }

  func refreshOllamaSetup() async {
    await refreshOllamaSetup(replacingActiveCheck: false)
  }

  private func refreshOllamaSetup(replacingActiveCheck: Bool) async {
    guard !isPreparingToQuit, !Task.isCancelled else { return }
    let endpoint = baseURL(for: .ollama)
    let checkedModel = model(for: .ollama)
    if !replacingActiveCheck, let active = ollamaSetupCheck,
       active.endpoint == endpoint, active.model == checkedModel,
       !active.task.isCancelled {
      await active.task.value
      return
    }

    let superseded = ollamaSetupCheck?.task
    superseded?.cancel()
    let checkID = UUID()
    isCheckingOllamaSetup = true
    let task = Task { [weak self, ollamaSetupService] in
      defer {
        if let self, self.ollamaSetupCheck?.id == checkID {
          self.ollamaSetupCheck = nil
          self.isCheckingOllamaSetup = false
        }
      }
      await superseded?.value
      guard !Task.isCancelled else { return }
      let status = await ollamaSetupService.status(baseURL: endpoint, model: checkedModel)
      guard !Task.isCancelled, let self, self.ollamaSetupCheck?.id == checkID,
            endpoint == self.baseURL(for: .ollama), checkedModel == self.model(for: .ollama) else { return }
      self.ollamaSetupStatus = status
    }
    ollamaSetupCheck = (checkID, endpoint, checkedModel, task)
    await task.value
  }

  private func invalidateOllamaSetupCheck() {
    ollamaSetupCheck?.task.cancel()
    isCheckingOllamaSetup = false
    ollamaSetupStatus = .unknown(model: model(for: .ollama))
  }

  func openOllamaDownloadPage() {
    NSWorkspace.shared.open(URL(string: "https://ollama.com/download/mac")!)
  }

  func openOllamaApp() {
    let appURL = URL(fileURLWithPath: "/Applications/Ollama.app")
    if FileManager.default.fileExists(atPath: appURL.path) {
      NSWorkspace.shared.open(appURL)
    } else {
      openOllamaDownloadPage()
    }
  }

  func prepareOllamaModelDownload() -> OllamaModelDownloadRequest? {
    do {
      let request = try OllamaModelDownloadRequest(model: model(for: .ollama), baseURL: baseURL(for: .ollama))
      pendingOllamaModelDownloadID = request.id
      return request
    } catch {
      pendingOllamaModelDownloadID = nil
      ollamaSetupStatus.message = "Cannot prepare model download: \(error.localizedDescription)"
      return nil
    }
  }

  func cancelOllamaModelDownloadReview(requestID: UUID) {
    guard pendingOllamaModelDownloadID == requestID else { return }
    pendingOllamaModelDownloadID = nil
  }

  func confirmOllamaModelDownload(_ request: OllamaModelDownloadRequest) async {
    guard pendingOllamaModelDownloadID == request.id else { return }
    pendingOllamaModelDownloadID = nil
    guard let current = try? OllamaModelDownloadRequest(model: model(for: .ollama), baseURL: baseURL(for: .ollama)),
          current.model == request.model, current.baseURL == request.baseURL else {
      ollamaSetupStatus.message = "The model or endpoint changed. Review the download again; nothing was downloaded."
      return
    }
    guard !isPullingOllamaModel else { return }
    guard canChangeWorkflowContext else {
      ollamaSetupStatus.message = "Wait for the active Scientific Workbench operation to finish or cancel it before downloading a model."
      return
    }
    isCancellationRequested = false
    isPullingOllamaModel = true
    let model = request.model
    let task = Task { try await ollamaSetupService.pullModel(model, baseURL: request.baseURL) }
    ollamaPullTask = task
    defer {
      ollamaPullTask = nil
      isPullingOllamaModel = false
      isCancellationRequested = false
    }
    do {
      let result = try await task.value
      // A check started before the pull finished could report the old model list.
      await refreshOllamaSetup(replacingActiveCheck: true)
      ollamaSetupStatus.message = result.succeeded
        ? "Download command completed for \(model). \(ollamaSetupStatus.message)"
        : "Ollama pull exited with \(result.exitCode): \(result.userMessage)"
    } catch {
      if error is CancellationError || isOllamaCancellation(error) {
        agentStatusMessage = "Ollama model download cancelled."
      }
      ollamaSetupStatus.message = "Download client stopped for \(model): \(error.localizedDescription) Recheck model availability before retrying; partial data may remain in Ollama."
    }
  }

  func startupRefresh() async {
    await reloadRegistry(invalidateEnvironment: false)
    await checkEnvironment(reuseFreshResult: true)
  }

  func runLaunchAutomationIfNeeded() async {
    guard !handledLaunchAutomation else { return }
    handledLaunchAutomation = true

    let options = LaunchAutomationOptions.parse(CommandLine.arguments)
    await runLaunchAutomation(options)
  }

  func runLaunchAutomation(_ options: LaunchAutomationOptions) async {
    guard options.shouldRun else { return }
    await waitForJobHistoryRestore()
    let previousRestrictedStepOverride = enableRestrictedStepsForLaunchAutomation
    enableRestrictedStepsForLaunchAutomation = options.enableRestrictedSteps
    defer { enableRestrictedStepsForLaunchAutomation = previousRestrictedStepOverride }

    selectedSection = .agent
    if options.persistentIsolatedSessionName == nil, let outputRootPath = options.outputRootPath {
      self.outputRootPath = outputRootPath
    }
    if let mode = options.mode {
      agentMode = mode
    }
    if let codexSandboxMode = options.codexSandboxMode {
      self.codexSandboxMode = Self.sanitizedCodexSandboxMode(codexSandboxMode)
    }
    if let aiProvider = options.aiProvider {
      self.aiProvider = aiProvider
    }
    if let aiModel = options.aiModel {
      setModel(aiModel, for: self.aiProvider)
    }
    if let aiBaseURL = options.aiBaseURL {
      setBaseURL(aiBaseURL, for: self.aiProvider)
    }
    forceLocalPlanner = options.forceLocalPlanner
    agentAutoRun = options.autoRun
    for path in options.inputPaths {
      addInputPath(path)
    }
    if let prompt = options.prompt {
      agentPrompt = prompt
    } else if !options.inputPaths.isEmpty {
      agentPrompt = "Analyze the attached inputs and produce a safe scientific workflow without editing originals."
    }

    await submitAgentChatPrompt()

    if let transcriptPath = options.transcriptPath {
      writeLaunchTranscript(to: transcriptPath)
    }

    if options.exitAfterRun {
      exit(0)
    }
    forceLocalPlanner = false
  }

  @discardableResult
  func persistSettings(saveSecrets: Bool = false) -> Bool {
    codexSandboxMode = Self.sanitizedCodexSandboxMode(codexSandboxMode)
    externalProcessTimeoutMinutes = ExternalProcessTimeoutPolicy.normalized(
      minutes: externalProcessTimeoutMinutes
    )
    defaults.set(skillRootPath, forKey: "skillRootPath")
    defaults.set(outputRootPath, forKey: "outputRootPath")
    defaults.set(pythonExecutable, forKey: "pythonExecutable")
    defaults.set(externalProcessTimeoutMinutes, forKey: "externalProcessTimeoutMinutes")
    defaults.set(aiProvider.rawValue, forKey: "aiProvider")
    defaults.set(ollamaModel, forKey: "ollamaModel")
    defaults.set(ollamaBaseURL, forKey: "ollamaBaseURL")
    defaults.set(openAIModel, forKey: "openAIModel")
    defaults.set(grokModel, forKey: "grokModel")
    defaults.set(geminiModel, forKey: "geminiModel")
    defaults.set(cloudAttachmentContextMode.rawValue, forKey: "cloudAttachmentContextMode")
    defaults.set(codexExecutablePath, forKey: "codexExecutablePath")
    defaults.set(codexSandboxMode, forKey: "codexSandboxMode")
    defaults.set(stiltsCommand, forKey: "stiltsCommand")
    defaults.set(stiltsJar, forKey: "stiltsJar")
    defaults.set(topcatCommand, forKey: "topcatCommand")
    defaults.set(topcatJar, forKey: "topcatJar")
    defaults.set(aptCommand, forKey: "aptCommand")
    defaults.set(aptPreferences, forKey: "aptPreferences")
    if saveSecrets {
      let edited = AIProvider.allCases.filter { editedCredentialProviders.contains($0) }
      var failures: [AIProvider] = []
      for provider in edited {
        switch credentialStore.saveKey(apiKey(for: provider), for: provider) {
        case .success:
          editedCredentialProviders.remove(provider)
        case .failure:
          failures.append(provider)
        }
      }
      credentialSaveFailed = !failures.isEmpty
      if failures.isEmpty {
        if edited.isEmpty {
          credentialSaveMessage = "Connection settings saved. Stored API keys were unchanged."
        } else if credentialsAreSessionOnly {
          credentialSaveMessage = "Connection settings saved. Edited API keys are kept only in this app session."
        } else {
          credentialSaveMessage = "Connection settings and edited API keys saved to Keychain."
        }
      } else {
        let names = failures.map(\.title).joined(separator: ", ")
        credentialSaveMessage = "Could not save API keys for \(names) to Keychain. Unsaved edits remain only in this app session; retry Save Connections before closing the app."
      }
      return failures.isEmpty
    }
    return true
  }

  var credentialsAreSessionOnly: Bool { credentialStore is SessionCloudCredentialStore }

  func reloadJobHistory() {
    guard !isPreparingToQuit, !isRestoringJobHistory, !isSavingJobHistory, !hasActiveJob else { return }
    loadJobHistory(deferHydration: true)
  }

  func clearJobHistory() async {
    guard !isPreparingToQuit, !isRestoringJobHistory, !isSavingJobHistory,
          !hasActiveJob, !isRunningAgentWorkflow else { return }
    let url = jobHistoryURL
    if await persistJobHistory(), jobHistoryURL == url {
      installRestoredJobHistory([])
      unavailableJobHistoryNotice = nil
    }
  }

  func revealJobHistory() {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return }
    let url = jobHistoryURL
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  func revealPersistenceRecoveryArchive() {
    guard let lastPersistenceRecoveryArchivePath else { return }
    NSWorkspace.shared.activateFileViewerSelecting([
      URL(fileURLWithPath: lastPersistenceRecoveryArchivePath)
    ])
  }

  func reloadRegistry(invalidateEnvironment: Bool = true) async {
    if invalidateEnvironment { invalidateEnvironmentCheck() }
    do {
      let result = try registryLoader.loadWithDiagnostics(skillRoot: skillRootPath)
      capabilities = result.entries
      registryError = nil
      revalidateRestoredAgentPlanIfNeeded()
      if result.unavailableOptionalRoots.isEmpty {
        registryNotice = nil
      } else {
        let modules = result.unavailableOptionalRoots
          .map { $0.role.defaultDirectoryName }
          .sorted()
          .joined(separator: ", ")
        registryNotice = "Core capabilities loaded. Optional skill modules unavailable: \(modules)."
      }
      if let selectedCapabilityID,
         capabilities.contains(where: { $0.id == selectedCapabilityID }) {
        return
      } else {
        selectedCapabilityID = userCapabilities.first?.id
      }
    } catch {
      registryError = error.localizedDescription
      registryNotice = nil
      capabilities = []
    }
  }

  func refreshEnvironment() async {
    await checkEnvironment(reuseFreshResult: false)
  }

  private func checkEnvironment(reuseFreshResult: Bool) async {
    guard !Task.isCancelled else { return }
    if reuseFreshResult, let expiration = environmentCheckExpiration, .now < expiration {
      environmentCheckLogger.info("Reused current environment check")
      return
    }
    persistSettings()
    if let active = environmentRefresh, !active.task.isCancelled {
      environmentCheckLogger.info("Joined active environment check")
      await active.task.value
      return
    }

    let id = UUID()
    let skillRoot = skillRootPath
    let python = pythonExecutable
    let superseded = environmentRefresh?.task
    cancelEnvironmentExpiry()
    environmentDiagnosis = .unknown
    environmentCheckState = .checking
    let task = Task { [weak self, environmentService] in
      defer {
        if self?.environmentRefresh?.id == id { self?.environmentRefresh = nil }
      }
      // Let the cancelled process group finish before opening the new check.
      await superseded?.value
      guard !Task.isCancelled else { return }
      environmentCheckLogger.info("Started environment check")
      let status = await environmentService.refresh(
        skillRoot: skillRoot,
        pythonExecutable: python
      )
      guard !Task.isCancelled else { return }
      let diagnosis: EnvironmentDiagnosis
      if status.status == "ok" {
        diagnosis = await environmentService.diagnose(
          skillRoot: skillRoot,
          pythonExecutable: python,
          selectedPython: status.datanalysisPython
        )
      } else {
        diagnosis = .blocked(
          "No usable dedicated datanalysis environment was found. Check the Python and skill paths; create a separate new environment if needed.",
          selectedPython: status.datanalysisPython
        )
      }
      guard !Task.isCancelled, let self, self.environmentRefresh?.id == id else { return }
      self.environmentStatus = status
      self.environmentDiagnosis = diagnosis
      self.environmentCheckState = .current
      self.scheduleEnvironmentExpiry()
      environmentCheckLogger.info("Completed environment check")
    }
    environmentRefresh = (id, task)
    await task.value
  }

  private func invalidateEnvironmentCheck() {
    environmentRefresh?.task.cancel()
    cancelEnvironmentExpiry()
    let unknown = EnvironmentStatus.unknown(skillRoot: skillRootPath)
    if environmentStatus != unknown { environmentStatus = unknown }
    if environmentDiagnosis != .unknown { environmentDiagnosis = .unknown }
    if environmentCheckState != .configurationChanged {
      environmentCheckState = .configurationChanged
      environmentCheckLogger.info("Invalidated environment check after configuration change")
    }
  }

  private func cancelEnvironmentExpiry() {
    environmentExpiryTask?.cancel()
    environmentExpiryTask = nil
    environmentCheckExpiration = nil
  }

  private func scheduleEnvironmentExpiry() {
    let deadline = ContinuousClock.now.advanced(by: environmentCheckLifetime)
    environmentCheckExpiration = deadline
    environmentExpiryTask = Task { [weak self] in
      do {
        try await Task.sleep(until: deadline, clock: .continuous)
      } catch {
        return
      }
      guard let self, self.environmentCheckExpiration == deadline else { return }
      self.environmentCheckState = .expired
      self.environmentExpiryTask = nil
      environmentCheckLogger.info("Environment check expired")
    }
  }

  func refreshOptionalAstronomyBackends() async {
    guard !isPreparingToQuit, !isCheckingOptionalAstronomyBackends else { return }
    persistSettings()
    isCheckingOptionalAstronomyBackends = true
    defer { isCheckingOptionalAstronomyBackends = false }
    optionalAstronomyBackendStatus = await optionalAstronomyBackendService.refresh(
      skillRoot: skillRootPath,
      pythonExecutable: pythonExecutable,
      stiltsCommand: stiltsCommand,
      stiltsJar: stiltsJar,
      topcatCommand: topcatCommand,
      topcatJar: topcatJar,
      aptCommand: aptCommand,
      aptPreferences: aptPreferences
    )
  }

  @discardableResult
  func runAPTPreflight() async -> JobRecord? {
    persistSettings()
    guard let capability = capabilities.first(where: { $0.id == "apt_workbench" }) else {
      registryError = "Capability apt_workbench is not available in the current registry."
      return nil
    }
    let runDirectory = makeRunDirectory(for: capability)
    var arguments = ["preflight"]
    appendRawOption("--apt-command", value: aptCommand, to: &arguments)
    appendRawOption("--apt-preferences", value: aptPreferences, to: &arguments)
    arguments += [
      "--summary-json",
      URL(fileURLWithPath: runDirectory).appendingPathComponent("summary.json").path,
    ]
    let job = await run(
      capability: capability,
      rawArguments: arguments.map(ShellWords.quote).joined(separator: " "),
      inputPathsOverride: [],
      runDirectoryOverride: runDirectory
    )
    await refreshOptionalAstronomyBackends()
    return job
  }

  func openOptionalCapability(_ capabilityID: String) {
    guard let capability = capabilities.first(where: { $0.id == capabilityID }) else {
      registryError = "Capability \(capabilityID) is not available in the current registry."
      return
    }
    if let mode = capability.catalogMode {
      capabilityCatalogMode = mode
    }
    selectedCapabilityID = capabilityID
    selectedSection = .capabilities
  }

  func openFirstRunTask(_ kind: FirstRunExampleKind) {
    firstRunExampleError = nil
    guard let capability = userCapabilities.first(where: { $0.id == kind.capabilityID }) else {
      firstRunExampleError = "Set up the bundled skills before opening this task."
      return
    }
    capabilityCatalogMode = capability.catalogMode ?? kind.catalogMode
    selectedCapabilityID = capability.id
    searchText = ""
    selectedSection = .capabilities
  }

  func openJob(_ job: JobRecord) {
    guard jobs.contains(where: { $0.id == job.id }) else { return }
    if !recentJobFilter.matches(job) {
      recentJobFilter = RecentJobFilter()
    }
    selectedJobID = job.id
    selectedSection = .jobs
  }

  func openJobResults(_ job: JobRecord) {
    guard jobs.contains(where: { $0.id == job.id }) else { return }
    selectedJobID = job.id
    selectedSection = .results
  }

  func useNativeCatalogAlternative() {
    openOptionalCapability(
      optionalAstronomyBackendStatus.nativeAlternativeCapabilityID
        ?? "catalog_workbench.crossmatch-sky"
    )
  }

  func useNativeAPTAlternative(_ capabilityID: String = "inspect_fits") {
    let candidates = [capabilityID]
      + optionalAstronomyBackendStatus.aptNativeAlternativeCapabilityIDs
      + ["inspect_fits", "photometry_noise_budget"]
    guard let available = candidates.first(where: { candidate in
      capabilities.contains { $0.id == candidate }
    }) else {
      registryError = "No native APT alternative is available in the current registry."
      return
    }
    openOptionalCapability(available)
  }

  func showLatestAPTResults() {
    guard let job = latestAPTJob else { return }
    selectedJobID = job.id
    selectedSection = .results
  }

  func revealLatestAPTRun() {
    guard let job = latestAPTJob else { return }
    revealRunDirectory(job)
  }

  func resetDocumentWorkflow() {
    documentStyleReview = nil
    documentStyleError = nil
    docxReplacementConfirmed = false
  }

  func reviewDOCXStyles() async {
    documentStyleError = nil
    docxReplacementConfirmed = false
    guard let sourcePath = inputPaths.first else {
      documentStyleReview = nil
      return
    }
    guard let capability = capabilities.first(where: { $0.id == "office_roundtrip.docx-style-inventory" }) else {
      documentStyleError = "DOCX style inventory is not available in the current registry."
      return
    }
    isReviewingDocumentStyles = true
    defer { isReviewingDocumentStyles = false }
    guard let runDirectory = prepareValidatedRunDirectory(
      for: capability,
      originalInputPaths: [sourcePath]
    ) else {
      documentStyleReview = nil
      documentStyleError = agentStatusMessage
      return
    }
    do {
      let staged = try documentWorkflowService.stageDOCX(
        sourcePath: sourcePath,
        runDirectory: runDirectory
      )
      let runURL = URL(fileURLWithPath: runDirectory)
      var arguments = [
        staged.stagedPath,
        "--output-csv", runURL.appendingPathComponent("tables/style_inventory.csv").path,
        "--report-md", runURL.appendingPathComponent("reports/style_inventory.md").path,
        "--summary-json", runURL.appendingPathComponent("summary.json").path,
      ]
      appendDOCXStyleFlags(to: &arguments)
      let job = await run(
        capability: capability,
        rawArguments: arguments.map(ShellWords.quote).joined(separator: " "),
        inputPathsOverride: [staged.stagedPath],
        selectJobs: false,
        runDirectoryOverride: runDirectory
      )
      guard documentWorkflowService.originalIsUnchanged(staged) else {
        documentStyleReview = nil
        documentStyleError = DocumentWorkflowError.originalChanged.localizedDescription
        return
      }
      guard job?.status == .succeeded else {
        documentStyleReview = nil
        documentStyleError = job?.message ?? "DOCX style inventory did not complete."
        return
      }
      documentStyleReview = try documentWorkflowService.parseDOCXInventory(
        summaryPath: runURL.appendingPathComponent("summary.json").path,
        originalFingerprint: staged.originalFingerprint
      )
    } catch {
      documentStyleReview = nil
      documentStyleError = error.localizedDescription
    }
  }

  func showLatestDocumentStyleResults() {
    guard let job = latestDocumentStyleJob else { return }
    selectedJobID = job.id
    selectedSection = .results
  }

  @discardableResult
  func runReviewedDOCXReplacement(capability: CapabilityEntry) async -> JobRecord? {
    documentStyleError = nil
    do {
      try documentWorkflowService.validateReplacementApproval(
        confirmed: docxReplacementConfirmed,
        diff: documentStyleDiff
      )
    } catch {
      documentStyleError = error.localizedDescription
      return nil
    }
    guard let sourcePath = inputPaths.first else {
      documentStyleError = "Choose one DOCX file."
      return nil
    }
    guard let runDirectory = prepareValidatedRunDirectory(
      for: capability,
      originalInputPaths: [sourcePath]
    ) else {
      documentStyleError = agentStatusMessage
      return nil
    }
    do {
      let staged = try documentWorkflowService.stageDOCX(
        sourcePath: sourcePath,
        runDirectory: runDirectory
      )
      let runURL = URL(fileURLWithPath: runDirectory)
      var arguments = [
        staged.stagedPath,
        runURL.appendingPathComponent("artifacts/edited_copy.docx").path,
        "--find=\(docxFindText)",
        "--replace=\(docxReplacementText)",
        "--require-confirmation",
        "--confirmation-id", "scientific-workbench:\(UUID().uuidString)",
        "--diff-json", runURL.appendingPathComponent("previews/style_diff.json").path,
        "--summary-json", runURL.appendingPathComponent("summary.json").path,
        "--manifest-json", runURL.appendingPathComponent("manifest.json").path,
      ]
      appendDOCXStyleFlags(to: &arguments)
      let job = await run(
        capability: capability,
        rawArguments: arguments.map(ShellWords.quote).joined(separator: " "),
        inputPathsOverride: [staged.stagedPath],
        runDirectoryOverride: runDirectory,
        appliedApproval: .reviewedDOCXReplacement
      )
      guard documentWorkflowService.originalIsUnchanged(staged) else {
        documentStyleError = DocumentWorkflowError.originalChanged.localizedDescription
        return job
      }
      docxReplacementConfirmed = false
      return job
    } catch {
      documentStyleError = error.localizedDescription
      return nil
    }
  }

  func resetKeynoteWorkflow() {
    keynotePreflightReview = nil
    keynoteWorkflowError = nil
    keynoteExportConfirmed = false
  }

  @discardableResult
  func runKeynotePreflight(capability: CapabilityEntry) async -> JobRecord? {
    keynoteWorkflowError = nil
    keynoteExportConfirmed = false
    guard let sourcePath = inputPaths.first else {
      keynotePreflightReview = nil
      return nil
    }
    isCheckingKeynote = true
    defer { isCheckingKeynote = false }
    guard let runDirectory = prepareValidatedRunDirectory(
      for: capability,
      originalInputPaths: [sourcePath]
    ) else {
      keynoteWorkflowError = agentStatusMessage
      return nil
    }
    do {
      let staged = try documentWorkflowService.stagePresentation(
        sourcePath: sourcePath,
        runDirectory: runDirectory
      )
      let runURL = URL(fileURLWithPath: runDirectory)
      let arguments = [
        staged.stagedPath,
        runURL.appendingPathComponent("previews/keynote_export.pdf").path,
        "--preflight-only",
        "--log-txt", runURL.appendingPathComponent("logs/keynote_preflight.txt").path,
        "--summary-json", runURL.appendingPathComponent("summary.json").path,
      ]
      let job = await run(
        capability: capability,
        rawArguments: arguments.map(ShellWords.quote).joined(separator: " "),
        inputPathsOverride: [staged.stagedPath],
        selectJobs: false,
        runDirectoryOverride: runDirectory
      )
      guard documentWorkflowService.originalIsUnchanged(staged) else {
        keynotePreflightReview = nil
        keynoteWorkflowError = DocumentWorkflowError.originalChanged.localizedDescription
        return job
      }
      keynotePreflightReview = try documentWorkflowService.parseKeynotePreflight(
        summaryPath: runURL.appendingPathComponent("summary.json").path,
        originalFingerprint: staged.originalFingerprint
      )
      return job
    } catch {
      keynotePreflightReview = nil
      keynoteWorkflowError = error.localizedDescription
      return nil
    }
  }

  @discardableResult
  func runConfirmedKeynoteExport(capability: CapabilityEntry) async -> JobRecord? {
    keynoteWorkflowError = nil
    do {
      try documentWorkflowService.validateKeynoteExportApproval(
        confirmed: keynoteExportConfirmed,
        preflight: keynotePreflightReview
      )
    } catch {
      keynoteWorkflowError = error.localizedDescription
      return nil
    }
    guard let sourcePath = inputPaths.first else {
      keynoteWorkflowError = "Choose one presentation."
      return nil
    }
    guard let runDirectory = prepareValidatedRunDirectory(
      for: capability,
      originalInputPaths: [sourcePath]
    ) else {
      keynoteWorkflowError = agentStatusMessage
      return nil
    }
    isExportingKeynote = true
    defer { isExportingKeynote = false }
    do {
      let staged = try documentWorkflowService.stagePresentation(
        sourcePath: sourcePath,
        runDirectory: runDirectory
      )
      let runURL = URL(fileURLWithPath: runDirectory)
      let arguments = [
        staged.stagedPath,
        runURL.appendingPathComponent("previews/keynote_export.pdf").path,
        "--require-confirmation",
        "--confirmation-id", "scientific-workbench:\(UUID().uuidString)",
        "--log-txt", runURL.appendingPathComponent("logs/keynote_export.txt").path,
        "--summary-json", runURL.appendingPathComponent("summary.json").path,
        "--manifest-json", runURL.appendingPathComponent("manifest.json").path,
      ]
      let job = await run(
        capability: capability,
        rawArguments: arguments.map(ShellWords.quote).joined(separator: " "),
        inputPathsOverride: [staged.stagedPath],
        runDirectoryOverride: runDirectory,
        appliedApproval: .confirmedKeynoteExport
      )
      guard documentWorkflowService.originalIsUnchanged(staged) else {
        keynoteWorkflowError = DocumentWorkflowError.originalChanged.localizedDescription
        return job
      }
      keynoteExportConfirmed = false
      return job
    } catch {
      keynoteWorkflowError = error.localizedDescription
      return nil
    }
  }

  private func appendDOCXStyleFlags(to arguments: inout [String]) {
    if docxRequireBold { arguments.append("--require-bold") }
    if docxRequireItalic { arguments.append("--require-italic") }
    if docxRequireUnderline { arguments.append("--require-underline") }
  }

  func reviewRadialVelocityInput() {
    radialVelocityReviewError = nil
    guard let path = inputPaths.first else {
      radialVelocityReview = nil
      return
    }
    isReviewingRadialVelocityInput = true
    defer { isReviewingRadialVelocityInput = false }
    do {
      let review = try radialVelocityInspectionService.inspect(path: path)
      radialVelocityReview = review
      radialVelocityTimeColumn = review.recommendedTimeColumn
      radialVelocityValueColumn = review.recommendedVelocityColumn
      radialVelocityUncertaintyColumn = review.recommendedUncertaintyColumn
      radialVelocityTimeSystem = review.column(at: radialVelocityTimeColumn)?.declaredTimeSystem
      radialVelocityTimeScale = review.column(at: radialVelocityTimeColumn)?.declaredTimeScale
      radialVelocityUnit = review.column(at: radialVelocityValueColumn)?.declaredVelocityUnit
      radialVelocityUncertaintyUnit = review.column(at: radialVelocityUncertaintyColumn)?.declaredVelocityUnit
    } catch {
      radialVelocityReview = nil
      radialVelocityReviewError = error.localizedDescription
    }
  }

  @discardableResult
  func runReviewedRadialVelocityInspection(
    capability: CapabilityEntry,
    selectJobs: Bool = true
  ) async -> JobRecord? {
    guard let review = radialVelocityReview else {
      radialVelocityReviewError = "Inspect and review the RV columns before running."
      return nil
    }
    let validation = radialVelocityInspectionService.validate(
      review: review,
      selection: radialVelocitySelection
    )
    guard validation.canRun else {
      radialVelocityReviewError = validation.findings.first
      return nil
    }
    guard let runDirectory = prepareValidatedRunDirectory(
      for: capability,
      originalInputPaths: [review.inputPath]
    ) else {
      radialVelocityReviewError = agentStatusMessage
      return nil
    }
    do {
      let staged = try radialVelocityInspectionService.stage(
        review: review,
        selection: radialVelocitySelection,
        runDirectory: runDirectory
      )
      return await run(
        capability: capability,
        rawArguments: "",
        inputPathsOverride: [staged.velsPath],
        selectJobs: selectJobs,
        runDirectoryOverride: runDirectory
      )
    } catch {
      radialVelocityReviewError = error.localizedDescription
      return nil
    }
  }

  func reviewPhotometricCalibrationInput() {
    photometricCalibrationError = nil
    guard let path = inputPaths.first else {
      photometricCalibrationReview = nil
      return
    }
    isReviewingPhotometricCalibration = true
    defer { isReviewingPhotometricCalibration = false }
    do {
      let review = try photometricCalibrationService.inspect(path: path)
      photometricCalibrationReview = review
      photometricInstrumentalColumn = review.recommendedInstrumentalColumn
      photometricCatalogColumn = review.recommendedCatalogColumn
      photometricAirmassColumn = review.recommendedAirmassColumn
      photometricFilterColumn = review.recommendedFilterColumn
      photometricUncertaintyColumn = review.recommendedUncertaintyColumn
      photometricColorColumn = review.recommendedColorColumn
      photometricIncludeColorTerm = false
      photometricInputUnitsConfirmed = false
      photometricMagnitudeSystem = review.column(at: photometricCatalogColumn)?.declaredMagnitudeSystem
      photometricCustomMagnitudeSystem = ""
      photometricSinglePassband = ""
      photometricOffsetUncertaintyUnit = review.column(at: photometricUncertaintyColumn)?.declaredOffsetUncertaintyUnit
      refreshPhotometricFilterValues()
    } catch {
      photometricCalibrationReview = nil
      photometricCalibrationError = error.localizedDescription
    }
  }

  func refreshPhotometricFilterValues() {
    guard let review = photometricCalibrationReview else {
      photometricFilterValues = []
      photometricFilterValue = nil
      return
    }
    photometricFilterValues = photometricCalibrationService.filterValues(
      review: review,
      filterColumn: photometricFilterColumn
    )
    if photometricFilterValues.count == 1 {
      photometricFilterValue = photometricFilterValues.first
    } else if !photometricFilterValues.contains(photometricFilterValue ?? "") {
      photometricFilterValue = nil
    }
  }

  @discardableResult
  func runReviewedPhotometricCalibration(
    capability: CapabilityEntry,
    selectJobs: Bool = true
  ) async -> JobRecord? {
    guard let review = photometricCalibrationReview else {
      photometricCalibrationError = "Inspect and review the calibration columns before fitting."
      return nil
    }
    let validation = photometricCalibrationService.validate(
      review: review,
      selection: photometricCalibrationSelection
    )
    guard validation.canRun else {
      photometricCalibrationError = validation.findings.first
      return nil
    }
    guard let runDirectory = prepareValidatedRunDirectory(
      for: capability,
      originalInputPaths: [review.inputPath]
    ) else {
      photometricCalibrationError = agentStatusMessage
      return nil
    }
    do {
      let staged = try photometricCalibrationService.stage(
        review: review,
        selection: photometricCalibrationSelection,
        runDirectory: runDirectory
      )
      return await run(
        capability: capability,
        rawArguments: "",
        inputPathsOverride: [staged.tablePath],
        selectJobs: selectJobs,
        runDirectoryOverride: runDirectory,
        appliedApproval: .capabilityAccess
      )
    } catch {
      photometricCalibrationError = error.localizedDescription
      return nil
    }
  }

  func addInputPath(_ path: String) {
    guard !inputPaths.contains(path) else { return }
    inputPaths.append(path)
  }

  func removeInputPath(_ path: String) {
    inputPaths.removeAll { $0 == path }
  }

  func clearInputs() {
    inputPaths.removeAll()
  }

  func prepareFirstRunExample(_ kind: FirstRunExampleKind) {
    firstRunExampleError = nil
    guard capabilities.contains(where: { $0.id == kind.capabilityID }) else {
      firstRunExampleError = "Set up the bundled skills before preparing this example."
      return
    }
    let exampleParent = firstRunExampleLibraryRoot
    let output = canonicalFilesystemURL(outputRootPath)
    let examples = canonicalFilesystemURL(exampleParent.path)
    guard !filesystemURL(output, contains: examples),
          !filesystemURL(examples, contains: output) else {
      firstRunExampleError = "Choose an output folder separate from the app's example library."
      return
    }

    let destination = runDirectoryFactory.makePath(
      root: exampleParent.path,
      capabilityID: "example-\(kind.rawValue)"
    )
    do {
      let prepared = try firstRunExampleService.create(
        kind,
        at: URL(fileURLWithPath: destination, isDirectory: true)
      )
      preparedFirstRunExample = prepared
      inputPaths = prepared.inputPaths
      setCapabilityArgumentDraft("", for: kind.capabilityID)
      capabilityCatalogMode = kind.catalogMode
      selectedCapabilityID = kind.capabilityID
      searchText = kind.capabilityID
      selectedSection = .capabilities
    } catch {
      firstRunExampleError = redactSecrets(error.localizedDescription)
    }
  }

  func canPrepareMixedDataFollowUp(for job: JobRecord) -> Bool {
    guard let folder = mixedDataFollowUpFolder(for: job) else { return false }
    return (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
  }

  func mixedDataFollowUpFolder(for job: JobRecord) -> URL? {
    guard job.capabilityID == "document_intake_workbench", job.status == .succeeded,
          capabilities.contains(where: { $0.id == "cross_domain_data_workbench" }),
          let folder = effectiveMixedDataFolder(in: job),
          (try? folder.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true else { return nil }
    return folder
  }

  func prepareMixedDataFollowUp(for job: JobRecord) {
    guard !hasActiveJob, let folder = mixedDataFollowUpFolder(for: job) else { return }
    guard canPrepareMixedDataFollowUp(for: job) else {
      agentStatusMessage = "Reconnect or restore the original input folder before preparing the follow-up."
      return
    }
    inputPaths = [folder.path]
    setCapabilityArgumentDraft("", for: "cross_domain_data_workbench")
    searchText = "cross_domain_data_workbench"
    openOptionalCapability("cross_domain_data_workbench")
  }

  func fitsFollowUpCapability(for job: JobRecord) -> CapabilityEntry? {
    guard job.capabilityID == "inspect_fits", job.status == .succeeded else { return nil }
    return capabilities.first { $0.id == "inspect_fits" }
  }

  func runFITSFollowUp(
    from job: JobRecord, summary: FITSInspectionSummary, hdu: Int, action: FITSInspectionAction
  ) async -> JobRecord? {
    guard let capability = fitsFollowUpCapability(for: job),
          let input = summary.attachedSource(in: job),
          action.isPixelLookup ? capability.supportsFITSPixelLookup : capability.supportsBoundedFITSPreview else {
      return nil
    }
    return await runGuided(
      capability: capability, inputPathsOverride: job.requestInputPaths, selectJobs: false
    ) { run in
      [input, "--extension", String(hdu),
       "--summary-json", run.appendingPathComponent("summary.json").path,
       "--manifest-json", run.appendingPathComponent("manifest.json").path] + action.arguments(in: run)
    }
  }

  func relatedFirstRunJobs(to job: JobRecord) -> [JobRecord] {
    let relatedCapabilities: Set<String> = [
      "document_intake_workbench", "cross_domain_data_workbench"
    ]
    guard relatedCapabilities.contains(job.capabilityID),
          let folder = effectiveMixedDataFolder(in: job) else { return [] }
    let related = jobs.filter {
      $0.id != job.id
        && relatedCapabilities.contains($0.capabilityID)
        && effectiveMixedDataFolder(in: $0) == folder
    }
    if let partner = related.first(where: { $0.capabilityID != job.capabilityID && $0.status == .succeeded }) {
      return [partner] + related.filter { $0.id != partner.id }
    }
    return related
  }

  private func effectiveMixedDataFolder(in job: JobRecord) -> URL? {
    guard job.requestInputPaths.count == 1, let attachment = job.requestInputPaths.first,
          let raw = try? ShellWords.split(job.requestRawArguments) else { return nil }
    let parent = FilesystemPath.canonicalURL(attachment)
    if raw.isEmpty { return parent }

    let valueOptions: Set<String> = job.capabilityID == "document_intake_workbench"
      ? ["--max-files", "--output-dir", "--summary-json", "--manifest-json"]
      : ["--sql", "--query-output", "--head", "--max-files", "--output-dir", "--summary-json", "--manifest-json"]
    var arguments = raw.makeIterator()
    var inputs: [String] = []
    var positionalOnly = false
    while let token = arguments.next() {
      if !positionalOnly && token == "--" {
        positionalOnly = true
      } else if !positionalOnly && token.hasPrefix("-") {
        let option = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        if token == "--deep-pdf" && job.capabilityID == "document_intake_workbench" { continue }
        guard let name = option.first, valueOptions.contains(String(name)),
              option.count == 2 || arguments.next() != nil else { return nil }
      } else {
        inputs.append(token)
      }
    }
    guard inputs.count == 1, let input = inputs.first, input.hasPrefix("/") || input.hasPrefix("~/") else { return nil }
    let folder = FilesystemPath.canonicalURL(input)
    return filesystemURL(parent, contains: folder) ? folder : nil
  }

  func chooseInputFiles() {
    chooseInputs(canChooseFiles: true, canChooseDirectories: false)
  }

  func chooseInputFolders() {
    chooseInputs(canChooseFiles: false, canChooseDirectories: true)
  }

  func runSelectedCapability(rawArguments: String) async {
    guard let selectedCapability else { return }
    await run(capability: selectedCapability, rawArguments: rawArguments)
  }

  func cancelActiveRun() {
    guard canCancelActiveRun else { return }
    requestActiveRunCancellation()
    Task {
      await runner.cancelAll()
    }
  }

  func prepareToQuit() async {
    isPreparingToQuit = true
    if canCancelActiveRun { requestActiveRunCancellation() }
    invalidateEnvironmentCheck()
    ollamaSetupCheck?.task.cancel()
    async let jobsStopped: Void = runner.shutdown()
    async let supportStopped: Void = supportRunner.shutdown()
    _ = await (jobsStopped, supportStopped)

    // The runner releases subprocesses first. The store still has to retain the job and workflow evidence.
    while hasActiveOperation || isSavingJobHistory || isRestoringJobHistory {
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  private func requestActiveRunCancellation() {
    isCancellationRequested = true
    agentStatusMessage = "Cancelling the active run..."
    ollamaPullTask?.cancel()
    codexBridgeTask?.cancel()
  }

  @discardableResult
  func planAgentWorkflow(
    prompt promptOverride: String? = nil, approval: CloudSubmissionApproval? = nil
  ) async -> AgentPlan? {
    guard !isRunningAgentWorkflow, !isPlanningAgentWorkflow else {
      agentStatusMessage = "Finish or cancel the active workflow operation before planning another workflow."
      return nil
    }
    let prompt = (promptOverride ?? agentPrompt).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !prompt.isEmpty else {
      agentStatusMessage = "Write a prompt first."
      return nil
    }
    guard !capabilities.isEmpty else {
      agentStatusMessage = "The capability registry is not loaded yet."
      return nil
    }

    if !forceLocalPlanner {
      loadSavedSecretIfNeeded(for: aiProvider)
    }
    let cloudRequest = cloudConsentRequest(for: .workflow, prompt: prompt)
    if let cloudRequest, cloudRequest.fingerprint != approval?.request.fingerprint {
      agentStatusMessage = "Review the cloud provider and data scope in Chat before planning."
      return nil
    }
    persistSettings()
    isPlanningAgentWorkflow = true
    let secretsAtPlanning = configuredSecrets
    let outcome: AgentPlanningResult
    if forceLocalPlanner {
      agentStatusMessage = "Planning with deterministic local planner."
      let plan = await agentPlanner.deterministicPlan(
        prompt: prompt,
        inputPaths: inputPaths,
        capabilities: capabilities,
        skillRoot: skillRootPath,
        pythonExecutable: pythonExecutable
      )
      outcome = AgentPlanningResult(plan: plan)
    } else {
      agentStatusMessage = selectedAIIsConfigured
        ? "Planning with \(aiProvider.title)."
        : "Planning locally because no \(aiProvider.title) API key is configured."
      let outboundPrompt = aiProvider.requiresAPIKey && selectedAIIsConfigured
        ? redactingConfiguredCloudSecrets(in: prompt)
        : prompt
      outcome = await agentPlanner.plan(
        prompt: outboundPrompt,
        inputPaths: inputPaths,
        capabilities: capabilities,
        provider: aiProvider,
        apiKey: selectedAIAPIKey,
        model: selectedAIModel,
        baseURL: selectedAIBaseURL,
        attachmentContextMode: effectiveAttachmentContextMode,
        skillRoot: skillRootPath,
        pythonExecutable: pythonExecutable
      )
    }
    let safePlan = launchAutomationPlanWithRestrictedStepsEnabledIfNeeded(redactedPlan(outcome.plan))
    let evidence = outcome.modelAttempt.map { attempt in
      WorkflowPlanningEvidence(
        plan: safePlan, attempt: attempt, consent: cloudRequest == nil ? nil : approval?.evidence,
        secrets: secretsAtPlanning + configuredSecrets
      )
    }
    replaceAgentPlan(safePlan, planningEvidence: evidence)
    agentStatusMessage = "Planned \(safePlan.steps.count) step\(safePlan.steps.count == 1 ? "" : "s") using \(safePlan.source.title)."
    persistAgentState()
    isPlanningAgentWorkflow = false
    return safePlan
  }

  func submitAgentChatPrompt() async {
    guard canSubmitAgentChatPrompt else { return }
    let prompt = agentPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

    let resolvedMode = agentRoutingService.resolvedMode(
      configuredMode: agentMode,
      prompt: prompt,
      hasInputs: !inputPaths.isEmpty
    )
    if !forceLocalPlanner {
      loadSavedSecretIfNeeded(for: aiProvider)
    }
    let request = cloudConsentRequest(for: resolvedMode, prompt: prompt)
    if let request, requiresCloudConsent(request) {
      pendingCloudConsentRequest = request
      agentStatusMessage = "Review what will be sent to \(request.provider.title) before continuing."
      return
    }

    await performAgentSubmission(
      prompt: prompt, resolvedMode: resolvedMode,
      approval: request.map { CloudSubmissionApproval(request: $0, scope: .sessionReused) }
    )
  }

  func confirmPendingCloudRequest(
    requestID: UUID,
    approvalScope: CloudConsentApprovalScope = .requestOnly
  ) async {
    guard let reviewedRequest = pendingCloudConsentRequest, reviewedRequest.id == requestID else { return }
    guard !isPreparingToQuit, !isSubmittingAgentPrompt, !isRunningAgentWorkflow, !isPlanningAgentWorkflow else {
      cancelPendingCloudRequest(message: "Finish or cancel the active workflow operation before submitting this request. Nothing was sent.")
      return
    }

    let currentPrompt = agentPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !currentPrompt.isEmpty else {
      cancelPendingCloudRequest(
        message: "The cloud request changed because the draft is now empty. Nothing was sent."
      )
      return
    }
    let currentResolvedMode = agentRoutingService.resolvedMode(
      configuredMode: agentMode,
      prompt: currentPrompt,
      hasInputs: !inputPaths.isEmpty
    )
    if !forceLocalPlanner {
      loadSavedSecretIfNeeded(for: aiProvider)
    }
    guard let refreshedRequest = cloudConsentRequest(
      for: currentResolvedMode,
      prompt: currentPrompt
    ) else {
      cancelPendingCloudRequest(
        message: "The provider or routing context changed. Nothing was sent; press Send to evaluate the current local/cloud route again."
      )
      return
    }

    guard refreshedRequest.fingerprint == reviewedRequest.fingerprint else {
      pendingCloudConsentRequest = refreshedRequest
      agentStatusMessage = "The cloud request changed. Nothing was sent; review the updated provider, model, context, and privacy scope."
      return
    }

    if approvalScope == .appSession {
      rememberedCloudConsentScopes.insert(refreshedRequest.sessionScope)
    }
    pendingCloudConsentRequest = nil
    await performAgentSubmission(
      prompt: currentPrompt,
      resolvedMode: currentResolvedMode,
      approval: CloudSubmissionApproval(
        request: refreshedRequest, scope: approvalScope == .appSession ? .sessionGranted : .requestOnly
      )
    )
  }

  func cancelPendingCloudRequest(requestID: UUID? = nil) {
    guard requestID == nil || pendingCloudConsentRequest?.id == requestID else { return }
    cancelPendingCloudRequest(
      message: "Cloud request cancelled. Nothing was sent; your message remains in the composer."
    )
  }

  private func cancelPendingCloudRequest(message: String) {
    pendingCloudConsentRequest = nil
    agentStatusMessage = message
  }

  private func performAgentSubmission(
    prompt: String, resolvedMode: AgentRunMode, approval: CloudSubmissionApproval?
  ) async {
    isSubmittingAgentPrompt = true
    defer { isSubmittingAgentPrompt = false }

    agentChatMessages.append(AgentChatMessage(role: .user, text: prompt))
    if agentPrompt.trimmingCharacters(in: .whitespacesAndNewlines) == prompt {
      agentPrompt = ""
    }

    switch resolvedMode {
    case .chat:
      let response = await answerChatPrompt(prompt)
      agentChatMessages.append(AgentChatMessage(role: .assistant, text: response))
    case .workflow:
      guard let plan = await planAgentWorkflow(prompt: prompt, approval: approval) else {
        agentChatMessages.append(AgentChatMessage(role: .assistant, text: agentStatusMessage))
        return
      }
      agentChatMessages.append(AgentChatMessage(role: .assistant, text: agentRoutingService.chatSummary(for: plan)))
      if agentAutoRun {
        let result = await runAgentPlan()
        agentChatMessages.append(AgentChatMessage(role: .assistant, text: result))
      }
    case .codex:
      let response = await runCodexPrompt(prompt)
      agentChatMessages.append(AgentChatMessage(role: .assistant, text: response))
    case .auto:
      break
    }
  }

  private func cloudConsentRequest(
    for resolvedMode: AgentRunMode,
    prompt: String
  ) -> CloudConsentRequest? {
    guard !forceLocalPlanner, selectedAIIsConfigured else { return nil }
    let purpose: CloudRequestPurpose
    switch resolvedMode {
    case .chat:
      purpose = .chat
    case .workflow:
      purpose = .workflowPlanning
    case .auto, .codex:
      return nil
    }

    let outboundPrompt = redactingConfiguredCloudSecrets(in: prompt)
    let history = purpose == .chat
      ? agentChatMessages.suffix(12).map { message in
        AgentChatMessage(
          id: message.id,
          role: message.role,
          text: redactingConfiguredCloudSecrets(in: message.text),
          createdAt: message.createdAt
        )
      }
      : []
    let recoveryContext = purpose == .chat
      ? workflowRecoveryPromptContext().map { redactingConfiguredCloudSecrets(in: $0) }
      : nil
    let trimmedModel = selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
    let outboundModel = trimmedModel.isEmpty ? aiProvider.defaultModel : trimmedModel
    return agentRoutingService.cloudConsentRequest(
      provider: aiProvider,
      model: outboundModel,
      purpose: purpose,
      prompt: outboundPrompt,
      history: history,
      inputPaths: inputPaths,
      attachmentContextMode: effectiveAttachmentContextMode,
      workflowRecoveryContext: recoveryContext,
      capabilities: capabilities
    )
  }

  private func requiresCloudConsent(_ request: CloudConsentRequest) -> Bool {
    !rememberedCloudConsentScopes.contains(request.sessionScope)
  }

  @discardableResult
  func runAgentPlan() async -> String {
    await runAgentPlan(resumeFromPreviousSuccesses: false)
  }

  @discardableResult
  func resumeAgentPlanFromLastSuccess() async -> String {
    await runAgentPlan(resumeFromPreviousSuccesses: true)
  }

  @discardableResult
  private func runAgentPlan(resumeFromPreviousSuccesses: Bool) async -> String {
    guard !isPreparingToQuit else { return "Scientific Workbench is closing." }
    guard !isPlanningAgentWorkflow else { return "Wait for planning to finish before running a workflow." }
    guard let plan = agentPlan else {
      agentStatusMessage = "Create a plan before running."
      return agentStatusMessage
    }
    guard !isRunningAgentWorkflow else { return "A workflow is already running." }
    guard !hasActiveJob, !isPullingOllamaModel, !isRunningCodexBridge else {
      agentStatusMessage = "Wait for the active Scientific Workbench operation to finish or cancel it first."
      return agentStatusMessage
    }
    let enabledSteps = plan.steps.enumerated().filter { $0.element.isEnabled }
    guard !enabledSteps.isEmpty else {
      agentStatusMessage = "Enable at least one plan step before running."
      return agentStatusMessage
    }

    let workflowInputPaths = inputPaths
    let workflowOutputRootPath = outputRootPath
    guard ensureOutputRootWriteApproved(inputPaths: workflowInputPaths) else { return agentStatusMessage }
    let workflowApprovedFingerprint = outputRootRiskApprovalFingerprint
    let workflowPlanningEvidence = planningEvidence(for: plan)
    if !resumeFromPreviousSuccesses {
      agentPlanStepExecutions = [:]
      persistAgentState(outputRoot: workflowOutputRootPath, inputs: workflowInputPaths,
                        approvedFingerprint: workflowApprovedFingerprint)
    }

    isRunningAgentWorkflow = true
    isCancellationRequested = false
    lastWorkflowSummaryPath = nil
    let executionIdentity = WorkflowExecutionIdentity(planID: plan.id)
    workflowExecutionIdentity = executionIdentity
    selectedSection = .jobs
    return await workflowExecutionCoordinator.run(
      request: WorkflowExecutionCoordinator.Request(
        plan: plan,
        capabilities: capabilities,
        inputPaths: workflowInputPaths,
        existingStepExecutions: agentPlanStepExecutions,
        resumeFromPreviousSuccesses: resumeFromPreviousSuccesses,
        allowRestrictedLocalAutomationSteps: enableRestrictedStepsForLaunchAutomation
      ),
      callbacks: WorkflowExecutionCoordinator.Callbacks(
        isCancellationRequested: { self.isCancellationRequested },
        setCancellationRequested: { self.isCancellationRequested = $0 },
        setRunningWorkflow: { self.isRunningAgentWorkflow = $0 },
        setStatusMessage: { self.agentStatusMessage = $0 },
        makeRunDirectory: { self.makeRunDirectory(for: $0, outputRootPathOverride: workflowOutputRootPath) },
        resolveRawArguments: { rawArguments, runDirectory, previousRunDirectory, completedRunDirectories in
          self.resolveAgentRawArguments(
            rawArguments,
            runDirectory: runDirectory,
            previousRunDirectory: previousRunDirectory,
            completedRunDirectories: completedRunDirectories,
            inputPathsOverride: workflowInputPaths,
            outputRootPathOverride: workflowOutputRootPath
          )
        },
        runStep: { request in
          await self.run(
            capability: request.capability,
            rawArguments: request.rawArguments,
            inputPathsOverride: request.inputPaths,
            selectJobs: false,
            runDirectoryOverride: request.runDirectory,
            allowDuringAgentWorkflow: true,
            outputRootPathOverride: workflowOutputRootPath,
            approvedFingerprint: workflowApprovedFingerprint,
            workflowExecutionID: executionIdentity.id,
            appliedApproval: request.restrictedLocalAutomationApproved ? .restrictedLocalAutomation : nil,
            declaredPlanSource: plan.source,
            planningEvidence: workflowPlanningEvidence
          )
        },
        recordStepExecution: { stepID, execution in
          self.agentPlanStepExecutions[stepID] = execution
        },
        setSelectedJobID: { self.selectedJobID = $0 },
        writeWorkflowSummary: { enabledSteps, jobIDs, status, startedAt, finishedAt in
          self.workflowExecutionIdentity?.jobIDs.formUnion(jobIDs)
          _ = self.writeWorkflowSummary(
            plan: plan,
            enabledSteps: enabledSteps,
            jobIDs: jobIDs,
            status: status,
            startedAt: startedAt,
            finishedAt: finishedAt,
            inputPathsOverride: workflowInputPaths,
            outputRootPathOverride: workflowOutputRootPath,
            approvedFingerprint: workflowApprovedFingerprint,
            workflowExecutionID: executionIdentity.id
          )
        },
        persistAgentState: {
          self.persistAgentState(outputRoot: workflowOutputRootPath, inputs: workflowInputPaths,
                                 approvedFingerprint: workflowApprovedFingerprint)
        }
      )
    )
  }

  func chooseDirectory(assignTo keyPath: ReferenceWritableKeyPath<WorkbenchStore, String>) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
      self[keyPath: keyPath] = url.path
      persistSettings()
    }
  }

  func chooseFile(assignTo keyPath: ReferenceWritableKeyPath<WorkbenchStore, String>) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
      self[keyPath: keyPath] = url.path
      persistSettings()
    }
  }

  func choosePythonExecutable() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url {
      pythonExecutable = url.path
      persistSettings()
    }
  }

  private func chooseInputs(canChooseFiles: Bool, canChooseDirectories: Bool) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = canChooseFiles
    panel.canChooseDirectories = canChooseDirectories
    panel.allowsMultipleSelection = true
    panel.prompt = "Add"
    panel.message = canChooseDirectories ? "Choose folders to use as inputs." : "Choose files to use as inputs."
    if panel.runModal() == .OK {
      for url in panel.urls {
        addInputPath(url.path)
      }
    }
  }

  @discardableResult
  func run(
    capability: CapabilityEntry,
    rawArguments: String,
    inputPathsOverride: [String]? = nil,
    selectJobs: Bool = true,
    runDirectoryOverride: String? = nil,
    retryOfJobID: UUID? = nil,
    allowDuringAgentWorkflow: Bool = false,
    prepareGuidedArtifactsDirectory: Bool = false,
    outputRootPathOverride: String? = nil,
    approvedFingerprint: String? = nil,
    workflowExecutionID: UUID? = nil,
    appliedApproval: RunApproval? = nil,
    declaredPlanSource: AgentPlanSource? = nil,
    planningEvidence: WorkflowPlanningEvidence? = nil,
    replay: RunReplayService.Plan? = nil
  ) async -> JobRecord? {
    if let jobHistoryRestore {
      let inputSelection = inputPathsOverride ?? inputPaths
      let runSettings = (outputRootPath, skillRootPath, pythonExecutable, externalProcessTimeoutSeconds)
      await jobHistoryRestore.value
      guard !Task.isCancelled else { return nil }
      guard !allowDuringAgentWorkflow || !isCancellationRequested else { return nil }
      guard inputSelection == (inputPathsOverride ?? inputPaths),
            runSettings == (outputRootPath, skillRootPath, pythonExecutable, externalProcessTimeoutSeconds) else {
        agentStatusMessage = "Inputs or execution settings changed while restoring job history. Review the run before trying again."
        return nil
      }
    }
    guard !isPreparingToQuit, !hasActiveJob, !isFinalizingJobEvidence, !isSavingJobHistory,
          allowDuringAgentWorkflow || !isRunningAgentWorkflow else {
      agentStatusMessage = "Wait for the active Scientific Workbench run to finish or cancel it first."
      return nil
    }
    guard !isPullingOllamaModel, !isRunningCodexBridge else {
      agentStatusMessage = "Wait for the active Scientific Workbench operation to finish or cancel it first."
      return nil
    }
    let ownsCancellationState = !allowDuringAgentWorkflow
    if ownsCancellationState {
      isCancellationRequested = false
    }
    let requestInputPaths = inputPathsOverride ?? inputPaths
    let requestOutputRootPath = outputRootPathOverride ?? outputRootPath
    guard ensureOutputRootWriteApproved(inputPaths: requestInputPaths, outputRootPathOverride: requestOutputRootPath,
                                        approvedFingerprint: approvedFingerprint) else { return nil }
    let runApprovedFingerprint = approvedFingerprint ?? outputRootRiskApprovalFingerprint
    let outputRootConfirmationUsed: Bool
    if case .requiresConfirmation = filesystemSafetyPolicy.assessOutputRoot(requestOutputRootPath, inputPaths: requestInputPaths) {
      outputRootConfirmationUsed = true
    } else {
      outputRootConfirmationUsed = false
    }
    let runDirectory = runDirectoryOverride ?? makeRunDirectory(for: capability, outputRootPathOverride: requestOutputRootPath)
    if let replay, !replay.ownsDirectory() || replay.directory.path != runDirectory {
      agentStatusMessage = "The reserved replay folder changed."
      return nil
    }
    let allowedRunRoot = legacyWorkspacePolicy.runRoot(
      for: capability.id,
      preferredOutputRoot: requestOutputRootPath
    )
    do {
      try filesystemSafetyPolicy.validateRunDirectory(
        runDirectory,
        inputPaths: requestInputPaths,
        allowedRoots: [allowedRunRoot]
      )
    } catch {
      agentStatusMessage = redactSecrets(error.localizedDescription)
      return nil
    }
    let requestSkillRoot = skillRootPath
    let builder = CapabilityCommandBuilder(
      pythonExecutable: pythonExecutable,
      timeoutSeconds: externalProcessTimeoutSeconds
    )
    var job = JobRecord(capability: capability, runDirectory: runDirectory)
    job.requestInputPaths = requestInputPaths
    job.requestRawArguments = rawArguments
    job.retryOfJobID = retryOfJobID
    jobs.insert(job, at: 0)
    if let workflowExecutionID, workflowExecutionIdentity?.id == workflowExecutionID {
      workflowExecutionIdentity?.jobIDs.insert(job.id)
    }
    selectedJobID = job.id
    await persistJobHistory(outputRoot: requestOutputRootPath, inputs: requestInputPaths,
                            approvedFingerprint: runApprovedFingerprint, job: job)
    let interruptedOutput = InterruptedProcessOutputCapture()
    if selectJobs {
      selectedSection = .jobs
    }

    let completion: JobRunBundleService.Completion
    var provenance: RunProvenanceService.Start?
    do {
      if isCancellationRequested || Task.isCancelled { throw CancellationError() }
      try FileManager.default.createDirectory(
        atPath: runDirectory,
        withIntermediateDirectories: true
      )
      if prepareGuidedArtifactsDirectory {
        try FileManager.default.createDirectory(
          at: URL(fileURLWithPath: runDirectory, isDirectory: true)
            .appendingPathComponent("artifacts", isDirectory: true),
          withIntermediateDirectories: true
        )
      }
      let effectiveRawArguments = try legacyReportProjectStagingService.stagePopulateProjectIfNeeded(
        capabilityID: capability.id,
        rawArguments: rawArguments,
        inputPaths: requestInputPaths,
        runDirectory: runDirectory
      )
      let request = RunRequest(
        capabilityID: capability.id,
        inputPaths: requestInputPaths,
        outputDirectory: runDirectory,
        rawArguments: effectiveRawArguments
      )
      var command = try builder.build(
        capability: capability,
        request: request,
        skillRoot: requestSkillRoot
      )
      provenance = await RunProvenanceService().captureStart(
        request: request, capability: capability, skillRoot: requestSkillRoot,
        outputRootConfirmationUsed: outputRootConfirmationUsed, secrets: configuredSecrets, command: command,
        appliedApproval: appliedApproval, declaredPlanSource: declaredPlanSource, planningEvidence: planningEvidence
      )
      if isCancellationRequested || Task.isCancelled { throw CancellationError() }
      job.status = .running
      job.command = redactSecrets(command.pretty)
      job.startedAt = Date()
      await replace(job, outputRoot: requestOutputRootPath, approvedFingerprint: runApprovedFingerprint)

      if let replay {
        let launchCommand = command
        let review = Task.detached(priority: .userInitiated) {
          try await replay.checkBeforeLaunch(launchCommand)
        }
        try await withTaskCancellationHandler {
          try await review.value
        } onCancel: {
          review.cancel()
        }
        guard runVerificationSettings == replay.settings,
              jobs.first(where: { $0.id == replay.original.id }) == replay.original,
              replay.ownsDirectory() else {
          throw RunReplayService.Unavailable.reason("The original job, replay folder, or settings changed before launch.")
        }
      }
      if let request = provenance?.runtimeChannel.request {
        command.environmentOverrides[RunRuntimeEvidence.environmentKey] = request
      }
      if isCancellationRequested || Task.isCancelled { throw CancellationError() }

      let result = try await runner.run(
        command,
        retainingLogs: RunLogArchive(runDirectory: runDirectory, secrets: configuredSecrets) {
          await self.configuredSecrets
        },
        onInterrupted: { output in await interruptedOutput.record(output) },
        cancellationRequested: { await self.isCancellationRequested },
        onProcessExit: { await self.markFinalizingJobEvidence() }
      )
      completion = .finished(result)
    } catch {
      let partial = await interruptedOutput.snapshot()
      if error is CancellationError || isProcessRunnerCancellation(error) {
        job.status = .cancelled
        job.message = "Run cancelled by user."
      } else if case .timedOut? = error as? ProcessRunnerError {
        job.status = .timedOut
        job.message = redactSecrets(error.localizedDescription)
      } else {
        job.status = .blocked
        job.message = redactSecrets(error.localizedDescription)
      }
      job.finishedAt = Date()
      completion = .interrupted(partial)
    }
    isFinalizingJobEvidence = true
    defer { isFinalizingJobEvidence = false }
    if let replay, !replay.ownsDirectory() {
      job.status = .blocked
      job.message = "The reserved replay folder changed before evidence could be retained."
      job.finishedAt = Date()
      await replace(job, outputRoot: requestOutputRootPath, approvedFingerprint: runApprovedFingerprint)
      return job
    }
    job = await runBundleService.finalize(
      job, completion: completion, secrets: configuredSecrets, provenance: provenance
    )
    if let replay {
      let completedJob = job
      let comparison = await Task.detached(priority: .utility) {
        try? RunReplayComparison.retain(replay, for: completedJob)
      }.value
      if let (report, artifact) = comparison {
        job.artifacts.append(artifact)
        agentStatusMessage = report.outcome.title
        if report.outcome != .matches {
          job.warnings.append(report.outcome.title)
        }
      } else {
        job.warnings.append("The app could not retain the replay comparison.")
      }
    }
    await replace(job, outputRoot: requestOutputRootPath, approvedFingerprint: runApprovedFingerprint)
    if ownsCancellationState {
      isCancellationRequested = false
    }
    return job
  }

  @discardableResult
  func runGuided(
    capability: CapabilityEntry,
    inputPathsOverride: [String]? = nil,
    selectJobs: Bool = true,
    appliedApproval: RunApproval? = nil,
    arguments: (URL) -> [String]
  ) async -> JobRecord? {
    let runDirectory = makeRunDirectory(for: capability)
    let runURL = URL(fileURLWithPath: runDirectory, isDirectory: true)
    let rawArguments = arguments(runURL)
      .map(ShellWords.quote)
      .joined(separator: " ")
    return await run(
      capability: capability,
      rawArguments: rawArguments,
      inputPathsOverride: inputPathsOverride,
      selectJobs: selectJobs,
      runDirectoryOverride: runDirectory,
      prepareGuidedArtifactsDirectory: true,
      appliedApproval: appliedApproval
    )
  }

  private func isProcessRunnerCancellation(_ error: Error) -> Bool {
    if case .cancelled? = error as? ProcessRunnerError {
      return true
    }
    return false
  }

  private func markFinalizingJobEvidence() {
    isFinalizingJobEvidence = true
  }

  func revealArtifact(_ artifact: Artifact) async {
    guard let url = await safeArtifactURL(artifact) else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  func openRunLog(_ artifact: Artifact, stream: RunLogStream) async {
    guard artifact.relativePath == stream.fileName,
          let url = await safeArtifactURL(artifact),
          url.pathExtension.lowercased() == "txt" else { return }
    openTextDocument(url)
  }

  private func safeArtifactURL(_ artifact: Artifact) async -> URL? {
    guard let job = jobs.first(where: { job in
      job.artifacts.contains { $0.id == artifact.id }
    }) else { return nil }
    let url = await ArtifactPreviewLoader.shared.previewURL(for: artifact, in: job)
    return Task.isCancelled ? nil : url
  }

  func redactedPreviewText(_ text: String) -> String {
    redactSecrets(text)
  }

  func previewRedactor() -> @Sendable (String) -> String {
    let secrets = configuredSecrets
    return { SecretsRedactor.redact($0, secrets: secrets) }
  }

  func prepareMeasurementSynthesis(
    artifact: Artifact, jobID: UUID, tableScope: TableSynthesisScope? = nil
  ) async throws -> MeasurementSynthesisReview {
    guard let job = selectedMeasurementJob(artifact, jobID: jobID) else {
      throw MeasurementSynthesisError.reviewChanged
    }
    loadSavedSecretIfNeeded(for: aiProvider)
    guard selectedAIIsConfigured else { throw MeasurementSynthesisError.missingConfiguration }
    let destination = measurementSynthesisDestination
    let secrets = configuredSecrets
    let redact = previewRedactor()
    let review = try await Task.detached(priority: .userInitiated) {
      try await MeasurementSynthesisService().review(
        artifact: artifact, job: job, destination: destination, tableScope: tableScope, redact: redact
      )
    }.value
    try Task.checkCancellation()
    guard measurementSynthesisDestination == destination, configuredSecrets == secrets,
          selectedMeasurementJob(artifact, jobID: jobID)?.runDirectory == job.runDirectory else {
      throw MeasurementSynthesisError.reviewChanged
    }
    return review
  }

  func confirmMeasurementSynthesis(
    _ review: MeasurementSynthesisReview
  ) async throws -> [MeasurementSynthesisReview.Fact] {
    let verified = try await revalidateMeasurementSynthesisReview(review)
    try Task.checkCancellation()
    guard measurementSynthesisDestination == review.destination,
          selectedMeasurementJob(review.artifact, jobID: review.jobID) != nil else {
      throw MeasurementSynthesisError.reviewChanged
    }
    let selected = try await MeasurementSynthesisService().synthesize(
      from: verified, apiKey: selectedAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines), client: cloudAIClient
    )
    _ = try await revalidateMeasurementSynthesisReview(review)
    return selected
  }

  private var measurementSynthesisDestination: MeasurementSynthesisReview.Destination {
    .init(provider: aiProvider, model: selectedAIModel.trimmingCharacters(in: .whitespacesAndNewlines),
          baseURL: selectedAIBaseURL)
  }

  private func selectedMeasurementJob(_ artifact: Artifact, jobID: UUID) -> JobRecord? {
    guard let job = selectedJob, job.id == jobID,
          selectedResultArtifactID(for: job) == artifact.id, job.artifacts.contains(artifact) else { return nil }
    return job
  }

  private func revalidateMeasurementSynthesisReview(
    _ review: MeasurementSynthesisReview
  ) async throws -> MeasurementSynthesisReview {
    let current = try await prepareMeasurementSynthesis(
      artifact: review.artifact, jobID: review.jobID, tableScope: review.tableScope
    )
    guard current.destination == review.destination, current.source == review.source,
          current.sha256 == review.sha256, current.userMessage == review.userMessage else {
      throw MeasurementSynthesisError.reviewChanged
    }
    return current
  }

  func refreshRunBundle(for job: JobRecord) async {
    guard !isPreparingToQuit, !isRestoringJobHistory, !isSavingJobHistory, !isRefreshingRunBundle,
          let current = jobs.first(where: { $0.id == job.id }) else { return }
    let revision = jobsRevision
    let url = jobHistoryURL
    let secrets = configuredSecrets
    isRefreshingRunBundle = true
    defer { isRefreshingRunBundle = false }

    let refreshed = await Task.detached(priority: .userInitiated) {
      var refreshed = current
      JobRunBundleService().hydrate(&refreshed) { SecretsRedactor.redact($0, secrets: secrets) }
      return refreshed
    }.value
    guard !Task.isCancelled, !isPreparingToQuit, !isRestoringJobHistory, !isSavingJobHistory,
          jobsRevision == revision, jobHistoryURL == url, configuredSecrets == secrets else { return }
    deferredJobCaptureIDs.remove(job.id)
    await replace(refreshed)
  }

  func hasDeferredCapture(for job: JobRecord) -> Bool {
    deferredJobCaptureIDs.contains(job.id)
  }

  func openWorkflowSummary() {
    guard let lastWorkflowSummaryPath else { return }
    openTextDocument(URL(fileURLWithPath: lastWorkflowSummaryPath))
  }

  func revealRunDirectory(_ job: JobRecord) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: job.runDirectory)])
  }

  private func makeRunDirectory(for capability: CapabilityEntry, outputRootPathOverride: String? = nil) -> String {
    let runRoot = legacyWorkspacePolicy.runRoot(
      for: capability.id,
      preferredOutputRoot: outputRootPathOverride ?? outputRootPath
    )
    return runDirectoryFactory.makePath(root: runRoot, capabilityID: capability.id)
  }

  private func prepareValidatedRunDirectory(
    for capability: CapabilityEntry,
    originalInputPaths: [String]
  ) -> String? {
    guard ensureOutputRootWriteApproved(inputPaths: originalInputPaths) else { return nil }
    let runDirectory = makeRunDirectory(for: capability)
    let allowedRunRoot = legacyWorkspacePolicy.runRoot(
      for: capability.id,
      preferredOutputRoot: outputRootPath
    )
    do {
      try filesystemSafetyPolicy.validateRunDirectory(
        runDirectory,
        inputPaths: originalInputPaths,
        allowedRoots: [allowedRunRoot]
      )
      try FileManager.default.createDirectory(
        atPath: runDirectory,
        withIntermediateDirectories: true
      )
      return runDirectory
    } catch {
      agentStatusMessage = redactSecrets(error.localizedDescription)
      return nil
    }
  }

  private func ensureOutputRootWriteApproved(
    inputPaths: [String], outputRootPathOverride: String? = nil, approvedFingerprint: String? = nil
  ) -> Bool {
    let requestedRoot = outputRootPathOverride ?? outputRootPath
    switch filesystemSafetyPolicy.assessOutputRoot(requestedRoot, inputPaths: inputPaths) {
    case .safe:
      return true
    case .requiresConfirmation(let reason):
      guard outputRootWriteIsApproved(inputPaths: inputPaths, outputRoot: requestedRoot,
                                      approvedFingerprint: approvedFingerprint) else {
        agentStatusMessage = "Output blocked until you confirm the path in Settings: \(reason)"
        return false
      }
      return true
    case .blocked(let reason):
      agentStatusMessage = "Unsafe output root: \(reason)"
      return false
    }
  }

  private func outputRootWriteIsApproved(
    inputPaths: [String], outputRoot: String? = nil, approvedFingerprint: String? = nil
  ) -> Bool {
    let root = outputRoot ?? outputRootPath
    switch filesystemSafetyPolicy.assessOutputRoot(root, inputPaths: inputPaths) {
    case .safe:
      return true
    case .requiresConfirmation:
      if let approvedFingerprint,
         approvedFingerprint == currentOutputRootRiskApprovalFingerprint(inputPaths: inputPaths, outputRoot: root) {
        return true
      }
      return FilesystemPath.canonicalURL(root) == FilesystemPath.canonicalURL(outputRootPath)
        && outputRootRiskApprovalIsCurrent(inputPaths: inputPaths)
    case .blocked:
      return false
    }
  }

  private func outputRootRiskApprovalIsCurrent(inputPaths: [String]) -> Bool {
    outputRootRiskApproved
      && outputRootRiskApprovalFingerprint == currentOutputRootRiskApprovalFingerprint(
        inputPaths: inputPaths
      )
  }

  private func invalidateOutputRootRiskApprovalIfContextChanged() {
    guard outputRootRiskApproved else { return }
    guard !outputRootRiskApprovalIsCurrent(inputPaths: inputPaths) else { return }
    outputRootRiskApproved = false
  }

  private func currentOutputRootRiskApprovalFingerprint(inputPaths: [String], outputRoot: String? = nil) -> String {
    let root = canonicalFilesystemURL(outputRoot ?? outputRootPath).path
    let inputs = Set(inputPaths.map { canonicalFilesystemURL($0).path }).sorted()
    return ([root] + inputs).joined(separator: "\u{1F}")
  }

  private func appendRawOption(_ option: String, value: String, to arguments: inout [String]) {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    arguments += [option, trimmed]
  }

  private func replace(_ job: JobRecord, outputRoot: String? = nil, approvedFingerprint: String? = nil) async {
    guard let index = jobs.firstIndex(where: { $0.id == job.id }) else { return }
    jobs[index] = job
    await persistJobHistory(outputRoot: outputRoot, inputs: outputRoot == nil ? inputPaths : job.requestInputPaths,
                            approvedFingerprint: approvedFingerprint, job: job, insertIfMissing: outputRoot != nil)
  }

  private var jobHistoryURL: URL {
    persistenceDirectory(for: outputRootPath).appendingPathComponent("jobs.json")
  }

  private var exportedPlansDirectory: URL {
    URL(fileURLWithPath: outputRootPath)
      .appendingPathComponent(".scientificworkbench", isDirectory: true)
      .appendingPathComponent("plans", isDirectory: true)
  }

  private var configurationDirectory: URL {
    URL(fileURLWithPath: outputRootPath)
      .appendingPathComponent(".scientificworkbench", isDirectory: true)
      .appendingPathComponent("configuration", isDirectory: true)
  }

  private var supportBundlesDirectory: URL {
    URL(fileURLWithPath: outputRootPath)
      .appendingPathComponent(".scientificworkbench", isDirectory: true)
      .appendingPathComponent("support", isDirectory: true)
  }

  private var agentStateURL: URL {
    persistenceDirectory(for: outputRootPath).appendingPathComponent("agent_state.json")
  }

  private func persistenceDirectory(for outputRoot: String) -> URL {
    isolatedPersistenceDirectory ?? URL(fileURLWithPath: outputRoot, isDirectory: true)
      .appendingPathComponent(".scientificworkbench", isDirectory: true)
  }

  private struct JobHistorySnapshot {
    let result: JobHistoryLoadResult?
    let records: [JobRecord]
    let deferCapture: Bool
  }

  nonisolated private static func readJobHistory(
    at url: URL, secrets: [String], allowsDeferredCapture: Bool
  ) throws -> JobHistorySnapshot {
    let result = try JobHistoryStore().loadRecovering(from: url)
    let jobs = result?.jobs ?? []
    let deferCapture = allowsDeferredCapture && jobs.count > HistoryPage.pagingThreshold
    let records = hydratedJobHistory(jobs, secrets: secrets, includingCapture: !deferCapture)
    return JobHistorySnapshot(result: result, records: records, deferCapture: deferCapture)
  }

  private func loadJobHistory(deferHydration: Bool = false) {
    guard outputRootReadIsAllowed else { return }
    let url = jobHistoryURL
    let secrets = configuredSecrets
    if deferHydration {
      let revision = jobsRevision
      isRestoringJobHistory = true
      let load = Task.detached(priority: .userInitiated) {
        try Self.readJobHistory(at: url, secrets: secrets, allowsDeferredCapture: true)
      }
      jobHistoryRestore = Task { [weak self] in
        let outcome = await load.result
        guard let self else { return }
        defer {
          self.isRestoringJobHistory = false
          self.jobHistoryRestore = nil
        }
        guard self.jobHistoryURL == url, self.jobsRevision == revision else { return }
        do {
          var snapshot = try outcome.get()
          if let result = snapshot.result, let source = result.recoverySource {
            let rewrite: Result<URL, Error>
            do {
              try self.requireHistoryRecoveryWriteApproval(at: url)
              let rewriteJobHistory = self.rewriteJobHistory
              rewrite = await Task.detached(priority: .userInitiated) {
                Result { try rewriteJobHistory(result, source, url) }
              }.value
            } catch {
              rewrite = .failure(error)
            }
            guard self.jobHistoryURL == url, self.jobsRevision == revision else { return }
            if Self.historyChangedDuringRewrite(rewrite) {
              snapshot = try await Task.detached(priority: .userInitiated) {
                try Self.readJobHistory(at: url, secrets: secrets, allowsDeferredCapture: true)
              }.value
              guard self.jobHistoryURL == url, self.jobsRevision == revision else { return }
              self.jobHistorySaveError = nil
            } else {
              self.reportJobHistoryRewrite(rewrite, result: result)
            }
          }
          self.installJobHistorySnapshot(snapshot, at: url)
        } catch {
          guard self.jobHistoryURL == url, self.jobsRevision == revision else { return }
          self.handleJobHistoryLoadError(error, at: url)
        }
      }
      return
    }
    do {
      var snapshot = try Self.readJobHistory(at: url, secrets: secrets, allowsDeferredCapture: false)
      if let result = snapshot.result, let source = result.recoverySource {
        let rewrite = Result {
          try requireHistoryRecoveryWriteApproval(at: url)
          return try rewriteJobHistory(result, source, url)
        }
        if Self.historyChangedDuringRewrite(rewrite) {
          snapshot = try Self.readJobHistory(at: url, secrets: secrets, allowsDeferredCapture: false)
          jobHistorySaveError = nil
        } else {
          reportJobHistoryRewrite(rewrite, result: result)
        }
      }
      installJobHistorySnapshot(snapshot, at: url)
    } catch {
      handleJobHistoryLoadError(error, at: url)
    }
  }

  private static func historyChangedDuringRewrite(_ rewrite: Result<URL, Error>) -> Bool {
    if case .failure(let error) = rewrite, case .changedDuringRecovery? = error as? PersistenceStoreError {
      return true
    }
    return false
  }

  private func installJobHistorySnapshot(_ snapshot: JobHistorySnapshot, at url: URL) {
    installRestoredJobHistory(snapshot.records, deferCapture: snapshot.deferCapture)
    reportUnavailableHistorySegments(snapshot.result, at: url)
    restoredHistoryChanges = nil
    if let result = snapshot.result, !snapshot.deferCapture {
      recordRestoredHistoryChanges(from: result.jobs, to: snapshot.records, at: url)
    }
  }

  private func reportJobHistoryRewrite(_ rewrite: Result<URL, Error>, result: JobHistoryLoadResult) {
    switch rewrite {
    case .success(let archiveURL):
      jobHistorySaveError = nil
      recordJobHistoryRecovery(result, archiveURL: archiveURL)
    case .failure(let error):
      jobHistorySaveError = "Could not save recovered job history. The readable jobs are available. \(redactSecrets(error.localizedDescription))"
    }
  }

  private func handleJobHistoryLoadError(_ error: Error, at url: URL) {
    if let error = error as? PersistenceStoreError, error.canRecoverByArchiving {
      recoverUnreadableJobHistory(at: url, error: error)
    } else {
      registryError = "Could not load job history: \(error.localizedDescription)"
    }
  }

  private func reportUnavailableHistorySegments(_ result: JobHistoryLoadResult?, at url: URL) {
    guard let result, result.diagnostics.unavailableSegmentCount > 0 else {
      unavailableJobHistoryNotice = nil
      return
    }
    let count = result.diagnostics.unavailableSegmentCount
    unavailableJobHistoryNotice = "Job history loaded \(result.jobs.count) records. \(count) unavailable segment(s) were kept in the index at \(url.path). Restore the segment files and reload Job History."
  }

  func waitForJobHistoryRestore() async {
    await jobHistoryRestore?.value
  }

  private func installRestoredJobHistory(_ records: [JobRecord], deferCapture: Bool = false) {
    let retainedSelection = records.first { $0.id == selectedJobID }?.id
    deferredJobCaptureIDs = deferCapture ? Set(records.map(\.id)) : []
    historyCaptureRevision &+= 1
    jobs = records
    selectedJobID = retainedSelection ?? records.first?.id
  }

  private func recordRestoredHistoryChanges(from old: [JobRecord], to updated: [JobRecord], at url: URL) {
    let changes = zip(old, updated).compactMap { previous, current in
      previous == current ? nil : JobHistoryStore.RestoredChange(expected: previous, updated: current)
    }
    restoredHistoryChanges = changes.isEmpty ? nil : (url, changes)
  }

  nonisolated private static func hydratedJobHistory(
    _ records: [JobRecord], secrets: [String], includingCapture: Bool = true
  ) -> [JobRecord] {
    let service = JobRunBundleService()
    return records.map { record in
      var refreshed = record
      service.hydrate(&refreshed, includingCapture: includingCapture) { SecretsRedactor.redact($0, secrets: secrets) }
      return refreshed
    }
  }

  private func loadAgentState() {
    guard outputRootReadIsAllowed else { return }
    let url = agentStateURL
    do {
      guard let result = try agentStateStore.loadRecovering(from: url) else { return }
      if result.diagnostics.requiresRewrite {
        try preserveAndRewriteAgentState(result, at: url)
      }
      let snapshot = result.snapshot
      let restoredStepExecutions = Dictionary(
        uniqueKeysWithValues: snapshot.stepExecutions.map { ($0.stepID, $0) }
      )
      lastWorkflowSummaryPath = snapshot.lastWorkflowSummaryPath
      if shouldRestoreAgentPlan(snapshot.agentPlan, stepExecutions: restoredStepExecutions) {
        agentPlan = snapshot.agentPlan
        activePlanningEvidence = snapshot.planningEvidence
        agentPlanStepExecutions = restoredStepExecutions
      } else {
        agentPlan = nil
        activePlanningEvidence = nil
        agentPlanStepExecutions = [:]
        if snapshot.agentPlan != nil {
          agentStatusMessage = "Ready. Previous workflow finished; open the latest summary if you need its results."
          persistAgentState()
          return
        }
      }
      if !snapshot.agentStatusMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        agentStatusMessage = snapshot.agentStatusMessage
      }
    } catch let error as PersistenceStoreError where error.canRecoverByArchiving {
      recoverUnreadableAgentState(at: url, error: error)
    } catch {
      registryError = "Could not load agent state: \(error.localizedDescription)"
    }
  }

  private func requireHistoryRecoveryWriteApproval(at url: URL) throws {
    guard outputRootWriteIsApproved(inputPaths: inputPaths) else {
      throw PersistenceStoreError.recoveryWriteNotApproved(url.path)
    }
  }

  private func recordJobHistoryRecovery(_ result: JobHistoryLoadResult, archiveURL: URL) {
    recordPersistenceRecovery(
      "Job history: \(result.diagnostics.summary). Original preserved at \(archiveURL.path).",
      archiveURL: archiveURL
    )
  }

  private func preserveAndRewriteAgentState(
    _ result: AgentStateLoadResult,
    at url: URL
  ) throws {
    guard outputRootWriteIsApproved(inputPaths: inputPaths) else {
      throw PersistenceStoreError.recoveryWriteNotApproved(url.path)
    }
    let archiveURL = try persistenceRecoveryArchive.preserveOriginal(
      at: url,
      reason: result.diagnostics.sourceVersion == AgentStateStore.currentVersion
        ? "recovery"
        : "migration-v\(result.diagnostics.sourceVersion)"
    )
    try agentStateStore.persist(snapshot: result.snapshot, to: url)
    recordPersistenceRecovery(
      "Agent state: \(result.diagnostics.summary). Original preserved at \(archiveURL.path).",
      archiveURL: archiveURL
    )
  }

  private func recoverUnreadableJobHistory(at url: URL, error: PersistenceStoreError) {
    guard outputRootWriteIsApproved(inputPaths: inputPaths) else {
      registryError = "Could not recover job history: \(error.localizedDescription)"
      return
    }
    do {
      guard let archiveURL = try jobHistoryStore.recoverUnreadable(at: url) else {
        let current = try Self.readJobHistory(at: url, secrets: configuredSecrets, allowsDeferredCapture: true)
        installJobHistorySnapshot(current, at: url)
        return
      }
      installJobHistorySnapshot(JobHistorySnapshot(result: nil, records: [], deferCapture: false), at: url)
      recordPersistenceRecovery(
        "Job history was unreadable. The exact original was preserved at \(archiveURL.path); Scientific Workbench started a clean schema-\(JobHistoryStore.currentVersion) history.",
        archiveURL: archiveURL
      )
    } catch {
      registryError = "Could not recover job history without risking the original: \(error.localizedDescription)"
    }
  }

  private func recoverUnreadableAgentState(at url: URL, error: PersistenceStoreError) {
    guard outputRootWriteIsApproved(inputPaths: inputPaths) else {
      registryError = "Could not recover agent state: \(error.localizedDescription)"
      return
    }
    do {
      let archiveURL = try persistenceRecoveryArchive.preserveOriginal(at: url, reason: "corrupt")
      let cleanSnapshot = AgentStateSnapshot(
        agentPlan: nil,
        stepExecutions: [],
        lastWorkflowSummaryPath: nil,
        agentStatusMessage: "Recovered from unreadable persisted workflow state. Review the preserved original if needed."
      )
      try agentStateStore.persist(snapshot: cleanSnapshot, to: url)
      agentPlan = nil
      activePlanningEvidence = nil
      agentPlanStepExecutions = [:]
      lastWorkflowSummaryPath = nil
      agentStatusMessage = cleanSnapshot.agentStatusMessage
      recordPersistenceRecovery(
        "Agent state was unreadable. The exact original was preserved at \(archiveURL.path); Scientific Workbench started clean schema-\(AgentStateStore.currentVersion) workflow state.",
        archiveURL: archiveURL
      )
    } catch {
      registryError = "Could not recover agent state without risking the original: \(error.localizedDescription)"
    }
  }

  private func recordPersistenceRecovery(_ message: String, archiveURL: URL) {
    if let existing = persistenceRecoveryNotice, !existing.isEmpty {
      persistenceRecoveryNotice = existing + "\n" + message
    } else {
      persistenceRecoveryNotice = message
    }
    lastPersistenceRecoveryArchivePath = archiveURL.path
  }

  private func shouldRestoreAgentPlan(
    _ plan: AgentPlan?,
    stepExecutions: [AgentPlanStep.ID: AgentPlanStepExecution]
  ) -> Bool {
    guard let plan else { return false }
    let enabledSteps = plan.steps.filter(\.isEnabled)
    guard !enabledSteps.isEmpty else { return false }
    guard !stepExecutions.isEmpty else { return true }
    return enabledSteps.contains { step in
      stepExecutions[step.id]?.status != .succeeded
    }
  }

  private var outputRootReadIsAllowed: Bool {
    if case .blocked = filesystemSafetyPolicy.assessOutputRoot(outputRootPath, inputPaths: inputPaths) {
      return false
    }
    return true
  }

  private func sanitizedAgentPlanForCurrentRegistry(
    _ plan: AgentPlan
  ) -> (plan: AgentPlan, disabledMissing: Int, disabledRestricted: Int, omittedHidden: Int) {
    let capabilitiesByID = Dictionary(uniqueKeysWithValues: capabilities.map { ($0.id, $0) })
    guard !capabilitiesByID.isEmpty else { return (plan, 0, 0, 0) }
    var sanitized = plan
    var disabledMissing = 0
    var disabledRestricted = 0
    var omittedHidden = 0
    sanitized.steps = plan.steps.compactMap { step in
      guard let capability = capabilitiesByID[step.capabilityID] else {
        var disabled = step
        disabled.isEnabled = false
        if !disabled.summary.localizedCaseInsensitiveContains("missing capability") {
          disabled.summary += " Missing capability in current registry."
        }
        disabledMissing += 1
        return disabled
      }
      guard !capability.isMaintainerOnly,
            capability.appReadiness.isPlannerVisible || plan.source == .local else {
        omittedHidden += 1
        return nil
      }
      guard capability.requiresPlannerConfirmation else { return step }
      var restricted = step
      if restricted.isEnabled { disabledRestricted += 1 }
      restricted.isEnabled = false
      if !restricted.summary.localizedCaseInsensitiveContains("enable it explicitly") {
        restricted.summary += " Review this \(capability.workflowMode.rawValue) / \(capability.appReadiness.rawValue) step and enable it explicitly."
      }
      return restricted
    }
    return (sanitized, disabledMissing, disabledRestricted, omittedHidden)
  }

  private func revalidateRestoredAgentPlanIfNeeded() {
    guard let agentPlan else { return }
    let sanitization = sanitizedAgentPlanForCurrentRegistry(agentPlan)
    guard sanitization.plan != agentPlan else { return }
    self.agentPlan = sanitization.plan
    let remainingStepIDs = Set(sanitization.plan.steps.map(\.id))
    agentPlanStepExecutions = agentPlanStepExecutions.filter { remainingStepIDs.contains($0.key) }
    agentAutoRun = false
    agentStatusMessage = "Revalidated restored plan against the installed capability policy; restricted steps require fresh review."
    persistAgentState()
  }

  private func persistAgentState(
    outputRoot: String? = nil, inputs: [String]? = nil, approvedFingerprint: String? = nil
  ) {
    guard outputRootWriteIsApproved(inputPaths: inputs ?? inputPaths, outputRoot: outputRoot,
                                    approvedFingerprint: approvedFingerprint) else { return }
    let url = persistenceDirectory(for: outputRoot ?? outputRootPath).appendingPathComponent("agent_state.json")
    do {
      try agentStateStore.persist(
        snapshot: AgentStateSnapshot(
        agentPlan: agentPlan.map { redactedPlan($0) },
        stepExecutions: Array(agentPlanStepExecutions.values),
        lastWorkflowSummaryPath: lastWorkflowSummaryPath,
        agentStatusMessage: redactSecrets(agentStatusMessage),
        planningEvidence: agentPlan.flatMap(planningEvidence(for:))
        ),
        to: url
      )
    } catch {
      registryError = "Could not save agent state: \(error.localizedDescription)"
    }
  }

  @discardableResult
  private func persistJobHistory(
    outputRoot: String? = nil, inputs: [String]? = nil, approvedFingerprint: String? = nil,
    job: JobRecord? = nil, insertIfMissing: Bool = true
  ) async -> Bool {
    guard outputRootWriteIsApproved(inputPaths: inputs ?? inputPaths, outputRoot: outputRoot,
                                    approvedFingerprint: approvedFingerprint) else {
      jobHistorySaveError = "Could not save job history. Review the output folder in Settings."
      return false
    }
    let url = persistenceDirectory(for: outputRoot ?? outputRootPath).appendingPathComponent("jobs.json")
    let restored = restoredHistoryChanges?.url == url ? restoredHistoryChanges?.changes ?? [] : []
    let id = UUID()
    let precedingWrite = jobHistoryWrite?.task
    let task: Task<Result<Void, Error>, Never> = Task.detached(priority: .userInitiated) {
      _ = await precedingWrite?.value
      return Result {
        let history = JobHistoryStore()
        if let job {
          try history.upsert(job, at: url, insertIfMissing: insertIfMissing, restored: restored)
        } else {
          try history.persist(jobs: [], to: url)
        }
      }
    }
    jobHistoryWrite = (id, task)
    isSavingJobHistory = true
    let result = await task.value
    if jobHistoryWrite?.id == id {
      jobHistoryWrite = nil
      isSavingJobHistory = false
      switch result {
      case .success:
        if restoredHistoryChanges?.url == url { restoredHistoryChanges = nil }
        jobHistorySaveError = nil
      case .failure(let error):
        jobHistorySaveError = "Could not save job history. \(redactSecrets(error.localizedDescription))"
      }
    }
    if case .success = result { return true }
    return false
  }

  private func launchAutomationPlanWithRestrictedStepsEnabledIfNeeded(_ plan: AgentPlan) -> AgentPlan {
    guard enableRestrictedStepsForLaunchAutomation else { return plan }
    let capabilitiesByID = Dictionary(uniqueKeysWithValues: capabilities.map { ($0.id, $0) })
    var updatedPlan = plan
    updatedPlan.steps = plan.steps.map { step in
      guard let capability = capabilitiesByID[step.capabilityID],
            !capability.isMaintainerOnly,
            capability.appReadiness.isPlannerVisible || plan.source == .local else { return step }
      var enabledStep = step
      enabledStep.isEnabled = true
      return enabledStep
    }
    return updatedPlan
  }

  private func openTextDocument(_ url: URL) {
    let textEditURL = URL(fileURLWithPath: "/System/Applications/TextEdit.app", isDirectory: true)
    let configuration = NSWorkspace.OpenConfiguration()
    if FileManager.default.fileExists(atPath: textEditURL.path) {
      NSWorkspace.shared.open([url], withApplicationAt: textEditURL, configuration: configuration) { _, error in
        if error != nil {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        }
      }
    } else {
      NSWorkspace.shared.activateFileViewerSelecting([url])
    }
  }

  private func answerChatPrompt(_ prompt: String) async -> String {
    loadSavedSecretIfNeeded(for: aiProvider)
    let trimmedKey = selectedAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    if selectedAIIsConfigured {
      do {
        let outboundHistory = agentChatMessages.dropLast().suffix(12).map { message in
          AgentChatMessage(
            id: message.id,
            role: message.role,
            text: redactingConfiguredCloudSecrets(in: message.text),
            createdAt: message.createdAt
          )
        }
        return try await cloudAIClient.respond(
          prompt: redactingConfiguredCloudSecrets(in: prompt),
          history: outboundHistory,
          inputPaths: inputPaths,
          workflowRecoveryContext: workflowRecoveryPromptContext()
            .map { redactingConfiguredCloudSecrets(in: $0) },
          attachmentContextMode: effectiveAttachmentContextMode,
          provider: aiProvider,
          apiKey: trimmedKey,
          model: selectedAIModel,
          baseURL: selectedAIBaseURL
        )
      } catch {
        let providerError = "\(aiProvider.title) chat failed: \(aiConnectionService.failureMessage(error, request: aiConnectionRequest(for: aiProvider)))"
        return "\(providerError)\n\nCodex was not run automatically. Switch Mode to Codex and press Send only if you want to spend Codex usage on this prompt."
      }
    }

    return "I can plan and run local workflows without a cloud API key. Choose Ollama for local AI chat, add a cloud key only if you want one, or switch Mode to Codex explicitly for coding-agent tasks."
  }

  private func workflowRecoveryPromptContext() -> String? {
    guard let recovery = workflowRecoveryState else { return nil }
    let stoppedJob = recovery.stoppedJobID.flatMap { jobID in
      jobs.first { $0.id == jobID }
    }
    return agentRoutingService.workflowRecoveryPromptContext(
      recovery: recovery,
      stoppedJob: stoppedJob,
      lastWorkflowSummaryPath: lastWorkflowSummaryPath,
      attachmentContextMode: effectiveAttachmentContextMode,
      redact: redactSecrets
    )
  }

  private func nonEmpty(_ value: String, fallback: String) -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? fallback : value
  }

  private static func sanitizedCodexSandboxMode(_ value: String) -> String {
    value == "workspace-write" ? "workspace-write" : "read-only"
  }

  private func runCodexPrompt(_ prompt: String) async -> String {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else {
      return agentStatusMessage
    }
    guard !isPreparingToQuit, !isRunningCodexBridge, !hasActiveJob, !isRunningAgentWorkflow, !isPullingOllamaModel else {
      return "A Scientific Workbench operation is already active. Cancel it or wait for it to finish."
    }
    isCancellationRequested = false
    isRunningCodexBridge = true
    agentStatusMessage = "Running Codex bridge. This can take a few minutes and does not create Jobs until it returns."
    persistSettings()
    try? FileManager.default.createDirectory(
      atPath: outputRootPath,
      withIntermediateDirectories: true
    )
    let task = Task {
      try await CodexBridge(executablePath: codexExecutablePath, runner: supportRunner).run(
        prompt: prompt,
        inputPaths: inputPaths,
        outputRootPath: outputRootPath,
        sandboxMode: codexSandboxMode
      )
    }
    codexBridgeTask = task
    defer {
      codexBridgeTask = nil
      isRunningCodexBridge = false
      isCancellationRequested = false
    }
    do {
      let response = try await task.value
      agentStatusMessage = "Codex bridge finished."
      return response
    } catch {
      agentStatusMessage = (error is CancellationError || isCodexBridgeCancellation(error))
        ? "Codex bridge cancelled."
        : "Codex bridge failed."
      return redactSecrets(error.localizedDescription)
    }
  }

  private func isOllamaCancellation(_ error: Error) -> Bool {
    if case .cancelled? = error as? OllamaSetupError {
      return true
    }
    return false
  }

  private func isCodexBridgeCancellation(_ error: Error) -> Bool {
    if case .cancelled? = error as? CodexBridgeError {
      return true
    }
    return false
  }

  private func resolveAgentRawArguments(
    _ rawArguments: String,
    runDirectory: String?,
    previousRunDirectory: String?,
    completedRunDirectories: [String: String] = [:],
    inputPathsOverride: [String]? = nil,
    outputRootPathOverride: String? = nil
  ) -> String {
    guard !rawArguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return rawArguments
    }

    let requestOutputRootPath = outputRootPathOverride ?? outputRootPath
    let currentRun = runDirectory ?? requestOutputRootPath
    var replacements: [String: String] = [
      "{outputRoot}": requestOutputRootPath,
      "{runDirectory}": currentRun,
      "{artifactsDir}": URL(fileURLWithPath: currentRun).appendingPathComponent("artifacts").path,
      "{summaryJson}": URL(fileURLWithPath: currentRun).appendingPathComponent("summary.json").path,
      "{manifestJson}": URL(fileURLWithPath: currentRun).appendingPathComponent("manifest.json").path
    ]

    if let previousRunDirectory {
      replacements["{previousRunDirectory}"] = previousRunDirectory
      replacements["{previousArtifactsDir}"] = URL(fileURLWithPath: previousRunDirectory)
        .appendingPathComponent("artifacts")
        .path
      replacements["{previousSummaryJson}"] = URL(fileURLWithPath: previousRunDirectory)
        .appendingPathComponent("summary.json")
        .path
      replacements["{previousManifestJson}"] = URL(fileURLWithPath: previousRunDirectory)
        .appendingPathComponent("manifest.json")
        .path
    }

    for (index, inputPath) in (inputPathsOverride ?? inputPaths).enumerated() {
      replacements["{input\(index)}"] = inputPath
    }

    for (token, completedRunDirectory) in completedRunDirectories {
      replacements["{runDirectory:\(token)}"] = completedRunDirectory
      replacements["{artifactsDir:\(token)}"] = URL(fileURLWithPath: completedRunDirectory)
        .appendingPathComponent("artifacts")
        .path
      replacements["{summaryJson:\(token)}"] = URL(fileURLWithPath: completedRunDirectory)
        .appendingPathComponent("summary.json")
        .path
      replacements["{manifestJson:\(token)}"] = URL(fileURLWithPath: completedRunDirectory)
        .appendingPathComponent("manifest.json")
        .path
    }

    return replacements
      .sorted { $0.key.count > $1.key.count }
      .reduce(rawArguments) { partial, pair in
        partial.replacingOccurrences(of: pair.key, with: ShellWords.quote(pair.value))
      }
  }

  private func supportBundlePayload(generatedAt: Date) -> SupportBundlePayload {
    SupportBundlePayload(
      version: 1,
      generatedAt: generatedAt,
      appName: "Scientific Workbench",
      skillRootPath: redactSecrets(skillRootPath),
      outputRootPath: redactSecrets(outputRootPath),
      pythonExecutable: redactSecrets(pythonExecutable),
      selectedSection: selectedSection,
      aiProvider: aiProvider,
      aiModel: selectedAIModel,
      cloudAttachmentContextMode: cloudAttachmentContextMode,
      agentMode: agentMode,
      agentAutoRun: agentAutoRun,
      agentStatusMessage: redactSecrets(agentStatusMessage),
      inputPaths: inputPaths.map(redactSecrets),
      setupChecklistItems: setupChecklistItems.map(redactedChecklistItem),
      setupRecoveryState: setupRecoveryState.map(redactedSetupRecoveryState),
      environmentStatus: redactedEnvironmentStatus(environmentStatus),
      ollamaSetupStatus: redactedOllamaSetupStatus(ollamaSetupStatus),
      aiConnectionStatuses: Dictionary(
        uniqueKeysWithValues: aiConnectionStatuses.map { provider, status in
          (provider.rawValue, redactedAIConnectionStatus(status))
        }
      ),
      capabilityCounts: [
        "all": capabilities.count,
        "user_facing": userCapabilities.count,
        "maintainer_only": maintainerCapabilities.count
      ],
      agentPlan: agentPlan.map(redactedPlan),
      stepExecutions: agentPlanStepExecutions.values
        .sorted { ($0.finishedAt ?? .distantPast) < ($1.finishedAt ?? .distantPast) }
        .map(redactedStepExecution),
      workflowRecoveryState: workflowRecoveryState.map(redactedWorkflowRecoveryState),
      jobs: jobs.prefix(50).map(redactedJob),
      recentMessages: agentChatMessages.suffix(20).map(redactedChatMessage),
      lastWorkflowSummaryPath: lastWorkflowSummaryPath.map(redactSecrets),
      lastExportedPlanPath: lastExportedPlanPath.map(redactSecrets)
    )
  }

  private func redactedChecklistItem(_ item: SetupChecklistItem) -> SetupChecklistItem {
    SetupChecklistItem(
      id: item.id,
      title: redactSecrets(item.title),
      detail: redactSecrets(item.detail),
      state: item.state,
      systemImage: item.systemImage,
      isRequired: item.isRequired
    )
  }

  private func redactedSetupRecoveryState(_ recovery: SetupRecoveryState) -> SetupRecoveryState {
    SetupRecoveryState(
      title: redactSecrets(recovery.title),
      detail: redactSecrets(recovery.detail),
      blockingItemIDs: recovery.blockingItemIDs.map(redactSecrets),
      recommendedActions: recovery.recommendedActions.map(redactSecrets)
    )
  }

  private func redactedEnvironmentStatus(_ status: EnvironmentStatus) -> EnvironmentStatus {
    EnvironmentStatus(
      status: redactSecrets(status.status),
      skillRoot: redactSecrets(status.skillRoot),
      datanalysisPython: status.datanalysisPython.map(redactSecrets),
      datanalysisRoot: status.datanalysisRoot.map(redactSecrets),
      details: redactSecrets(status.details),
      warnings: status.warnings.map(redactSecrets),
      refreshedAt: status.refreshedAt
    )
  }

  private func redactedOllamaSetupStatus(_ status: OllamaSetupStatus) -> OllamaSetupStatus {
    OllamaSetupStatus(
      cliPath: status.cliPath.map(redactSecrets),
      serverReachable: status.serverReachable,
      installedModels: status.installedModels.map(redactSecrets),
      targetModel: redactSecrets(status.targetModel),
      message: redactSecrets(status.message),
      checkedAt: status.checkedAt
    )
  }

  private func redactedAIConnectionStatus(_ status: AIConnectionStatus) -> AIConnectionStatus {
    AIConnectionStatus(
      state: status.state,
      message: redactSecrets(status.message),
      checkedAt: status.checkedAt
    )
  }

  private func redactedWorkflowRecoveryState(_ recovery: WorkflowRecoveryState) -> WorkflowRecoveryState {
    WorkflowRecoveryState(
      id: recovery.id,
      completedCount: recovery.completedCount,
      totalCount: recovery.totalCount,
      resumeStepIndex: recovery.resumeStepIndex,
      resumeStepCapabilityID: redactSecrets(recovery.resumeStepCapabilityID),
      resumeStepSummary: redactSecrets(recovery.resumeStepSummary),
      stoppedStatus: recovery.stoppedStatus,
      stoppedJobID: recovery.stoppedJobID,
      stoppedJobLabel: recovery.stoppedJobLabel.map(redactSecrets),
      recoveryAdvice: recovery.recoveryAdvice.map(redactSecrets),
      canResume: recovery.canResume
    )
  }

  private func redactedStepExecution(_ execution: AgentPlanStepExecution) -> AgentPlanStepExecution {
    AgentPlanStepExecution(
      id: execution.id,
      stepID: execution.stepID,
      capabilityID: redactSecrets(execution.capabilityID),
      jobID: execution.jobID,
      status: execution.status,
      runDirectory: redactSecrets(execution.runDirectory),
      finishedAt: execution.finishedAt
    )
  }

  private func redactedChatMessage(_ message: AgentChatMessage) -> AgentChatMessage {
    AgentChatMessage(
      id: message.id,
      role: message.role,
      text: redactSecrets(message.text),
      createdAt: message.createdAt
    )
  }

  private func redactedArtifact(_ artifact: Artifact) -> Artifact {
    Artifact(
      id: artifact.id,
      path: redactSecrets(artifact.path),
      relativePath: redactSecrets(artifact.relativePath),
      byteCount: artifact.byteCount,
      artifactType: artifact.artifactType,
      label: artifact.label.map(redactSecrets),
      primary: artifact.primary
    )
  }

  private func redactedJob(_ job: JobRecord) -> JobRecord {
    var job = job
    job.requestInputPaths = job.requestInputPaths.map(redactSecrets)
    job.requestRawArguments = redactSecrets(job.requestRawArguments)
    job.command = redactSecrets(job.command)
    job.stdout = redactSecrets(job.stdout)
    job.stderr = redactSecrets(job.stderr)
    job.runDirectory = redactSecrets(job.runDirectory)
    job.artifacts = job.artifacts.map(redactedArtifact)
    job.parsedTool = job.parsedTool.map(redactSecrets)
    job.parsedStatus = job.parsedStatus.map(redactSecrets)
    job.message = job.message.map(redactSecrets)
    job.contractVersion = job.contractVersion.map(redactSecrets)
    job.appStatus = job.appStatus.map(redactSecrets)
    job.shortSummary = job.shortSummary.map(redactSecrets)
    job.severity = job.severity.map(redactSecrets)
    job.originalModified = job.originalModified.map(redactSecrets)
    job.warnings = job.warnings.map(redactSecrets)
    job.structuredErrors = job.structuredErrors.map {
      JobStructuredError(
        kind: redactSecrets($0.kind),
        message: redactSecrets($0.message),
        recoveryHint: $0.recoveryHint.map(redactSecrets)
      )
    }
    job.nextActions = job.nextActions.map {
      JobNextAction(
        label: redactSecrets($0.label),
        kind: $0.kind.map(redactSecrets),
        priority: $0.priority.map(redactSecrets)
      )
    }
    job.previewArtifactTypes = job.previewArtifactTypes.map(redactSecrets)
    job.tags = job.tags.map(redactSecrets)
    return job
  }

  private func writeLaunchTranscript(to path: String) {
    guard let destination = approvedLaunchTranscriptDestination(path) else { return }
    do {
      try launchTranscriptService.write(
        to: destination.path,
        snapshot: LaunchTranscriptSnapshot(
          generatedAt: Date(),
          inputPaths: inputPaths,
          outputRootPath: outputRootPath,
          agentMode: agentMode,
          aiProvider: aiProvider,
          aiModel: selectedAIModel,
          aiBaseURL: selectedAIBaseURL,
          autoRun: agentAutoRun,
          status: agentStatusMessage,
          setupChecklistItems: setupChecklistItems,
          setupRecoveryState: setupRecoveryState,
          agentPlan: agentPlan,
          messages: agentChatMessages,
          jobs: jobs
        ),
        redact: redactSecrets
      )
    } catch {
      agentStatusMessage = "Could not write launch transcript: \(error.localizedDescription)"
    }
  }

  private func approvedLaunchTranscriptDestination(_ path: String) -> URL? {
    guard ensureOutputRootWriteApproved(inputPaths: inputPaths) else { return nil }
    let destination = canonicalFilesystemURL(path)
    let outputRoot = canonicalFilesystemURL(outputRootPath)
    guard destination.deletingLastPathComponent().path == outputRoot.path else {
      agentStatusMessage = "Launch transcript blocked: choose a new file directly inside the output root."
      return nil
    }
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      agentStatusMessage = "Launch transcript blocked: the destination already exists and will not be overwritten."
      return nil
    }
    for inputPath in inputPaths {
      let input = canonicalFilesystemURL(inputPath)
      if filesystemURL(input, contains: destination) || filesystemURL(destination, contains: input) {
        agentStatusMessage = "Launch transcript blocked: the destination overlaps an attached input."
        return nil
      }
    }

    switch filesystemSafetyPolicy.assessOutputRoot(
      destination.deletingLastPathComponent().path,
      inputPaths: []
    ) {
    case .safe:
      return destination
    case .requiresConfirmation(let reason):
      guard outputRootRiskApprovalIsCurrent(inputPaths: inputPaths) else {
        agentStatusMessage = "Launch transcript blocked until you confirm the path in Settings: \(reason)"
        return nil
      }
      return destination
    case .blocked(let reason):
      agentStatusMessage = "Unsafe launch transcript destination: \(reason)"
      return nil
    }
  }

  private func approvedExportDestination(_ path: String) -> URL? {
    let destination = canonicalFilesystemURL(path)
    let outputRoot = canonicalFilesystemURL(outputRootPath)
    guard destination.path != outputRoot.path, filesystemURL(outputRoot, contains: destination) else {
      agentStatusMessage = "Export blocked: choose a new file inside the configured output root."
      return nil
    }
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      agentStatusMessage = "Export blocked: the destination already exists and will not be overwritten."
      return nil
    }
    for inputPath in inputPaths {
      let input = canonicalFilesystemURL(inputPath)
      if filesystemURL(input, contains: destination) || filesystemURL(destination, contains: input) {
        agentStatusMessage = "Export blocked: the destination overlaps an attached input."
        return nil
      }
    }
    return destination
  }

  private func canonicalFilesystemURL(_ path: String) -> URL {
    FilesystemPath.canonicalURL(path)
  }

  private func filesystemURL(_ parent: URL, contains child: URL) -> Bool {
    if parent.path == child.path { return true }
    let prefix = parent.path == "/" ? "/" : parent.path + "/"
    return child.path.hasPrefix(prefix)
  }

  @discardableResult
  func writeWorkflowSummary(
    plan: AgentPlan,
    enabledSteps: [AgentPlanStep],
    jobIDs: [UUID],
    status: String,
    startedAt: Date,
    finishedAt: Date,
    inputPathsOverride: [String]? = nil,
    outputRootPathOverride: String? = nil,
    approvedFingerprint: String? = nil,
    workflowExecutionID: UUID? = nil
  ) -> String? {
    let summaryInputPaths = inputPathsOverride ?? inputPaths
    let summaryOutputRootPath = outputRootPathOverride ?? outputRootPath
    guard ensureOutputRootWriteApproved(inputPaths: summaryInputPaths, outputRootPathOverride: summaryOutputRootPath,
                                        approvedFingerprint: approvedFingerprint) else { return nil }
    do {
      let fileURL = try workflowSummaryService.write(
        request: WorkflowSummaryRequest(
          plan: plan,
          enabledSteps: enabledSteps,
          jobs: jobs,
          jobIDs: jobIDs,
          inputPaths: summaryInputPaths,
          outputRootPath: summaryOutputRootPath,
          status: status,
          startedAt: startedAt,
          finishedAt: finishedAt,
          stepExecutions: Array(agentPlanStepExecutions.values),
          workflowExecutionID: workflowExecutionID
        ),
        redact: redactSecrets
      )
      lastWorkflowSummaryPath = fileURL.path
      return fileURL.path
    } catch {
      agentStatusMessage = "Could not write workflow summary: \(error.localizedDescription)"
      return nil
    }
  }

  private var configuredSecrets: [String] {
    environmentSecretsForRedaction + [
      openAIAPIKey,
      grokAPIKey,
      geminiAPIKey
    ]
  }

  private func redactSecrets(_ text: String) -> String {
    SecretsRedactor.redact(text, secrets: configuredSecrets)
  }

  private func redactingConfiguredCloudSecrets(in text: String) -> String {
    let normalizedSecrets = configuredSecrets
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .sorted { lhs, rhs in
        if lhs.count != rhs.count { return lhs.count > rhs.count }
        return lhs < rhs
      }
    return normalizedSecrets.reduce(text) { partiallyRedacted, secret in
      partiallyRedacted.replacingOccurrences(of: secret, with: "[REDACTED]")
    }
  }

  private func loadSavedSecretIfNeeded(for provider: AIProvider) {
    guard provider.requiresAPIKey else { return }
    guard !editedCredentialProviders.contains(provider) else { return }
    guard apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    switch provider {
    case .ollama:
      break
    case .openAI:
      openAIAPIKey = credentialStore.readKey(for: .openAI)
    case .grok:
      grokAPIKey = credentialStore.readKey(for: .grok)
    case .gemini:
      geminiAPIKey = credentialStore.readKey(for: .gemini)
    }
  }

  private func invalidateAIConnectionStatus(for provider: AIProvider) {
    aiConnectionStatuses[provider] = .unknown
  }

  private func aiConnectionRequest(for provider: AIProvider) -> AIConnectionRequest {
    AIConnectionRequest(
      provider: provider,
      apiKey: apiKey(for: provider),
      model: model(for: provider),
      baseURL: baseURL(for: provider),
      secretsToRedact: configuredSecrets
    )
  }

  private func redactedPlan(_ plan: AgentPlan) -> AgentPlan {
    var plan = plan
    plan.title = redactSecrets(plan.title)
    plan.rationale = redactSecrets(plan.rationale)
    plan.steps = plan.steps.map { step in
      var step = step
      step.summary = redactSecrets(step.summary)
      step.rawArguments = redactSecrets(step.rawArguments)
      return step
    }
    return plan
  }

  private func deduplicatedPersistedPlan(
    _ source: AgentPlan
  ) -> (plan: AgentPlan, removed: Int) {
    var plan = source
    var seen: Set<AgentPlanStep.ID> = []
    var removed = 0
    plan.steps = source.steps.filter { step in
      let inserted = seen.insert(step.id).inserted
      if !inserted { removed += 1 }
      return inserted
    }
    return (plan, removed)
  }
}

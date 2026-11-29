import Foundation
@testable import ScientificWorkbench
import Testing

extension ScientificWorkbenchTests {
  @Test
  func launchAutomationParsesAgentArguments() {
    let options = LaunchAutomationOptions.parse([
      "Scientific Workbench",
      "--agent-input", "~/Desktop/DOCUS",
      "--agent-mode", "codex",
      "--agent-auto-run",
      "--agent-output-root", "/tmp/sw",
      "--agent-codex-sandbox", "workspace-write",
      "--agent-ai-provider", "gemini",
      "--agent-ai-model", "gemini-2.5-pro",
      "--agent-ai-base-url", "http://localhost:11434",
      "--agent-local-planner",
      "--agent-enable-restricted-steps",
      "--agent-prompt", "Haz la practica",
      "--agent-transcript-json", "/tmp/sw/transcript.json",
      "--agent-isolated-session",
      "--agent-exit-after-run"
    ])

    #expect(options.inputPaths.first?.hasSuffix("/Desktop/DOCUS") == true)
    #expect(options.mode == .codex)
    #expect(options.autoRun == true)
    #expect(options.outputRootPath == "/tmp/sw")
    #expect(options.codexSandboxMode == "workspace-write")
    #expect(options.aiProvider == .gemini)
    #expect(options.aiModel == "gemini-2.5-pro")
    #expect(options.aiBaseURL == "http://localhost:11434")
    #expect(options.forceLocalPlanner == true)
    #expect(options.enableRestrictedSteps == true)
    #expect(options.prompt == "Haz la practica")
    #expect(options.transcriptPath == "/tmp/sw/transcript.json")
    #expect(options.isolatedSession == true)
    #expect(options.exitAfterRun == true)
  }

  @Test
  @MainActor
  func persistentAcceptanceSessionKeepsPreferencesSeparateAcrossLaunches() throws {
    let sessionName = "P004_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    let suiteName = LaunchSessionStoreFactory.preferencesSuite(for: sessionName)
    defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

    let outputRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("Scientific-Workbench-Acceptance-\(UUID().uuidString)", isDirectory: true)
    let acceptanceRoot = outputRoot.appendingPathComponent("acceptance-sessions")
    let exampleRoot = LaunchSessionStoreFactory.sessionDirectory(for: sessionName, under: acceptanceRoot)
      .appendingPathComponent("examples", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: outputRoot)
    }
    let previousStandardRoot = UserDefaults.standard.string(forKey: "outputRootPath")
    var options = LaunchAutomationOptions.parse([
      "Scientific Workbench",
      "--agent-persistent-isolated-session", sessionName,
      "--agent-output-root", outputRoot.path,
      "--agent-skill-root", "/tmp/bundled-skills/scientific-data-analysis",
      "--agent-python-executable", "/tmp/datanalysis/bin/python"
    ])

    #expect(options.persistentIsolatedSessionName == sessionName)
    #expect(options.skillRootPath == "/tmp/bundled-skills/scientific-data-analysis")
    #expect(options.pythonExecutable == "/tmp/datanalysis/bin/python")
    #expect(LaunchAutomationOptions.parse([
      "Scientific Workbench", "--agent-persistent-isolated-session"
    ]).persistentIsolatedSessionName == "")

    let separateOutput = outputRoot.appendingPathComponent("outputs", isDirectory: true)
    options.outputRootPath = separateOutput.path
    let firstStore = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptanceRoot)
    #expect(firstStore.outputRootPath == separateOutput.path)
    #expect(firstStore.skillRootPath == options.skillRootPath)
    #expect(firstStore.pythonExecutable == options.pythonExecutable)
    #expect(firstStore.aiProvider == .ollama)
    #expect(firstStore.persistSettings())
    firstStore.capabilities = [CapabilityEntry(
      id: "profile_table",
      label: "Table profile",
      script: "scripts/profile_table.py",
      visibleBlock: "tables",
      kind: "golden_path",
      supportLevel: "stable",
      platform: "portable",
      requiresDatanalysis: false,
      preflightMode: "none",
      smokeTier: "core",
      shortDescription: "Inspect tables."
    )]
    firstStore.prepareFirstRunExample(.table)
    let prepared = try #require(firstStore.preparedFirstRunExample)
    #expect(firstStore.firstRunExampleError == nil)
    #expect(prepared.directory.deletingLastPathComponent() == exampleRoot)
    #expect(prepared.inputPaths.allSatisfy { $0.hasPrefix(exampleRoot.path + "/") })

    let normalHistory = separateOutput.appendingPathComponent(".scientificworkbench/jobs.json")
    let namedHistory = exampleRoot.deletingLastPathComponent().appendingPathComponent("state/jobs.json")
    var normalJob = JobRecord(capability: sampleCapability(), runDirectory: separateOutput.path + "/normal")
    normalJob.status = .succeeded
    var namedJob = JobRecord(capability: sampleCapability(), runDirectory: separateOutput.path + "/named")
    namedJob.status = .succeeded
    try JobHistoryStore().persist(jobs: [normalJob], to: normalHistory)
    try JobHistoryStore().persist(jobs: [namedJob], to: namedHistory)
    let original = try Data(contentsOf: normalHistory)
    let changedOutput = outputRoot.appendingPathComponent("new-outputs", isDirectory: true)
    firstStore.outputRootPath = changedOutput.path
    #expect(firstStore.persistSettings())
    #expect(firstStore.credentialsAreSessionOnly)

    let secondStore = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptanceRoot)
    #expect(secondStore.outputRootPath == changedOutput.path)
    #expect(secondStore.jobs.map(\.id) == [namedJob.id])
    #expect(secondStore.skillRootPath == options.skillRootPath)
    #expect(secondStore.pythonExecutable == options.pythonExecutable)
    #expect(UserDefaults.standard.string(forKey: "outputRootPath") == previousStandardRoot)
    let anotherName = sessionName.lowercased()
    defer {
      let otherSuite = LaunchSessionStoreFactory.preferencesSuite(for: anotherName)
      UserDefaults(suiteName: otherSuite)?.removePersistentDomain(forName: otherSuite)
    }
    options.persistentIsolatedSessionName = anotherName
    let thirdStore = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptanceRoot)
    #expect(thirdStore.jobs.isEmpty)
    #expect(thirdStore.outputRootPath == separateOutput.path)
    let otherState = LaunchSessionStoreFactory.sessionDirectory(for: anotherName, under: acceptanceRoot)
      .appendingPathComponent("state/jobs.json")
    try JobHistoryStore().persist(jobs: [normalJob], to: otherState)
    let reopenedOther = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptanceRoot)
    #expect(reopenedOther.jobs.map(\.id) == [normalJob.id])
    #expect(try Data(contentsOf: normalHistory) == original)
  }

  @Test
  @MainActor
  func explicitAcceptanceImportRestoresLegacyHistoryAndUnfinishedWorkflow() throws {
    let root = try makeScenarioFixture(name: "acceptance-legacy-import", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let legacy = root.appendingPathComponent("reviewed-state")
    let acceptance = root.appendingPathComponent("new-sessions")
    let output = root.appendingPathComponent("outputs")
    let historyURL = legacy.appendingPathComponent("jobs.json")
    let agentURL = legacy.appendingPathComponent("agent_state.json")
    let capability = sampleCapability()
    let steps = ["Finished", "Pending"].map {
      AgentPlanStep(capabilityID: capability.id, summary: $0, rawArguments: "", usesInputs: false, usesPreviousOutput: false)
    }
    let plan = AgentPlan(title: "Legacy session plan", rationale: "Resume", steps: steps, source: .local)
    var job = JobRecord(capability: capability, runDirectory: output.appendingPathComponent("run").path)
    job.status = .succeeded
    let execution = AgentPlanStepExecution(stepID: steps[0].id, capabilityID: capability.id, jobID: job.id,
                                            status: .succeeded, runDirectory: job.runDirectory, finishedAt: nil)
    try JobHistoryStore().persist(jobs: [job], to: historyURL)
    try AgentStateStore().persist(snapshot: .init(agentPlan: plan, stepExecutions: [execution],
      lastWorkflowSummaryPath: nil, agentStatusMessage: "Resume"), to: agentURL)
    let originalHistory = try Data(contentsOf: historyURL)
    let originalState = try Data(contentsOf: agentURL)
    let name = "Legacy_\(UUID().uuidString)"
    let suite = LaunchSessionStoreFactory.preferencesSuite(for: name)
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    var options = LaunchAutomationOptions.parse([
      "Scientific Workbench", "--agent-persistent-isolated-session", name,
      "--agent-output-root", output.path, "--agent-skill-root", root.path,
      "--agent-python-executable", "/usr/bin/python3",
      "--agent-import-legacy-session-state", legacy.path
    ])
    let store = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptance)
    #expect(store.jobs.map(\.id) == [job.id])
    #expect(store.agentPlan?.id == plan.id)
    #expect(store.agentPlanStepExecutions[steps[0].id]?.jobID == job.id)
    #expect(store.agentPlanStepExecutions[steps[1].id] == nil)
    #expect(throws: LaunchSessionStoreFactory.InvalidSession.self) {
      try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptance)
    }
    options.legacySessionStateDirectory = nil
    let reopened = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptance)
    #expect(reopened.agentPlan?.id == plan.id)
    #expect(try Data(contentsOf: historyURL) == originalHistory)
    #expect(try Data(contentsOf: agentURL) == originalState)
  }

  @Test
  @MainActor
  func hashedLegacySessionNameCannotSupplyCurrentSessionState() throws {
    let root = try makeScenarioFixture(name: "literal-legacy-session-hash", files: [:])
    defer { try? FileManager.default.removeItem(at: root) }
    let name = "Analysis_\(UUID().uuidString)"
    let literalLegacyName = LaunchSessionStoreFactory.sessionIdentifier(for: name)
    let oldSuite = "com.interemi.scientific-workbench.acceptance.\(literalLegacyName)"
    let legacyDefaults = try #require(UserDefaults(suiteName: oldSuite))
    let currentSuite = LaunchSessionStoreFactory.preferencesSuite(for: name)
    defer {
      legacyDefaults.removePersistentDomain(forName: oldSuite)
      UserDefaults(suiteName: currentSuite)?.removePersistentDomain(forName: currentSuite)
    }
    let differentOutput = root.appendingPathComponent("Legacy output")
    legacyDefaults.set(differentOutput.path, forKey: "outputRootPath")
    let acceptance = root.appendingPathComponent("sessions")
    let legacy = acceptance.appendingPathComponent(literalLegacyName).appendingPathComponent("state/jobs.json")
    var job = JobRecord(capability: sampleCapability(), runDirectory: differentOutput.path)
    job.status = .succeeded
    try JobHistoryStore().persist(jobs: [job], to: legacy)
    let original = try Data(contentsOf: legacy)
    let desiredOutput = root.appendingPathComponent("Current output")
    let options = LaunchAutomationOptions.parse([
      "Scientific Workbench", "--agent-persistent-isolated-session", name,
      "--agent-output-root", desiredOutput.path, "--agent-skill-root", root.path,
      "--agent-python-executable", "/usr/bin/python3",
    ])
    let reopened = try LaunchSessionStoreFactory.makeStore(options: options, acceptanceRoot: acceptance)
    #expect(reopened.outputRootPath == desiredOutput.path)
    #expect(reopened.jobs.isEmpty)
    #expect(reopened.persistenceRecoveryNotice?.contains("reviewed copy") == true)
    #expect(try Data(contentsOf: legacy) == original)
    #expect(legacyDefaults.string(forKey: "outputRootPath") == differentOutput.path)
  }

  @Test
  @MainActor
  func launchAutomationWritesStructuredPlanTranscriptWithFormalSkillRouter() async throws {
    let defaults = UserDefaults(suiteName: "Scientific-Workbench-Tests-\(UUID().uuidString)")!
    let root = try makeScenarioFixture(
      name: "headless-mixed",
      files: [
        "image.fits": "SIMPLE  =                    T",
        "table.csv": "x,y\n1,2\n",
        "notes.pdf": "%PDF-1.4\n"
      ]
    )
    let outputRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("Scientific-Workbench-Headless-\(UUID().uuidString)", isDirectory: true)
    let transcriptURL = outputRoot.appendingPathComponent("transcript.json")
    defer {
      try? FileManager.default.removeItem(at: root)
      try? FileManager.default.removeItem(at: outputRoot)
    }

    let store = WorkbenchStore(loadSecrets: false, defaults: defaults)
    store.capabilities = try CapabilityRegistryLoader().load(skillRoot: DefaultPaths.motherSkillRoot)

    await store.runLaunchAutomation(LaunchAutomationOptions(
      inputPaths: [root.path],
      prompt: "Analyze this non-DOCUS folder safely.",
      mode: .workflow,
      autoRun: false,
      outputRootPath: outputRoot.path,
      codexSandboxMode: nil,
      aiProvider: .openAI,
      aiModel: nil,
      aiBaseURL: nil,
      forceLocalPlanner: true,
      transcriptPath: transcriptURL.path,
      exitAfterRun: false
    ))

    let data = try Data(contentsOf: transcriptURL)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let checklist = try #require(object["setup_checklist"] as? [[String: Any]])
    let plan = try #require(object["agent_plan"] as? [String: Any])
    let estimate = try #require(plan["estimate"] as? [String: Any])
    let steps = try #require(plan["steps"] as? [[String: Any]])
    let ids = steps.compactMap { $0["capability_id"] as? String }
    let checklistIDs = checklist.compactMap { $0["id"] as? String }

    #expect(checklistIDs.contains("environment"))
    #expect(checklistIDs.contains("capabilities"))
    #expect(checklistIDs.contains("output_root"))
    #expect(checklistIDs.contains("local_ai"))
    #expect(checklist.allSatisfy { $0["state"] is String })
    if object["setup_recovery"] is [String: Any] {
      let recovery = try #require(object["setup_recovery"] as? [String: Any])
      let actions = try #require(recovery["recommended_actions"] as? [String])
      #expect(actions.isEmpty == false)
    }
    #expect(plan["source"] as? String == "skillRouter")
    #expect((estimate["enabled_step_count"] as? Int) == steps.count)
    #expect(steps.allSatisfy { $0["raw_arguments"] is String })
    #expect(ids.contains("document_intake_workbench"))
    #expect(ids.contains("cross_domain_data_workbench"))
    #expect(ids.contains("datanalysis_env.status"))
  }

  @Test
  func launchTranscriptServiceWritesByteStableCodableJSONContract() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("Scientific-Workbench-Transcript-\(UUID().uuidString)", isDirectory: true)
    let transcriptURL = root.appendingPathComponent("transcript.json")
    defer { try? FileManager.default.removeItem(at: root) }

    let snapshot = LaunchTranscriptSnapshot(
      generatedAt: Date(timeIntervalSince1970: 1_000),
      inputPaths: ["/tmp/secret-token/input.csv"],
      outputRootPath: "/tmp/output",
      agentMode: .workflow,
      aiProvider: .openAI,
      aiModel: "gpt-test",
      aiBaseURL: nil,
      autoRun: false,
      status: "Ready secret-token",
      setupChecklistItems: [
        SetupChecklistItem(
          id: "environment",
          title: "Scientific environment",
          detail: "Everything secret-token",
          state: .ready,
          systemImage: "checkmark.seal",
          isRequired: true
        )
      ],
      setupRecoveryState: nil,
      agentPlan: nil,
      messages: [
        AgentChatMessage(
          role: .user,
          text: "Prompt secret-token",
          createdAt: Date(timeIntervalSince1970: 1_100)
        )
      ],
      jobs: []
    )

    try LaunchTranscriptService().write(
      to: transcriptURL.path,
      snapshot: snapshot,
      redact: { $0.replacingOccurrences(of: "secret-token", with: "[REDACTED]") }
    )

    let json = try String(contentsOf: transcriptURL, encoding: .utf8)
    let expected = #"""
{
  "agent_mode" : "workflow",
  "agent_plan" : null,
  "ai_base_url" : null,
  "ai_model" : "gpt-test",
  "ai_provider" : "openAI",
  "auto_run" : false,
  "generated_at" : "1970-01-01T00:16:40Z",
  "input_paths" : [
    "\/tmp\/[REDACTED]\/input.csv"
  ],
  "jobs" : [

  ],
  "messages" : [
    {
      "created_at" : "1970-01-01T00:18:20Z",
      "role" : "user",
      "text" : "Prompt [REDACTED]"
    }
  ],
  "output_root" : "\/tmp\/output",
  "setup_checklist" : [
    {
      "badge" : "ok",
      "detail" : "Everything [REDACTED]",
      "id" : "environment",
      "is_required" : true,
      "state" : "ready",
      "title" : "Scientific environment"
    }
  ],
  "setup_recovery" : null,
  "status" : "Ready [REDACTED]"
}
"""#

    #expect(json == expected)
  }

}

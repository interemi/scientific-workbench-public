import CryptoKit
import Foundation

enum LaunchSessionStoreFactory {
  private static let namespace = "schema.v2"

  struct InvalidSession: LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  static func sessionIdentifier(for name: String) -> String {
    SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  static func preferencesSuite(for name: String) -> String {
    "com.interemi.scientific-workbench.acceptance.\(namespace).\(sessionIdentifier(for: name))"
  }

  static func sessionDirectory(for name: String, under root: URL) -> URL {
    root.appendingPathComponent(namespace, isDirectory: true)
      .appendingPathComponent(sessionIdentifier(for: name), isDirectory: true)
  }

  @MainActor
  static func makeStore(
    options: LaunchAutomationOptions, deferJobHistoryHydration: Bool = false,
    acceptanceRoot: URL = URL.applicationSupportDirectory
      .appendingPathComponent("Scientific Workbench/Acceptance Sessions", isDirectory: true)
  ) throws -> WorkbenchStore {
    if let name = options.persistentIsolatedSessionName {
      guard !options.isolatedSession else {
        throw InvalidSession(message: "Persistent and one-shot isolation cannot be combined.")
      }
      guard name.range(of: #"\A[A-Za-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil else {
        throw InvalidSession(message: "Persistent session name must be 1–64 letters, digits, underscores, or hyphens.")
      }
      guard let outputRoot = options.outputRootPath, outputRoot.hasPrefix("/"),
            let skillRoot = options.skillRootPath, skillRoot.hasPrefix("/"),
            let python = options.pythonExecutable, python.hasPrefix("/") else {
        throw InvalidSession(message: "Persistent isolated sessions require absolute output, skill, and Python paths.")
      }

      let suiteName = preferencesSuite(for: name)
      guard let defaults = UserDefaults(suiteName: suiteName) else {
        throw InvalidSession(message: "Could not create isolated Scientific Workbench preferences.")
      }
      let session = sessionDirectory(for: name, under: acceptanceRoot)
      let state = session.appendingPathComponent("state", isDirectory: true)
      if let legacy = options.legacySessionStateDirectory {
        try importLegacySessionState(legacy, to: state)
      }

      // Use only the named domain. UserDefaults lookups can fall back to global app preferences.
      let preferences = defaults.persistentDomain(forName: suiteName) ?? [:]
      if preferences["outputRootPath"] == nil {
        defaults.set(outputRoot, forKey: "outputRootPath")
      }
      defaults.set(skillRoot, forKey: "skillRootPath")
      defaults.set(python, forKey: "pythonExecutable")
      defaults.set(AIProvider.ollama.rawValue, forKey: "aiProvider")

      let store = WorkbenchStore(
        loadSecrets: false,
        defaults: defaults,
        loadPersistedState: true,
        deferJobHistoryHydration: deferJobHistoryHydration,
        credentialStore: SessionCloudCredentialStore(),
        firstRunExampleLibraryRoot: session.appendingPathComponent("examples", isDirectory: true),
        isolatedPersistenceDirectory: state
      )
      if !FileManager.default.fileExists(atPath: state.path) {
        let oldState = URL(fileURLWithPath: outputRoot).appendingPathComponent(".scientificworkbench")
        let previousSessionState = acceptanceRoot.appendingPathComponent("\(name)/state")
        let intermediateState = acceptanceRoot.appendingPathComponent("\(sessionIdentifier(for: name))/state")
        if [oldState, previousSessionState, intermediateState].contains(where: { directory in
          ["jobs.json", "agent_state.json"].contains {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
          }
        }) {
          store.persistenceRecoveryNotice = "Older state is available and may belong to another session. To recover a known session, use --agent-import-legacy-session-state with a reviewed copy of its state directory."
        }
      }
      return store
    }

    guard options.legacySessionStateDirectory == nil else {
      throw InvalidSession(message: "Importing legacy state requires a named persistent isolated session.")
    }
    if options.isolatedSession {
      guard let defaults = UserDefaults(suiteName: "Scientific-Workbench-Isolated-\(UUID().uuidString)") else {
        throw InvalidSession(message: "Could not create isolated Scientific Workbench preferences.")
      }
      return WorkbenchStore(
        loadSecrets: false,
        defaults: defaults,
        loadPersistedState: false,
        credentialStore: SessionCloudCredentialStore()
      )
    }

    return WorkbenchStore(
      loadSecrets: options.aiProvider?.requiresAPIKey ?? true,
      deferJobHistoryHydration: deferJobHistoryHydration
    )
  }

  private static func importLegacySessionState(_ path: String, to target: URL) throws {
    let manager = FileManager.default
    let source = URL(fileURLWithPath: path, isDirectory: true)
    guard path.hasPrefix("/"), let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
          values.isDirectory == true, values.isSymbolicLink != true else {
      throw InvalidSession(message: "Select an absolute path to a reviewed copy of the legacy state directory.")
    }
    guard !manager.fileExists(atPath: target.path) else {
      throw InvalidSession(message: "This session already has state. Select a new session name for the import.")
    }
    let jobs = try JobHistoryStore().loadRecovering(from: source.appendingPathComponent("jobs.json"))
    let agent = try AgentStateStore().loadRecovering(from: source.appendingPathComponent("agent_state.json"))
    guard jobs != nil || agent != nil,
          jobs?.diagnostics.unavailableSegmentCount ?? 0 == 0,
          jobs?.diagnostics.discardedItemCount ?? 0 == 0,
          agent?.diagnostics.discardedItemCount ?? 0 == 0 else {
      throw InvalidSession(message: "The legacy copy is empty or incomplete. Review it before importing.")
    }
    let staging = target.deletingLastPathComponent().appendingPathComponent(".state-import-\(UUID().uuidString)")
    try manager.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? manager.removeItem(at: staging) }
    if let jobs {
      try JobHistoryStore().persist(jobs: jobs.jobs, to: staging.appendingPathComponent("jobs.json"))
    }
    if let agent {
      try AgentStateStore().persist(snapshot: agent.snapshot, to: staging.appendingPathComponent("agent_state.json"))
    }
    try manager.moveItem(at: staging, to: target)
  }

  @MainActor
  static func makeStoreForLaunch(options: LaunchAutomationOptions, deferJobHistoryHydration: Bool = false) -> WorkbenchStore {
    do {
      return try makeStore(options: options, deferJobHistoryHydration: deferJobHistoryHydration)
    } catch {
      FileHandle.standardError.write(Data("Scientific Workbench: \(error.localizedDescription)\n".utf8))
      exit(2)
    }
  }
}

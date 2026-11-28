import Foundation

enum LaunchSessionStoreFactory {
  struct InvalidSession: LocalizedError {
    let message: String
    var errorDescription: String? { message }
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

      let suiteName = "com.interemi.scientific-workbench.acceptance.\(name)"
      guard let defaults = UserDefaults(suiteName: suiteName) else {
        throw InvalidSession(message: "Could not create isolated Scientific Workbench preferences.")
      }
      // Use only the named domain. UserDefaults lookups can fall back to global app preferences.
      let preferences = defaults.persistentDomain(forName: suiteName) ?? [:]
      if preferences["outputRootPath"] == nil {
        defaults.set(outputRoot, forKey: "outputRootPath")
      }
      defaults.set(skillRoot, forKey: "skillRootPath")
      defaults.set(python, forKey: "pythonExecutable")
      defaults.set(AIProvider.ollama.rawValue, forKey: "aiProvider")

      let session = acceptanceRoot.appendingPathComponent(name, isDirectory: true)
      return WorkbenchStore(
        loadSecrets: false,
        defaults: defaults,
        loadPersistedState: true,
        deferJobHistoryHydration: deferJobHistoryHydration,
        credentialStore: SessionCloudCredentialStore(),
        firstRunExampleLibraryRoot: session.appendingPathComponent("examples", isDirectory: true),
        isolatedPersistenceDirectory: session.appendingPathComponent("state", isDirectory: true)
      )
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

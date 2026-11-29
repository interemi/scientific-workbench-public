#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

/usr/bin/python3 - "$ROOT_DIR" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
settings_surface_paths = [
    root / "Sources/ScientificWorkbench/Views/SettingsView.swift",
    root / "Sources/ScientificWorkbench/Views/CapabilityTimeoutControl.swift",
    root / "Sources/ScientificWorkbench/Views/OllamaSetupView.swift",
    root / "Sources/ScientificWorkbench/Views/ProviderConnectionRow.swift",
    root / "Sources/ScientificWorkbench/Views/EnvironmentDiagnosisView.swift",
]
settings = "\n".join(
    path.read_text(encoding="utf-8")
    for path in settings_surface_paths
)
store = (root / "Sources/ScientificWorkbench/Stores/WorkbenchStore.swift").read_text(encoding="utf-8")
ollama_models = (root / "Sources/ScientificWorkbench/Models/OllamaSetupModels.swift").read_text(encoding="utf-8")
tests_root = root / "Tests/ScientificWorkbenchTests"
tests = "\n".join(
    path.read_text(encoding="utf-8")
    for path in sorted(tests_root.glob("*.swift"))
)
guide = (root / "Guides/Scientific_Workbench_User_Guide.md").read_text(encoding="utf-8")
all_text = "\n".join([settings, store, ollama_models, tests])

def fail(message: str) -> None:
    raise SystemExit(f"settings surface check failed: {message}")

required_settings_text = [
    'Section("Setup Checklist")',
    'Section("Paths")',
    'Section("Behavior")',
    'Section("Configuration")',
    'Section("Help And Output")',
    'Section("Local AI Setup")',
    'Section("AI Connections")',
    'Section("Codex Bridge")',
    'Section("Environment Details")',
    'Section("Environment Diagnosis")',
    'TextField("Mother skill root"',
    'TextField("Output root"',
    'TextField("Python executable"',
    'CapabilityTimeoutControl(minutes: $store.externalProcessTimeoutMinutes)',
    'Text("Capability timeout (minutes)")',
    'Slider(',
    '.labelsHidden()',
    '.frame(maxWidth: .infinity)',
    '.accessibilityLabel("Capability timeout (minutes)")',
    'Button("Save Settings")',
    'Button("Reload Registry")',
    'Button("Refresh Environment")',
    'Button("Prepare a new environment")',
    'Button("Copy preview command")',
    'Button("Copy install command")',
    'Button("Export Configuration")',
    'Button("Import Configuration")',
    'Button("Open User Guide")',
    'Button("Reveal Output Folder")',
    'Button("Export Support Bundle")',
    'Label("Ollama local AI"',
    'Picker("Model profile"',
    'TextField("Custom Ollama model"',
    'TextField("Local endpoint"',
    'Button("Install Ollama")',
    'Button("Open Ollama")',
    'Button(store.isCheckingOllamaSetup ? "Checking..." : "Check")',
    'Button(store.isPullingOllamaModel ? "Downloading..." : "Download Selected Model")',
    'Text("Review model download")',
    'Button("Download Model")',
    'Button("Cancel Download", role: .cancel)',
    'ProgressView("Downloading model; percentage unavailable")',
    'Button("Test Local AI")',
    'Picker("Provider"',
    'Picker("Cloud attachment context"',
    'SecureField(credentialPlaceholder',
    'Button(status.state == .testing ? "Testing..." : "Test Connection")',
    'Button("Save Connections")',
    'TextField("Codex executable"',
    'Button("Save Codex Settings")',
]

missing = [needle for needle in required_settings_text if needle not in settings]
if missing:
    fail("missing Settings surface elements: " + ", ".join(missing))

if not re.search(
    r'Button\("Save Connections"\)\s*\{\s*store\.persistSettings\(saveSecrets:\s*true\)',
    settings,
):
    fail("Save Connections must explicitly persist edited credentials")

required_copy = [
    "API keys are never exported or imported.",
    "Maximum time for each capability process.",
    "No API key required. Uses a local Ollama server.",
    "OpenAI, Grok/xAI, and Gemini are optional cloud providers.",
    "Save Connections stores their API keys in Keychain.",
    "This isolated session keeps API keys in memory until it closes.",
    "Local AI is optional; deterministic planning and Core workflows need no model.",
    "Ollama and the deterministic local planner are not affected.",
]
missing_copy = [needle for needle in required_copy if needle not in settings]
if missing_copy:
    fail("missing safety/setup copy: " + ", ".join(missing_copy))

if not re.search(
    r'Text\(store\.credentialsAreSessionOnly\s*\?\s*"This isolated session[^"]+"\s*:\s*"[^"]+Keychain\."\)',
    settings,
):
    fail("Settings must explain the Keychain and session-only credential modes")

def locked_requirement_count(name: str) -> int:
    lock = root / "distribution/locks" / name
    return sum(
        bool(line.strip()) and not line.lstrip().startswith("#")
        for line in lock.read_text(encoding="utf-8").splitlines()
    )

core_count = locked_requirement_count("core-macos-arm64-py311.txt")
full_count = locked_requirement_count("full-macos-arm64-py311.txt")
build_count = locked_requirement_count("full-build-py311.txt")
for count, phrase in [
    (core_count, "locked Python runtime requirements"),
    (full_count, "locked Python runtime requirements plus"),
    (build_count, "build tools"),
]:
    if f"{count} {phrase}" not in settings:
        fail(f"Settings profile guidance drifted from lock count: {count} {phrase}")
if f"{core_count} reviewed Python runtime requirements" not in guide:
    fail("bundled guide Core count drifted from its lock")
if f"{full_count} runtime requirements and {build_count}" not in guide:
    fail("bundled guide Full count drifted from its locks")
if 'store.openOptionalCapability("env_doctor")' not in settings:
    fail("profile readiness action no longer opens env_doctor")
if 'installation.log' not in settings or 'installation.log' not in guide:
    fail("new-environment repair must retain and document a local installation log")

if 'Text("Danger full access")' in settings:
    fail("Scientific Workbench must not expose unrestricted Codex filesystem access")

provider_placeholders = [
    "OpenAI API key",
    "Grok / xAI API key",
    "Gemini API key",
]
missing_placeholders = [needle for needle in provider_placeholders if needle not in settings]
if missing_placeholders:
    fail("missing cloud credential placeholders: " + ", ".join(missing_placeholders))

model_profiles = [
    'id: "compact"',
    'model: "qwen3:1.7b"',
    'id: "balanced"',
    'model: "qwen3:4b-instruct"',
    'id: "stronger"',
    'model: "qwen3:8b"',
    "static var recommended: OllamaModelProfile { .balanced }",
]
missing_models = [needle for needle in model_profiles if needle not in ollama_models]
if missing_models:
    fail("missing Ollama model profile coverage: " + ", ".join(missing_models))

required_behavior = [
    "guard provider.requiresAPIKey else { return true }",
    "editedCredentialProviders.contains($0)",
    "editedCredentialProviders.remove(provider)",
    "failedCloudKeySaveKeepsPriorStoredValueAndAllowsRetry",
    "clearingCloudKeyIsNotUndoneByConnectionTest",
    "CloudAIClientBuildsOllamaChatRequestWithoutAPIKey".lower(),
    "CloudAIClientAttachmentContextFilenamesOnlyWithholdsFileContentsAndFullPaths".lower(),
    "CloudAIClientAttachmentContextNoneWithholdsNamesPathsAndContents".lower(),
    "exportAndImportConfigurationRoundTripsWithoutSecrets",
    "cloudAttachmentContextMode",
    "externalProcessTimeoutMinutes",
    "API keys were not imported or changed",
]
combined_lower = all_text.lower()
missing_behavior = [
    needle for needle in required_behavior
    if (needle if needle == needle.lower() else needle.lower()) not in combined_lower
]
if missing_behavior:
    fail("missing behavior/test guarantees: " + ", ".join(missing_behavior))

for forbidden in [
    "advancedMode",
    "Show advanced controls",
    'Picker("Capability timeout"',
    'Text("Capability timeout (minutos)")',
    '.accessibilityLabel("Capability timeout (minutos)")',
    "minutes (Recommended)",
    "Browse 53",
    "53 user-facing capabilities",
]:
    if forbidden in all_text:
        fail(f"stale or hardcoded Settings/control text found: {forbidden}")

print("Scientific Workbench settings surface check passed.")
PY

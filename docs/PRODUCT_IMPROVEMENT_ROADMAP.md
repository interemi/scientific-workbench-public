# Scientific Workbench product improvement roadmap

This is the working plan for improving the **existing** public source repository
and the local macOS app. It is a plan, not a list of shipped features or a
promise of scientific validity. The original development pathway remains in
[`ROADMAP.md`](../ROADMAP.md); dated source-validation limits remain in
[`PUBLIC_READINESS.md`](PUBLIC_READINESS.md). GitHub Issues track the active
work, pull requests carry reviewed changes, and Actions records validation for
each commit.

## Starting point and decision rules

The repository already publishes the SwiftUI app source, five bundled skills,
installation instructions, and automated macOS checks. The
[capability setup matrix](CAPABILITY_SETUP_MATRIX.md) currently classifies 55
user-facing routes as 17 `app_ready`, 19 `app_ready_partial`, 7
`blocked_optional`, 10 `cli_only`, and 2 `not_applicable_to_app`. These are
different access and readiness levels, not 55 complete graphical workflows.
There is no signed or notarized app release. Manual use on another Mac has not
been verified; hosted CI does not replace that check.

The product direction is a small set of complete, inspectable local workflows:
one for tables, one for astronomy/FITS, and one for a mixed folder that ends in
a report. The [user-needs desk research](USER_NEEDS_DESK_RESEARCH.md) frames
the specific tasks and audience as hypotheses; no interview-based validation
has occurred. The [research-led acceptance decision](RESEARCH_LED_ACCEPTANCE.md)
replaces prospective outside-participant gates with cited research, known-answer
fixtures, scripted internal GUI checks, and exact-commit CI. It does not turn
those checks into evidence of independent usability. Use synthetic or
explicitly licensed data, keep original inputs unchanged, and tie conclusions
to recorded artifacts.
A technical PASS never means that a scientific interpretation is correct.

We work through the phases below in order. A measured bottleneck may justify
bringing forward one performance fix. Binary distribution and large platform
extensions are conditional decisions. Validate on the available Mac and with
the existing GitHub Actions checks; record the exact commit, environment,
fixtures, and unverified systems. No second Mac is required to keep improving
the source.

Prefer syncing the public default branch when a phase is complete. If a phase
is long, use an interim pull request for a coherent batch of at least four
related improvements, with its own reviewed snapshot and passing checks.
Keep unfinished phase criteria open in GitHub Issues; a green interim PR does
not close the whole phase.

## Phase 1 — Maintain a trustworthy public repository

These items are **partly addressed** in the current source, but none should be
called closed solely because the repository is public. Each needs an issue
with evidence against its own completion criterion.
The [2026-09-29 Phase 1 checkpoint](PHASE1_CHECKPOINT_2026-09-29.md) records
local verification and the limits still awaiting exact-commit CI and review.
The [2026-10-02 source-installation rehearsal](INSTALLATION_REHEARSAL_2026-10-02.md)
adds exact-public-main evidence for P0.09 and P0.05, including a new local Core
environment, an author-run GUI table path, scoped Full checks, and recorded
unperformed steps. Review of this documentation batch and its own checks is
required before closing those GitHub issues.

| ID | Work and completion evidence |
| --- | --- |
| P0.10 | Keep private vulnerability reporting reachable; provide safe bug/feature templates and a supported-version policy. Verify the private route without posting a vulnerability publicly. |
| P0.02 | Reconcile all 55 route states across source, app, README, and documentation in a repeatable check; never present partial, optional, or CLI routes as ready graphical actions. |
| P0.12 | Keep the current plan, historical milestones, and dated readiness record consistent; link each completion claim to evidence. |
| P0.07 | Before each public update, record the reviewed paths, included/excluded material, hashes, provenance, and privacy checks for the exact snapshot. |
| P0.08 | Review origin, license, notices, and redistribution conditions for every new dependency, skill, fixture, and asset. |
| P0.09 | Keep retained public material in English, validate links and portable commands, and rehearse the installation tutorial step by step in a reviewed source copy or hosted clean runner. Record any steps not performed locally; do not claim an uncoached newcomer test. |
| P0.05 | Re-run relevant Core/Full installation and gates on the available Mac; record hardware, macOS, Python, lock, commit, and scope. |
| P0.06 | Limit compatibility claims to observed systems and checks; mark other interactive Mac use as unverified. |

Exit: the current source, documentation, and GitHub checks agree on what is
available, how to report a problem, and what has actually been tested.

## Phase 2 — Choose a focused first audience and tasks

| ID | Work |
| --- | --- |
| P0.01 | Replace the proposed 5–8 interviews with [documentary research](USER_NEEDS_DESK_RESEARCH.md) into what such a round would investigate; publish sources, population limits, open questions, and a provisional audience decision. Do not invent participants. |
| P2.01 | Prioritize two or three astronomy tasks using cited research and comparable-tool workflows. For each, record a target user hypothesis, example dataset, independently checked baseline or calculation, method, outputs, dependencies, units, scientific limits, and technical owner. Record the order and its rationale without claiming a measured user preference; implementation regression cases belong to P2.05. |
| P0.03 | Specify one table, one astronomy, and one mixed-document workflow. For each, record a small example, Core/Full profile, optional dependencies, expected output, scientific limits, and the complete GUI path. Close after scripted internal GUI runs start from the documented initial state and verify job-linked artifacts and unchanged inputs, with gaps retained. |

The [provisional workflow specifications](FLAGSHIP_WORKFLOW_SPECIFICATIONS.md)
make the current implementation and missing pieces explicit. The cited priority
decision and feasibility calculations provide P2.01 evidence. The updated
GUI paths passed an [exact-source internal walkthrough](P0_03_GUI_ACCEPTANCE_2026-10-01.md)
at `5c89a15`. [PR #14](https://github.com/interemi/scientific-workbench-public/pull/14)
merged the bounded WCS preview for the known synthetic FITS and the linked
second run for the mixed folder into public `main` at `9c85141`. Core CI passed
on the [PR head](https://github.com/interemi/scientific-workbench-public/actions/runs/36997437686)
and [merge commit](https://github.com/interemi/scientific-workbench-public/actions/runs/36998229330).
The P0.03 internal technical criterion is met under the
[revised internal protocol](RESEARCH_LED_ACCEPTANCE.md). Together with the
previously recorded P0.01 and P2.01 decisions, this meets Phase 2's internal
exit criterion. It does not establish independent usability or complete the
remaining P2.02 general-preview work. P2.05 was integrated separately in
[PR #23](https://github.com/interemi/scientific-workbench-public/pull/23).

## Phase 3 — Build repeatable examples and a local baseline

| ID | Work |
| --- | --- |
| P1.02 | Provide small one-click synthetic examples with known expected outputs and no optional account or backend. |
| P2.05 | Add reviewed scientific fixtures with units, tolerances, rejection cases, and unchanged-input checks. |
| P2.06 | Separate process success, artifact-contract checks, automatic QA, and human scientific review. |
| PERF.01 | Measure startup and main interactions with controlled local traces and record the tested machine. The [dated local baseline](LOCAL_PERFORMANCE_BASELINE_2026-10-03.md) records the available-Mac method, measurements, and limits. |
| PERF.16 | Measure Core/Full installation and first-use costs on the available machine and network. The [dated local installation baseline](LOCAL_INSTALLATION_COST_BASELINE_2026-10-03.md) records fresh setup, build, discovery, first use, and limits. |
| P0.04 | Run a scripted M104 navigation, error, recovery, cancellation, and artifact walkthrough with synthetic fixtures on the available Mac; record accessibility checks and the limits of an author-run session. |
| P1.10 | Review keyboard, VoiceOver, contrast, dark mode, and window sizes on that Mac. |

The [five synthetic first-run examples](SYNTHETIC_FIRST_RUN_EXAMPLES.md) passed
focused format tests, direct bundled-backend probes, and a maintainer GUI
walkthrough on macOS 27.0.1. P1.02 was integrated into public `main` at
`e62c246` after exact-head and main Core CI passed on macOS 15 arm64 and Intel.
The Full job was not run in those CI checks. The later WCS preview and mixed-run
handoff are separate P0.03 work, not part of that earlier public checkpoint.
Their [internal GUI walkthrough](P0_03_GUI_ACCEPTANCE_2026-10-01.md) passed on
the development Mac, and the exact-candidate hosted Core run passed on macOS 15
arm64 and Intel. This closes the internal technical criterion, without claiming
outside-user recruitment or manual use on another Mac.

[PR #23](https://github.com/interemi/scientific-workbench-public/pull/23)
integrated P2.05, P2.06, PERF.01, and PERF.16 into public `main` at `bbb4c96`.
The [known-answer record](SCIENTIFIC_KNOWN_ANSWER_FIXTURES.md) and
[evidence-stage guide](EVIDENCE_STAGES.md) cover the scientific checks and
their limits; the [local response](LOCAL_PERFORMANCE_BASELINE_2026-10-03.md)
and [installation-cost](LOCAL_INSTALLATION_COST_BASELINE_2026-10-03.md)
baselines retain method and variability. [Core CI on the merge](https://github.com/interemi/scientific-workbench-public/actions/runs/37114939541)
passed on macOS 15 arm64 and Intel, and the separate
[Full locked run](https://github.com/interemi/scientific-workbench-public/actions/runs/37114262270)
passed at the exact PR head. The [author-run M104 walkthrough and accessibility
record](P0_04_P1_10_LOCAL_ACCEPTANCE_2026-10-04.md) closes P0.04's local
scripted criterion with synthetic inputs, error and recovery, cancellation,
restart, and unchanged-input checks. The November 6 status badge review
records measured contrast and verifies the correction in both appearances.
The November 28 P1.10 retest records notice contrast, compact-window actions,
keyboard activation, and VoiceOver captions in Dashboard, Capabilities, Jobs,
and Results. The review covers sampled workflows on the available Mac.
[Status badge review](P1_10_STATUS_BADGE_CONTRAST_2026-11-06.md) ·
[Accessibility retest](P1_10_ACCESSIBILITY_RETEST_2026-11-28.md)

Exit: reproducible examples, reviewed expected values, and a dated performance
and usability baseline.

## Phase 4 — Complete the first interface journey

The [2026-11-04 local integration checkpoint](PHASE4_CHECKPOINT_2026-11-04.md)
records a complete 16-step quality-gate pass at `08497a7`, including 380 Swift
tests and packaged-app checks. It also records two corrected gate expectations
and a test-output isolation defect, followed by a full rerun with normal
application state unchanged. Current public delivery and hosted checks are
tracked in [PR #28](https://github.com/interemi/scientific-workbench-public/pull/28)
and [milestone 4](https://github.com/interemi/scientific-workbench-public/milestone/4).
Earlier individual reviews below retain their dated scope; use that delivery
record for the current integration status.

| ID | Work |
| --- | --- |
| P1.01 | Make Dashboard a launcher for the chosen tasks and a way to resume a run. |
| P1.03 | Explain Core versus Full and what external tools still require separate setup. |
| P1.04 | Show prioritized environment diagnosis and safe repair into a new environment. |
| P1.05 | Organize capabilities by task, format, profile, readiness, and skill; check common task names against documented navigation paths and accessibility identifiers. |
| P1.06 | Show input, output, backend, network, consent, and dependency scope before execution. |
| P1.07 | Connect progress, cancellation, job evidence, retry, and results. |
| P1.08 | Let users inspect artifacts safely without running code or changing inputs. |
| P1.09 | Add useful search and explicit empty, blocked, running, and failed states. |
| P1.13 | Turn common errors into a diagnosis and safe recovery action. |
| P1.15 | Preserve the same run context from selection through plan, execution, and result. |
| P1.11 | Improve local Ollama setup while preserving a model-free deterministic route. |
| P1.12 | Publish short, version-matched guides for the selected workflows. |
| P1.14 | Publish real screenshots and a tour tied to an identified build. |

P1.11 has a [dated local model-setup acceptance record](PHASE4_LOCAL_MODEL_ACCEPTANCE_2026-11-04.md)
at `3a0e8ea`: a completed real download, a second active download cancelled
through the app, preserved partial data, and a successful deterministic table
run after the selected test server was stopped. A separate model store
preserved the usual Ollama installation. The phase checkpoint records the
later quality/bundle checks; PR #28 tracks public validation and integration.

P1.13 has a [dated local recovery-action review](PHASE4_RECOVERY_LOCAL_REVIEW_2026-11-04.md)
at `88588df`: nine explicitly simulated errors, eight real current-state
rechecks, observed setup destinations, and a real local support export that
redacts a configured synthetic credential while retaining original logs.
It does not establish real remote-service repair or independent usability.
Public delivery is tracked in PR #28.

P1.15 has a [dated local workflow-context review](PHASE4_WORKFLOW_CONTEXT_LOCAL_REVIEW_2026-11-04.md)
at `d271065`: four completed scripted attempts, one actual FITS cancellation,
11 verified step-to-job links, and a fix for Summary opening an older workflow
after a new plan. The final two attempts repeat one plan in the same session;
they are not independent user sessions. Public delivery is tracked in PR #28.

P1.12 and P1.14 now have [three illustrated local workflow tours](WORKFLOW_TOURS.md)
from source `ce38859`, with short guides, real app captures, optional GIFs,
expected-value checks, and media provenance. Four direct jobs and a review-only
Chat plan were checked on the maintainer's Mac on 2026-11-04. The later phase
checkpoint and PR #28 record acceptance and delivery progress; these tours do
not establish independent usability.

P1.01 has a [dated local technical review](PHASE4_DASHBOARD_LOCAL_REVIEW_2026-10-04.md)
at `63dee8a`. This is not a measured novice-user success claim; current delivery
is tracked in PR #28.
P1.03 has a [dated local technical review](PHASE4_PROFILE_GUIDANCE_LOCAL_REVIEW_2026-10-04.md)
at `6255679`. Its profile choice, lock counts, and diagnostic routing are
locally checked. Independent comprehension is not established; current public
delivery is tracked in PR #28.
P1.04 has a [dated local technical review](PHASE4_ENVIRONMENT_DIAGNOSIS_LOCAL_REVIEW_2026-10-04.md)
at `c06ce46`. It distinguishes selected-interpreter discovery from Core/Full
package readiness and previews repair into a new destination without changing
an existing environment. Current public delivery is tracked in PR #28.
P1.05 has a [dated local technical review](PHASE4_CAPABILITY_DISCOVERY_LOCAL_REVIEW_2026-10-05.md)
at `53aa13a`. It covers 55 reviewed route labels, task searches, six facets,
separate Maintenance search, and CLI/Expert context. Independent usability
remains unverified; current public delivery is tracked in PR #28.

Exit: the three scripted first-use paths can choose, prepare, run or cancel,
and inspect a workflow without losing the connection between its plan, job,
and artifacts. This is an internal functional criterion, not a user-success rate.

## Phase 5 — Optimize measured bottlenecks

| ID | Work |
| --- | --- |
| PERF.02 | Move disk, network, and scientific computation off the UI thread. |
| PERF.03 | Reduce broad SwiftUI invalidations when traces show unrelated redraws. |
| PERF.04 | Display the first screen before optional startup probes finish. |
| PERF.05 | Cache environment checks with explicit invalidation. |
| PERF.06 | Bound FITS/image preview memory and keep display processing separate from measurement. |
| PERF.07 | Sample or page large tables without hiding full-result counts. |
| PERF.08 | Bound in-memory log rendering and preserve appropriately redacted evidence. |
| PERF.09 | Page history and artifacts when measured scale requires it. |
| PERF.10 | Cancel stale searches and avoid repeated filtering per render. |
| PERF.11 | Reduce unnecessary polling and redraws, especially while idle. |
| PERF.12 | Limit concurrent work and propagate cancellation to child processes. |
| PERF.13 | Deduplicate repeated submissions and refreshes. |
| PERF.14 | Improve persistence only against measured size, latency, and recovery cases. |
| PERF.15 | Explain derived-data quotas and clean only reviewed, regenerable material. |
| PERF.17 | Set trace-based budgets for interaction latency, preview memory, in-memory logs, search, and p95 startup on the reference Mac. Turn the most important budgets into release checks. |

The [startup history measurement](PHASE5_STARTUP_HISTORY_2026-11-06.md)
records the PERF.02 component result for run-bundle reads. The
[paired graphical launch measurement](PHASE5_WINDOW_TIMING_2026-11-06.md)
verifies PERF.04 for the configured Core launch and defines one local
startup target for PERF.17. Other main-thread paths, workloads and
performance targets remain open.

The [raster preview measurement](PHASE5_RASTER_PREVIEWS_2026-11-06.md)
records PERF.06 for supported image previews and generated FITS
quicklooks. It documents the input limits, the PNG/TIFF memory
reduction and the longer decode times. Raster decoding also advances
PERF.02.

The [environment check verification](PHASE5_ENVIRONMENT_REFRESH_2026-11-06.md)
records PERF.05 and the environment-refresh portion of PERF.13. It
compares subprocess counts, session expiry, path invalidation and
explicit recheck behavior.

The [navigation and catalog comparison](PHASE5_VIEW_INVALIDATION_2026-11-06.md)
records partial PERF.03 and PERF.10 results. The sidebar and catalog
list no longer reevaluated in the measured unrelated updates, and the
catalog reused its filter result within a body evaluation. The
[catalog search comparison](PHASE5_CATALOG_SEARCH_2026-11-09.md) records
the index, cancellation tests and settled graphical results for PERF.10.
Broader invalidation and frame timing remain open.

The [table preview verification](PHASE5_TABLE_PREVIEWS_2026-11-06.md)
records PERF.07 for the supported table formats and advances PERF.02.
It documents record paging, limits, the CRLF comparison and independent
full workflow counts for the two large fixtures.

The [recent log excerpt verification](PHASE5_LOG_EXCERPTS_2026-11-08.md)
records bounded restoration and rendering. The later
[log retention verification](PHASE5_LOG_RETENTION_2026-11-08.md)
records the PERF.08 reference tests for complete redacted retention
within the output limit, local memory bounds, UI navigation during
capture and search from the retained file.

The [history scale checkpoint](PHASE5_HISTORY_SCALE_2026-11-08.md)
records partial PERF.09 results for history restore, pagination,
indexed search and retention. It compares 250, 1,000 and 10,000
records. The [deferred capture comparison](PHASE5_DEFERRED_CAPTURE_2026-11-08.md)
records demand-loaded command and log details and preservation of
search metadata. The [large history graphical verification](PHASE5_HISTORY_GUI_2026-11-09.md)
completes the local PERF.09 checks for 10,000 jobs. The full-index write
cost informs PERF.14.

The [idle and active application measurements](PHASE5_IDLE_ACTIVITY_2026-11-11.md)
record PERF.11 on the available Mac. They establish the settled idle
behavior, the active process checks and the observed transition after
completion. The measured scope supports retaining the current cadence.

The [process termination verification](PHASE5_PROCESS_TERMINATION_2026-11-11.md)
records the PERF.12 single-job guard, cancellation and evidence
retention during Quit. The process sample uses a synthetic workload.
Backend-specific resource limits remain open.

The [repeated request verification](PHASE5_SINGLE_SUBMISSION_2026-11-11.md)
records PERF.13 for Chat, cloud reviews, and Ollama checks and downloads.
The earlier environment check verification covers shared Core probes.

The [job history checkpoint verification](PHASE5_HISTORY_CHECKPOINTS_2026-11-11.md)
records PERF.14 background saves, recovery of large histories, retention
after failed writes, and the measured sizes and costs of agent state and
manifests. The measured workload retains the existing checkpoint schedule.

The [output storage verification](PHASE5_OUTPUT_STORAGE_2026-11-11.md)
records PERF.15 file-size measurement, capture limits, and confirmed
cleanup of the regenerable in-memory preview cache.

The [reference performance budgets](PHASE5_PERFORMANCE_BUDGETS_2026-11-11.md)
record PERF.17 startup, preview, log, and search limits. The startup
check is reproducible from a clean checkout and uses its own synthetic
history. The [navigation and backend follow-up](PHASE5_NAVIGATION_AND_BACKEND_IO_2026-11-11.md)
compares the phase baseline and candidate and records reference I/O
limits for two small Core fixtures.

The [Results preview verification](PHASE5_ARTIFACT_PREVIEW_IO_2026-11-11.md)
records a PERF.02 improvement for artifact metadata, PDF thumbnails,
and comparisons. It includes a main-actor responsiveness measurement
and an isolated app check.

The [guided input review verification](PHASE5_GUIDED_INPUT_IO_2026-11-11.md)
records the PERF.02 changes for Sky Crossmatch and Legacy Report
Evidence Mapping, including the checks after detaching an input.

The [window update comparison](PHASE5_WINDOW_INVALIDATION_2026-11-11.md)
extends PERF.03 to the title bar, workflow journey bar, and inspector.
It checks unrelated log updates as well as job status and navigation
changes that still need to update the window.

The [scaled catalog I/O comparison](PHASE5_SCALED_CATALOG_IO_2026-11-16.md)
records larger Core and optional STILTS observations for PERF.12 and
PERF.17. It also records a STILTS summary-manifest discrepancy for P2.08.

The [run completion comparison](PHASE5_RUN_COMPLETION_2026-11-16.md)
extends PERF.02 to capture, run-bundle hydration and recovery writes
after the subprocess returns or is interrupted.

Exit: each optimization shows a measured gain without losing results, evidence,
responsiveness, or cancellation on the tested machine. Each performance budget
names its representative workload, reference machine, and tolerance.

## Phase 6 — Strengthen scientific rigor and reproducibility

| ID | Work |
| --- | --- |
| P2.02 | Inspect FITS HDUs, headers, WCS, scale, masks, and display limits. |
| P2.03 | Require explicit units, time scales, coordinate frames, and epochs where needed. |
| P2.04 | Present method, uncertainty, residuals, flags, and QA alongside derived values. |
| P2.12 | Version skill input/output manifests as a public contract shared by docs, UI, and CLI. |
| P2.08 | Record input/output hashes, versions, environment, backend, and consent without leaking secrets. |
| P2.07 | Ground generated summaries in selected, validated run artifacts. |
| P2.09 | Verify and replay eligible runs into new directories, reporting differences and missing prerequisites. |
| P2.10 | Export a reviewed portable run package with hashes and selected, permitted contents. |
| P2.11 | Produce reproducible reports that distinguish generated text from measured evidence. |
| P2.13 | Rebuild and document scientific examples with clear synthetic/reference/observed labels. |

The [scientific example set](SCIENTIFIC_KNOWN_ANSWER_FIXTURES.md) documents how
to rebuild four representative cases and compare their results with reference
values. Portable validation retains the labeled evidence for the tested commit.

Exit: every scientific conclusion points to its artifacts, method, QA, and
limits, with replay status stated rather than assumed.

## Phase 7 — Conditional downloadable-app decision

| ID | Work |
| --- | --- |
| P0.11 | If a binary is requested, separately review signing, notarization, installation, updates, and recovery on available equipment; keep other Macs unverified. |

Binary distribution is deferred. Its readiness checklist is maintained
separately from the active improvement phases. See the
[GitHub Release plan](GITHUB_RELEASE_PLAN.md) for the source-release route and
the separate requirements for a downloadable app.

## Phase 8 — Demand-driven extensions

| ID | Work |
| --- | --- |
| P3.06 | Keep contribution review within existing scientific, license, privacy, and CI gates. |
| P3.02 | Define a stable CLI only for a cited automation use case or a concrete local/public issue about the selected workflows. |
| P3.01 | Consider reviewed, versioned skill packs before any marketplace. |
| P3.05 | Test safe project export/import in another directory on the same Mac if needed. |
| P3.03 | Consider a narrow read-first MCP/API with explicit permissions and a public threat model. |
| P3.04 | Add another compatible local-model endpoint only after a documented use case and protocol tests. |
| P3.09 | Consider model-based report review only after deterministic artifact validation and an explicit, limited review contract. |
| P3.07 | Defer remote/HPC execution until a real test cluster is available. |
| P3.08 | Defer Windows/Linux claims until those platforms can be tested. |

Exit: each extension has a documented user need, permission boundary, contract,
and validation scope. Deferred items are not presented as supported features.

### Phase 8 decisions

The review at [`8588bb2`](https://github.com/interemi/scientific-workbench-public/commit/8588bb2)
used the [user-needs research](USER_NEEDS_DESK_RESEARCH.md), the current app
workflows, and the repository's issue history. The scientific desk research
describes likely needs and their limits. An extension requires a concrete
workflow gap to justify its interface, permissions, and support burden.

| ID | Decision and evidence needed to revisit it |
| --- | --- |
| P3.06 | Apply the [contribution workflow](../CONTRIBUTING.md) and [PR template](../.github/pull_request_template.md). For an example, [PR #30](https://github.com/interemi/scientific-workbench-public/pull/30) records the exact revision, local checks, synthetic fixtures, and separate hosted [Core](https://github.com/interemi/scientific-workbench-public/actions/runs/46027592582) and [Full](https://github.com/interemi/scientific-workbench-public/actions/runs/46027593923) runs. |
| P3.02 | Defer a stable app CLI. [STILTS](https://www.star.bristol.ac.uk/~mbt/stilts/sun256/sun256.html) and [Jupyter nbconvert](https://nbconvert.readthedocs.io/en/latest/usage.html) document scripting practices. The [existing synthetic workflow commands](SCIENTIFIC_KNOWN_ANSWER_FIXTURES.md) and in-app replay cover the automation verified here. Revisit with a recurring headless Workbench task that those routes cannot cover. Verify exit codes, versioned JSON, dry-run, and preserved inputs for the selected workflows before promising compatibility. |
| P3.01 | Defer importable skill packs until a named external capability needs to be shared beyond the bundled family. Require a reviewed manifest, version, license, hashes, dependency isolation, and explicit permissions before a pack can be enabled. |
| P3.05 | Defer whole-project transfer. The verified portable run archive covers sharing selected run evidence. Revisit through a concrete request to move project inputs, sessions, and runs together. Verify hashes, versions, and non-executing import into a second directory on the same Mac. |
| P3.03 | Defer an MCP/API server until an identified client needs read access to selected jobs or artifacts. Start with a read-only contract, a workspace boundary, and a public threat model. Verify allowed queries and rejection of out-of-scope requests. |
| P3.04 | Defer additional endpoints until a named local provider enables a documented workflow. Verify transport, authentication, structured replies, timeouts, redaction, and consent before advertising compatibility. |
| P3.09 | Defer model-based report review. Use the existing deterministic evidence checks and manual scientific review. Revisit with a recurring review gap and a test that limits the reviewer to cited artifacts and preserves verifier failures. |
| P3.07 | Keep SSH and Slurm deferred until an available cluster can exercise job submission, cancellation, outputs, and recovery. |
| P3.08 | Keep macOS as the supported target. Revisit other operating systems when there is a concrete need and a test environment for installation and the selected workflows. |

## How to track changes on GitHub

Create issues for the **active phase**, each with its ID, completion evidence,
and dependencies. Put those issues in a phase milestone. Link implementation
pull requests to their issues; review the diff, licenses, inputs, and CI before
merging. Treat Actions as technical evidence for the exact commit. A green run
cannot close a task that still needs its internal GUI path, scientific baseline,
or private reporting check. Add later-phase issues when their prerequisites and
scope are clear, rather than publishing 66 vague tickets at once.

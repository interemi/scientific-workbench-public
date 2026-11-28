# P1.10 accessibility retest

The November 27–28 review used a single Apple Silicon Mac on macOS 27.0.1
(26A434). The isolated app contained the source at `6b97baffb02e4bc3d2e8209341c3d95d3cc4fe05`.
Its executable SHA-256 was
`c7c0c86f2c16c08fb4cae2d17f92526ea7fb87ebc2299ef0fcef9ade8e6e3e83`.
This retest builds on the keyboard and window samples recorded in October
and the status badge measurements from November 6.
[Local walkthrough](P0_04_P1_10_LOCAL_ACCEPTANCE_2026-10-04.md) ·
[Status badge review](P1_10_STATUS_BADGE_CONTRAST_2026-11-06.md)

## Findings and retest

- **Notice contrast.** In light appearance, resolved SwiftUI orange and red
  text had ratios of 2.31:1 and 3.57:1 on the opaque reference backgrounds.
  The selected notice text now uses the primary foreground. Its modeled
  ratios were 5.17–14.94:1 in light and 12.23–14.27:1 in dark appearance,
  considering encoded and linear sRGB compositing. The references resolved
  to a single background color per appearance. The ratios cover those
  reference colors. The demonstration in the app checked the rendered
  missing-input notice in both appearances. [Contrast method reference](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html)
- **Compact Capabilities layout.** The narrow detail panel truncated
  **Prepare Synthetic Example**. The action layout now moves controls onto
  another line as needed. In the compact window, the full label and the
  missing-input warning were visible in light and dark appearance. Zoom
  exposed the inspector and retained both controls. Returning to the
  compact window restored its original size.
- **Keyboard action.** With Full Keyboard Access temporarily enabled,
  Tab and Shift+Tab reached the example button. Space prepared a new
  synthetic copy and enabled **Run Capability**. A separate run of that
  example returned three rows and four columns. The before and after SHA-256 of
  the input matched, and the previously prepared copy retained the same
  SHA-256. The app exposed the completed job and its artifacts in Jobs
  and Results.

## VoiceOver sample

With VoiceOver temporarily enabled, keyboard traversal focused one
representative control in each view. The text below was read from the
macOS VoiceOver caption panel and matched to the focused control in the
accessibility tree. [Apple caption panel guide](https://support.apple.com/guide/voiceover/use-the-braille-and-caption-panel-unac078/mac)

| View | Observed caption |
| --- | --- |
| Dashboard | Open latest run, button |
| Capabilities | Prepare Synthetic Example, button |
| Jobs | Any date, Date, pop up button |
| Results | Reveal artifact manifest.json, button |

The captions identified the action or value and the control role in all four
samples. The capture involved a synthetic run. The review retains the four
isolated caption images and their SHA-256 hashes with the local test output.
VoiceOver and Full Keyboard Access were restored to off.

The local Swift suite passed 448 tests. The retest covers the sampled
controls, colors, and the two window states on the available Mac.
Whole-app accessibility conformance, acoustic quality, and manual use on
other Macs remain unverified.

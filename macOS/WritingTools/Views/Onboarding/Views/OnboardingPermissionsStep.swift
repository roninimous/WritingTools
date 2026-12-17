//
//  OnboardingPermissionsStep.swift
//  WritingTools
//
//  Created by Arya Mirsepasi on 04.11.25.
//

import SwiftUI
import ApplicationServices
import CoreGraphics

struct OnboardingPermissionsStep: View {
  @Binding var isAccessibilityGranted: Bool
  @Binding var isScreenRecordingGranted: Bool
  @Binding var wantsScreenshotOCR: Bool

  var onRefresh: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Required")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)

      PermissionRow(
        icon: "figure.wave.circle.fill",
        title: "Accessibility",
        status: isAccessibilityGranted ? .granted : .missing,
        explanation: """
          Required to simulate ⌘C/⌘V for copying your selection and \
          pasting results back into the original app. WritingTools does \
          not monitor your keystrokes.
          """,
        primaryActionTitle: isAccessibilityGranted ? "Granted" : "Request Access",
        secondaryActionTitle: "Open Settings",
        onPrimary: {
          OnboardingPermissionsHelper.requestAccessibility()
          Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            onRefresh()
          }
        },
        onSecondary: {
          OnboardingPermissionsHelper.openPrivacyPane("Privacy_Accessibility")
        }
      )

      if !isAccessibilityGranted {
        Button("Show Writing Tools in Finder") {
          NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
        .buttonStyle(.link)
        Text("If Writing Tools is missing, drag the selected app from Finder into the Accessibility list in System Settings.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Divider().padding(.vertical, 4)

      Toggle(isOn: $wantsScreenshotOCR) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Enable Screenshot OCR (Optional)")
          Text(
            "If enabled, you can run OCR on screenshot snippets. This requires Screen Recording permission."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
      }
      .toggleStyle(.switch)
      .accessibilityLabel("Enable Screenshot OCR")
      .accessibilityHint("Requires Screen Recording permission to use OCR on screenshots.")

      if wantsScreenshotOCR {
        PermissionRow(
          icon: "rectangle.dashed.and.paperclip",
          title: "Screen Recording (Optional)",
          status: isScreenRecordingGranted ? .granted : .missing,
          explanation: """
            Required only if you use Screenshot OCR. macOS will show a \
            system prompt. You may need to restart the app for changes to \
            take effect. WritingTools does not record or store your \
            screen; it only uses this to capture the area you explicitly \
            select.
            """,
          primaryActionTitle: isScreenRecordingGranted ? "Granted" : "Request Access",
          secondaryActionTitle: "Open Settings",
          onPrimary: {
            OnboardingPermissionsHelper.requestScreenRecording { granted in
              isScreenRecordingGranted = granted
            }
          },
          onSecondary: {
            OnboardingPermissionsHelper.openPrivacyPane("Privacy_ScreenCapture")
          }
        )
      }

      GroupBox {
        VStack(alignment: .leading, spacing: 8) {
          Text("Notes")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
          VStack(alignment: .leading, spacing: 6) {
            Label(
              "You can revoke any permission later in System Settings.",
              systemImage: "info.circle"
            )
            Label(
              "Input Monitoring is NOT required. WritingTools only posts copy/paste commands.",
              systemImage: "checkmark.circle"
            )
          }
          .foregroundStyle(.secondary)
        }
        .padding(8)
      }

      HStack {
        Button("Refresh Status") {
          onRefresh()
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Refresh permission status")
        .help("Recheck current permission statuses.")

        Spacer()

        Button("Open Privacy & Security") {
          OnboardingPermissionsHelper.openPrivacyPane()
        }
        .buttonStyle(.link)
        .accessibilityLabel("Open Privacy and Security settings")
        .help("Open System Settings to manage permissions.")
      }
      .padding(.top, 4)
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      onRefresh()
    }
  }
}

// MARK: - Permission Helpers

struct OnboardingPermissionsHelper {
  @MainActor
  static func openPrivacyPane(_ anchor: String? = nil) {
    let base = "x-apple.systempreferences:com.apple.preference.security"
    let link = base + (anchor.map { "?\($0)" } ?? "")
    if let url = URL(string: link), NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
      NSWorkspace.shared.open(url)
    }
  }

  static func requestAccessibility() {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as CFString
    let options: CFDictionary = [key: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)

    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(200))
      openPrivacyPane("Privacy_Accessibility")
    }
  }

  static func checkScreenRecording() -> Bool {
    CGPreflightScreenCaptureAccess()
  }

  static func requestScreenRecording(completion: @escaping (Bool) -> Void) {
    // CGRequestScreenCaptureAccess may present system UI, so it must run on the main thread.
    let granted = CGRequestScreenCaptureAccess()
    completion(granted)
  }
}

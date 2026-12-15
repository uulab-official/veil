import Foundation

extension HostDashboardModel {
    public func proofPlanStatus() -> WindowsAppRuntimeProofPlanStatus {
        let canRunMultiAppProof = hasLiveAgentConnection
            && health?.capabilities.windowCapture == true
            && health?.capabilities.input == true
            && health?.capabilities.clipboardText == true
            && WindowsAppRuntimeProofCoverageDefaults.targetAppIds.allSatisfy { canLaunchApp(appId: $0) }
        let multiAppProofCommand = canRunMultiAppProof
            ? "veil-vmctl multi-app-proof --json --require-complete"
            : nil

        guard let selectedAppId else {
            return WindowsAppRuntimeProofPlanStatus(
                selectedAppId: nil,
                canRunAppWindowProof: false,
                canRunCoherenceProof: false,
                canRunMVPProof: false,
                canRunMultiAppProof: canRunMultiAppProof,
                recommendedMultiAppProofCommand: multiAppProofCommand,
                reason: "Select a Windows app before running app checks."
            )
        }

        guard hasLiveAgentConnection else {
            return WindowsAppRuntimeProofPlanStatus(
                selectedAppId: selectedAppId,
                canRunAppWindowProof: false,
                canRunCoherenceProof: false,
                canRunMVPProof: false,
                canRunMultiAppProof: canRunMultiAppProof,
                recommendedMultiAppProofCommand: multiAppProofCommand,
                reason: "Wait for the Windows app connection before running app checks."
            )
        }

        guard canLaunchApp(appId: selectedAppId) else {
            return WindowsAppRuntimeProofPlanStatus(
                selectedAppId: selectedAppId,
                canRunAppWindowProof: false,
                canRunCoherenceProof: false,
                canRunMVPProof: false,
                canRunMultiAppProof: canRunMultiAppProof,
                recommendedMultiAppProofCommand: multiAppProofCommand,
                reason: "The selected Windows app is not available for app checks."
            )
        }

        let appWindowCommand = "veil-vmctl app-window-proof --json --app-id \(selectedAppId)"
        let coherenceCommand = "veil-vmctl coherence-proof --json --app-id \(selectedAppId)"
        let mvpCommand = "veil-vmctl mvp-proof --json --app-id \(selectedAppId) --require-proved"

        guard health?.capabilities.windowCapture == true else {
            return WindowsAppRuntimeProofPlanStatus(
                selectedAppId: selectedAppId,
                canRunAppWindowProof: false,
                canRunCoherenceProof: false,
                canRunMVPProof: false,
                canRunMultiAppProof: canRunMultiAppProof,
                recommendedMultiAppProofCommand: multiAppProofCommand,
                reason: "The Windows app connection must support window capture before the window check can run."
            )
        }

        guard health?.capabilities.input == true,
              health?.capabilities.clipboardText == true else {
            return WindowsAppRuntimeProofPlanStatus(
                selectedAppId: selectedAppId,
                canRunAppWindowProof: true,
                canRunCoherenceProof: false,
                canRunMVPProof: false,
                canRunMultiAppProof: canRunMultiAppProof,
                recommendedProofKind: "app-window",
                recommendedProofCommand: appWindowCommand,
                recommendedAppWindowProofCommand: appWindowCommand,
                recommendedMultiAppProofCommand: multiAppProofCommand,
                reason: "The Windows app connection must support input and clipboard before full app checks can run."
            )
        }

        return WindowsAppRuntimeProofPlanStatus(
            selectedAppId: selectedAppId,
            canRunAppWindowProof: true,
            canRunCoherenceProof: true,
            canRunMVPProof: true,
            canRunMultiAppProof: canRunMultiAppProof,
            recommendedProofKind: "mvp",
            recommendedProofCommand: mvpCommand,
            recommendedAppWindowProofCommand: appWindowCommand,
            recommendedCoherenceProofCommand: coherenceCommand,
            recommendedMVPProofCommand: mvpCommand,
            recommendedMultiAppProofCommand: multiAppProofCommand,
            reason: "The Windows app connection can run window, input, and full app checks for the selected app."
        )
    }


    public func proofArtifactStatus(
        diagnosticsDirectory: URL = QEMUVMRuntimeBooter.defaultDiagnosticsDirectory()
    ) -> WindowsAppRuntimeProofArtifactStatus {
        proofArtifactScanner.status(diagnosticsDirectory: diagnosticsDirectory)
    }
}

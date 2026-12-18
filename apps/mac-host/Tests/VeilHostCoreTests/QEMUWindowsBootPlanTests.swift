import Foundation
import Testing

@testable import VeilHostCore

@Suite("QEMU Windows boot plan")
struct QEMUWindowsBootPlanTests {
    @Test("display backend probe parses QEMU help output")
    func displayBackendProbeParsesQEMUHelpOutput() {
        let output = """
        Available display backend types:
        none
        egl-headless
        cocoa,full-screen=on

        Some display backends support suboptions, which can be set with
           -display backend,option=value,option=value...
        """

        #expect(QEMUDisplayBackendProbe.availableBackends(in: output) == [
            "none",
            "egl-headless",
            "cocoa"
        ])
        #expect(QEMUDisplayBackendProbe.supportsBackend("cocoa", in: output))
        #expect(!QEMUDisplayBackendProbe.supportsBackend("sdl", in: output))
    }

    @Test("display backend probe recognizes UTM's headless backend set")
    func displayBackendProbeRecognizesHeadlessBackendSet() {
        let output = """
        Available display backend types:
        none
        egl-headless
        spice-app
        dbus
        """

        #expect(!QEMUDisplayBackendProbe.supportsBackend("cocoa", in: output))
        #expect(QEMUDisplayBackendProbe.availableBackends(in: output) == [
            "none",
            "egl-headless",
            "spice-app",
            "dbus"
        ])
    }

    @Test("default diagnostics stay in application support")
    func defaultDiagnosticsStayInApplicationSupport() {
        // Under tests the root is isolated; `VeilApplicationSupportTests` covers the
        // production root resolving to Application Support/Veil.
        let directory = QEMUVMRuntimeBooter.defaultDiagnosticsDirectory()
        let components = directory.pathComponents

        #expect(directory.deletingLastPathComponent() == VeilApplicationSupport.directory)
        #expect(components.suffix(2).elementsEqual(["Veil", "Diagnostics"]))
        #expect(!components.contains("Downloads"))
    }

    @Test("running QEMU process detector matches disk paths with spaces")
    func runningQEMUProcessDetectorMatchesDiskPathsWithSpaces() {
        let output = """
          60454 /opt/homebrew/bin/qemu-system-aarch64 -name Windows 11 Arm -drive driver=raw,file.driver=file,file.locking=off,file.filename=/Users/bonjin/Virtual Machines/Veil/Windows 11 Arm.img,if=none,id=system -display cocoa -monitor unix:/tmp/vq-81D25B2D.sock,server,nowait -qmp unix:/tmp/vq-FAF748D6.qmp.sock,server,nowait
          70000 /usr/bin/true
        """

        let process = QEMUVMRuntimeBooter.runningProcess(
            attachedToVirtualDiskPath: "/Users/bonjin/Virtual Machines/Veil/Windows 11 Arm.img",
            processListOutput: output
        )

        #expect(process?.pid == 60_454)
        #expect(process?.monitorSocketPath == "/tmp/vq-81D25B2D.sock")
        #expect(process?.qmpSocketPath == "/tmp/vq-FAF748D6.qmp.sock")
    }

    @Test("running QEMU process detector prefers managed backend over shell supervisor")
    func runningQEMUProcessDetectorPrefersManagedBackendOverShellSupervisor() {
        let output = """
          70100 /bin/sh -c '/Users/test/Library/Application Support/Veil/Runtime/bin/qemu-system-aarch64' -drive driver=raw,file.driver=file,file.filename=/Users/test/Virtual Machines/Veil/Windows 11 Arm.img,if=none,id=system -monitor unix:/tmp/vq-supervisor.sock,server,nowait -qmp unix:/tmp/vq-supervisor.qmp.sock,server,nowait & wait
          70101 /Users/test/Library/Application Support/Veil/Runtime/bin/veil-qemu-launcher-utm /Applications/UTM.app/Contents/Frameworks/qemu-aarch64-softmmu.framework/Versions/A/qemu-aarch64-softmmu -drive driver=raw,file.driver=file,file.filename=/Users/test/Virtual Machines/Veil/Windows 11 Arm.img,if=none,id=system -monitor unix:/tmp/vq-backend.sock,server,nowait -qmp unix:/tmp/vq-backend.qmp.sock,server,nowait
        """

        let process = QEMUVMRuntimeBooter.runningProcess(
            attachedToVirtualDiskPath: "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img",
            processListOutput: output
        )

        #expect(process?.pid == 70_101)
        #expect(process?.monitorSocketPath == "/tmp/vq-backend.sock")
        #expect(process?.qmpSocketPath == "/tmp/vq-backend.qmp.sock")
    }

    @Test("builds a Windows 11 Arm install plan")
    func buildsWindowsArmInstallPlan() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        profile.cpuCount = 8
        profile.memoryMB = 12_288

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )

        let plan = try planner.makePlan(for: profile)

        #expect(plan.executablePath == "/opt/homebrew/bin/qemu-system-aarch64")
        #expect(plan.isExecutableAvailable)
        #expect(plan.firmwarePath == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd")
        #expect(plan.isFirmwareAvailable)
        #expect(plan.firmwareVarsTemplatePath == "/opt/homebrew/share/qemu/edk2-arm-vars.fd")
        #expect(plan.isFirmwareVarsTemplateAvailable)
        #expect(plan.firmwareVarsPath == "/Users/test/Virtual Machines/Veil/uefi-vars.fd")
        #expect(plan.isSecureBootFirmwareAvailable == false)
        #expect(plan.tpmEmulatorPath == "/opt/homebrew/bin/swtpm")
        #expect(plan.isTPMEmulatorAvailable)
        #expect(plan.tpmStateDirectoryPath == "/Users/test/Virtual Machines/Veil/tpm")
        #expect(plan.networkAdapter == .usbNet)
        #expect(plan.networkDeviceArgument == "usb-net,netdev=net0")
        #expect(plan.arguments.containsSequence(["-machine", "virt,highmem=on"]))
        #expect(plan.arguments.containsSequence(["-accel", "hvf"]))
        #expect(plan.arguments.containsSequence(["-rtc", "base=localtime"]))
        #expect(plan.arguments.containsSequence(["-drive", "if=pflash,format=raw,readonly=on,file=/opt/homebrew/share/qemu/edk2-aarch64-code.fd"]))
        #expect(plan.arguments.containsSequence(["-drive", "if=pflash,format=raw,file=/Users/test/Virtual Machines/Veil/uefi-vars.fd"]))
        #expect(!plan.arguments.contains("-bios"))
        #expect(plan.arguments.containsSequence(["-chardev", "socket,id=chrtpm,path=/Users/test/Virtual Machines/Veil/tpm/swtpm.sock"]))
        #expect(plan.arguments.containsSequence(["-tpmdev", "emulator,id=tpm0,chardev=chrtpm"]))
        #expect(plan.arguments.containsSequence(["-device", "tpm-tis-device,tpmdev=tpm0,ppi=off"]))
        #expect(plan.arguments.containsSequence(["-boot", "order=d"]))
        #expect(plan.arguments.containsSequence(["-cpu", "host"]))
        #expect(plan.arguments.containsSequence(["-smp", "8"]))
        #expect(plan.arguments.containsSequence(["-m", "12288M"]))
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso,if=none,id=installer,media=cdrom,readonly=on"))
        // The firmware boots from the USB copy; Setup reads install.wim from the AHCI copy.
        #expect(plan.arguments.containsSequence(["-device", "usb-storage,drive=installer"]))
        #expect(plan.arguments.containsSequence(["-device", "ich9-ahci,id=ahci0"]))
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso,if=none,id=installer-sata,media=cdrom,readonly=on"))
        #expect(plan.arguments.containsSequence(["-device", "ide-cd,bus=ahci0.0,drive=installer-sata"]))
        #expect(plan.automaticInstallMediaPath == "/Users/test/Veil Shared/VeilAutoInstall.iso")
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Veil Shared/VeilAutoInstall.iso,if=none,id=autounattend,media=cdrom,readonly=on"))
        #expect(plan.arguments.contains("if=none,id=system,format=raw,file=/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"))
        #expect(plan.arguments.containsSequence(["-device", "nvme,drive=system,serial=veil-system"]))
        #expect(!plan.arguments.containsSequence(["-device", "virtio-blk-pci,drive=system"]))
        // One netdev carrying both host forwards: the guest keeps a single NIC, and both forwards name
        // 127.0.0.1 so neither is reachable from the local network.
        #expect(plan.arguments.containsSequence([
            "-netdev",
            "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444,hostfwd=tcp:127.0.0.1:18445-:445"
        ]))
        #expect(plan.arguments.filter({ $0 == "-netdev" }).count == 1)
        #expect(!plan.arguments.contains(where: { $0.contains("hostfwd=tcp::") }))
        #expect(plan.sharedFolderTransport == .guestSMB)
        #expect(plan.sharedFolderForwardClause == "hostfwd=tcp:127.0.0.1:18445-:445")
        #expect(plan.arguments.containsSequence(["-device", "usb-net,netdev=net0"]))
        #expect(!plan.arguments.containsSequence(["-device", "e1000,netdev=net0"]))
        #expect(!plan.arguments.containsSequence(["-device", "virtio-net-pci,netdev=net0"]))
        #expect(plan.arguments.containsSequence(["-display", "cocoa"]))
        #expect(plan.arguments.containsSequence(["-device", "qemu-xhci,id=usb0,p2=8,p3=8"]))
        #expect(plan.arguments.containsSequence(["-device", "usb-storage,drive=autounattend"]))
        #expect(plan.arguments.containsSequence(["-device", "virtio-rng-pci"]))
        #expect(plan.arguments.contains("ramfb"))
        #expect(plan.arguments.contains("virtio-gpu-pci"))
        #expect(plan.arguments.contains("usb-kbd"))
        #expect(plan.arguments.contains("usb-tablet"))
        #expect(!plan.arguments.contains(where: { $0.hasPrefix("virtio-balloon-pci") }))
        #expect(plan.warnings.isEmpty)
    }

    @Test("attaches the memory balloon only when the profile's cold start chose it")
    func attachesMemoryBalloonFromProfile() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.attachesMemoryBalloon = true
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        #expect(plan.arguments.containsSequence([
            "-device",
            "virtio-balloon-pci,id=veil-balloon,deflate-on-oom=on,guest-stats-polling-interval=5"
        ]))
    }

    @Test("can select an alternate QEMU network adapter for live compatibility probes")
    func canSelectAlternateQEMUNetworkAdapter() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            networkAdapter: .e1000e
        ).makePlan(for: profile)

        #expect(plan.networkAdapter == .e1000e)
        #expect(plan.networkDeviceArgument == "e1000e,netdev=net0")
        #expect(plan.arguments.containsSequence([
            "-netdev",
            "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444,hostfwd=tcp:127.0.0.1:18445-:445"
        ]))
        #expect(plan.arguments.containsSequence(["-device", "e1000e,netdev=net0"]))
        #expect(!plan.arguments.containsSequence(["-device", "usb-net,netdev=net0"]))
    }

    @Test("shares a guest folder over a loopback port forward by default")
    func sharesGuestFolderOverLoopbackForwardByDefault() throws {
        let plan = try Self.sharedFolderPlan()

        #expect(plan.sharedFolderTransport == .guestSMB)
        #expect(plan.sharedFolderForwardClause == "hostfwd=tcp:127.0.0.1:18445-:445")
        #expect(plan.arguments.containsSequence([
            "-netdev",
            "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444,hostfwd=tcp:127.0.0.1:18445-:445"
        ]))
        #expect(plan.warnings.isEmpty)
    }

    @Test("adds no port forward when live folder sharing is turned off")
    func addsNoForwardWhenSharingDisabled() throws {
        let plan = try Self.sharedFolderPlan(transport: .disabled)

        #expect(plan.sharedFolderTransport == .disabled)
        #expect(plan.sharedFolderForwardClause == nil)
        #expect(plan.arguments.containsSequence(["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444"]))
        #expect(!plan.arguments.contains(where: { $0.contains("18445") }))
        #expect(plan.warnings.isEmpty)
    }

    @Test("adds no port forward for the host-served transport")
    func addsNoForwardForHostServedTransport() throws {
        let plan = try Self.sharedFolderPlan(transport: .hostSMB)

        // The guest reaches a host-served share through the usermode gateway, so there is nothing to
        // forward. A forward here would be unexplained plumbing.
        #expect(plan.sharedFolderForwardClause == nil)
        #expect(!plan.arguments.contains(where: { $0.contains("18445") }))
    }

    @Test("drops the shared folder rather than the VM when the host port is taken")
    func dropsSharedFolderWhenHostPortTaken() throws {
        let plan = try Self.sharedFolderPlan(isHostPortAvailable: false)

        // QEMU exits at startup when it cannot bind a hostfwd port. A shared folder is not worth
        // trading a bootable Windows for, so the forward is dropped and the loss is reported.
        #expect(plan.sharedFolderTransport == .guestSMB)
        #expect(plan.sharedFolderForwardClause == nil)
        #expect(plan.arguments.containsSequence(["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:18444-:18444"]))
        #expect(plan.warnings.contains(where: { $0.contains("18445") }))
        #expect(plan.warnings.contains(where: { $0.contains("was unavailable when this plan was built") }))
    }

    @Test("keeps the guest on one network device however many host ports are mapped")
    func keepsGuestOnOneNetworkDevice() throws {
        for transport in QEMUWindowsSharedFolderTransport.allCases {
            let plan = try Self.sharedFolderPlan(transport: transport)

            #expect(plan.arguments.filter({ $0 == "-netdev" }).count == 1, "\(transport.rawValue)")
            #expect(plan.arguments.filter({ $0.hasPrefix("user,id=net") }).count == 1, "\(transport.rawValue)")
        }
    }

    @Test("never binds a host forward to every interface")
    func neverBindsForwardToEveryInterface() throws {
        for transport in QEMUWindowsSharedFolderTransport.allCases {
            for isHostPortAvailable in [true, false] {
                let plan = try Self.sharedFolderPlan(
                    transport: transport,
                    isHostPortAvailable: isHostPortAvailable
                )

                // An empty host address in a hostfwd clause binds every interface, which published the
                // guest agent's unauthenticated control channel to the local network.
                #expect(
                    !plan.arguments.contains(where: { $0.contains("hostfwd=tcp::") }),
                    "\(transport.rawValue) available=\(isHostPortAvailable)"
                )
            }
        }
    }

    private static func sharedFolderPlan(
        transport: QEMUWindowsSharedFolderTransport = .guestSMB,
        isHostPortAvailable: Bool = true
    ) throws -> QEMUWindowsBootPlan {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        return try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            sharedFolderTransport: transport,
            isSharedFolderHostPortAvailable: isHostPortAvailable
        ).makePlan(for: profile)
    }

    @Test("attaches Intel HD Audio duplex sound by default")
    func attachesIntelHDAudioByDefault() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        #expect(plan.audioDevice == .intelHDA)
        #expect(plan.audioBackendArgument == "coreaudio,id=veilaudio")
        #expect(plan.arguments.containsSequence(["-audiodev", "coreaudio,id=veilaudio"]))
        #expect(plan.arguments.containsSequence(["-device", "intel-hda"]))
        #expect(plan.arguments.containsSequence(["-device", "hda-duplex,audiodev=veilaudio"]))
    }

    @Test("declares the audio backend before the device that references it")
    func declaresAudioBackendBeforeDevice() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        // QEMU refuses to start when a device references an audiodev id that has not been declared.
        let backendIndex = try #require(plan.arguments.firstIndex(of: "-audiodev"))
        let codecIndex = try #require(plan.arguments.firstIndex(of: "hda-duplex,audiodev=veilaudio"))
        #expect(backendIndex < codecIndex)
    }

    @Test("can route guest audio through the existing USB controller")
    func canRouteGuestAudioThroughUSB() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            audioDevice: .usbAudio
        ).makePlan(for: profile)

        #expect(plan.audioDevice == .usbAudio)
        #expect(plan.arguments.containsSequence(["-device", "usb-audio,audiodev=veilaudio"]))
        #expect(!plan.arguments.containsSequence(["-device", "intel-hda"]))
        // usb-audio needs the xHCI controller to already exist on the bus.
        let controllerIndex = try #require(plan.arguments.firstIndex(of: "qemu-xhci,id=usb0,p2=8,p3=8"))
        let audioIndex = try #require(plan.arguments.firstIndex(of: "usb-audio,audiodev=veilaudio"))
        #expect(controllerIndex < audioIndex)
    }

    @Test("omits every audio argument when guest sound is disabled")
    func omitsAudioArgumentsWhenDisabled() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            audioDevice: .disabled
        ).makePlan(for: profile)

        // A QEMU build without CoreAudio fails to start if any audio backend is requested, so
        // disabling has to remove the backend too, not just the device.
        #expect(plan.audioDevice == .disabled)
        #expect(plan.audioBackendArgument == nil)
        #expect(!plan.arguments.contains("-audiodev"))
        #expect(!plan.arguments.contains("intel-hda"))
        #expect(!plan.arguments.contains("usb-audio,audiodev=veilaudio"))
    }

    @Test("selects guest audio from the environment and warns on unsupported values")
    func selectsGuestAudioFromEnvironment() {
        #expect(QEMUWindowsAudioDevice.selected(from: nil).device == .intelHDA)
        #expect(QEMUWindowsAudioDevice.selected(from: nil).isExplicit == false)
        #expect(QEMUWindowsAudioDevice.selected(from: "  usb-audio  ").device == .usbAudio)
        #expect(QEMUWindowsAudioDevice.selected(from: "none").device == .disabled)
        #expect(QEMUWindowsAudioDevice.selected(from: "none").isExplicit)

        let unsupported = QEMUWindowsAudioDevice.selected(from: "sb16")
        #expect(unsupported.device == .intelHDA)
        #expect(unsupported.isExplicit)
        #expect(unsupported.warning?.contains("VEIL_QEMU_AUDIO_DEVICE=sb16") == true)
    }

    @Test("warns when guest audio is explicitly disabled through the environment")
    func warnsWhenGuestAudioDisabledThroughEnvironment() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            fileExists: { path in
                path == "/opt/homebrew/bin/qemu-system-aarch64"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
            },
            environment: [
                QEMUWindowsAudioDevice.environmentVariableName: "none"
            ]
        )

        #expect(plan.audioDevice == .disabled)
        #expect(plan.warnings.contains { $0.contains("Windows guest audio is disabled") })
    }

    @Test("attaches optional Windows driver media")
    func attachesOptionalWindowsDriverMedia() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.driverMediaPath = "/Users/test/Downloads/virtio-win.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )

        let plan = try planner.makePlan(for: profile)

        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Downloads/virtio-win.iso,if=none,id=drivers,media=cdrom,readonly=on"))
        #expect(plan.arguments.containsSequence(["-device", "usb-storage,drive=drivers"]))
    }

    @Test("attaches the downloaded virtio-win ISO from Application Support as driver media")
    func attachesDownloadedVirtioWinMedia() throws {
        let mediaPath = "/Users/test/Library/Application Support/Veil/Downloads/\(VirtioWinDriverMedia.fileName)"
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Library/Application Support/Veil/Downloads/Win11_Arm64.iso"
        profile.driverMediaPath = mediaPath
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            }
        )

        #expect(plan.networkAdapter == .virtioNetPCI)
        #expect(plan.arguments.containsSequence(["-device", "virtio-net-pci,netdev=net0"]))
        #expect(!plan.arguments.containsSequence(["-device", "usb-net,netdev=net0"]))
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=\(mediaPath),if=none,id=drivers,media=cdrom,readonly=on"))
        #expect(plan.arguments.containsSequence(["-device", "usb-storage,drive=drivers"]))
    }

    @Test("local QEMU plan factory selects VirtIO networking when driver media is configured")
    func localQEMUPlanFactorySelectsVirtIONetworkingWhenDriverMediaIsConfigured() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.driverMediaPath = "/Users/test/Downloads/virtio-win.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            }
        )

        #expect(plan.networkAdapter == .virtioNetPCI)
        #expect(plan.networkDeviceArgument == "virtio-net-pci,netdev=net0")
        #expect(plan.arguments.containsSequence(["-device", "virtio-net-pci,netdev=net0"]))
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Downloads/virtio-win.iso,if=none,id=drivers,media=cdrom,readonly=on"))
        #expect(plan.warnings.contains { $0.contains("Using virtio-net-pci because driver media is configured") })
    }

    @Test("rejects profiles without installer media")
    func rejectsMissingInstallerMedia() {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )

        #expect(throws: QEMUWindowsBootPlanError.missingInstallerMedia) {
            _ = try planner.makePlan(for: profile)
        }
    }

    @Test("installed Windows boots from disk with guest support media attached")
    func installedWindowsPlanKeepsGuestSupportMediaAttached() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.windowsInstalled = true
        profile.guestAgentVersion = "0.1.0"
        profile.installerMediaPath = nil
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: true,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        ).makePlan(for: profile)

        #expect(plan.arguments.containsSequence(["-boot", "order=c"]))
        #expect(plan.automaticInstallMediaPath == "/Users/test/Veil Shared/VeilAutoInstall.iso")
        #expect(!plan.arguments.contains { $0.contains("id=installer") })
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Veil Shared/VeilAutoInstall.iso,if=none,id=autounattend,media=cdrom,readonly=on"))
        #expect(plan.arguments.contains("if=none,id=system,format=raw,file=/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"))
        #expect(plan.summary.contains("Windows installer ISO is detached"))
    }

    @Test("installed Windows without guest agent keeps only agent media attached")
    func installedWindowsWithoutGuestAgentKeepsOnlyAgentMediaAttached() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.windowsInstalled = true
        profile.installerMediaPath = nil
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        #expect(plan.arguments.containsSequence(["-boot", "order=c"]))
        #expect(!plan.arguments.contains { $0.contains("id=installer") })
        #expect(plan.automaticInstallMediaPath == "/Users/test/Veil Shared/VeilAutoInstall.iso")
        #expect(plan.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Veil Shared/VeilAutoInstall.iso,if=none,id=autounattend,media=cdrom,readonly=on"))
    }

    @Test("warns when QEMU executable is unavailable")
    func warnsWhenExecutableUnavailable() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: false,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        )

        let plan = try planner.makePlan(for: profile)

        #expect(plan.isExecutableAvailable == false)
        #expect(plan.warnings.contains("qemu-system-aarch64 is not available at /opt/homebrew/bin/qemu-system-aarch64. Install QEMU locally or set VEIL_QEMU_SYSTEM_AARCH64 before executing this plan."))
    }

    @Test("doctor passes when every QEMU prerequisite is ready")
    func doctorPassesWhenReady() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/bin/qemu-system-aarch64"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
                    || path == "/Users/test/Virtual Machines/Veil/tpm"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)

        #expect(report.overallState == .ready)
        #expect(report.isServerBacked == false)
        #expect(report.checks.map(\.id) == [
            "vm-profile",
            "installer-media",
            "automatic-install-media",
            "system-disk",
            "qemu-executable",
            "uefi-firmware",
            "secure-boot",
            "tpm-emulator",
            "hvf-plan",
            "shared-folder"
        ])
        #expect(report.checks.filter { $0.id != "secure-boot" }.allSatisfy { $0.state == .passed })
        #expect(report.checks.first { $0.id == "secure-boot" }?.state == .warning)
        #expect(report.nextActions.contains("Run veil-vmctl qemu-start to launch Windows with Veil's embedded display."))
        #expect(report.nextActions.contains("Run veil-vmctl qemu-smoke --json --seconds 120 and confirm Windows Setup no longer reports Secure Boot before marking Secure Boot support complete."))
    }

    @Test("local QEMU plan factory discovers swtpm and derives TPM state next to the disk")
    func localQEMUPlanFactoryDiscoversTPM() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            }
        )

        #expect(plan.firmwareVarsTemplatePath == "/opt/homebrew/share/qemu/edk2-arm-vars.fd")
        #expect(plan.isFirmwareVarsTemplateAvailable)
        #expect(plan.firmwareVarsPath == "/Users/test/Virtual Machines/Veil/uefi-vars.fd")
        #expect(plan.arguments.containsSequence(["-drive", "if=pflash,format=raw,file=/Users/test/Virtual Machines/Veil/uefi-vars.fd"]))
        #expect(plan.tpmEmulatorPath == "/opt/homebrew/bin/swtpm")
        #expect(plan.isTPMEmulatorAvailable)
        #expect(plan.tpmStateDirectoryPath == "/Users/test/Virtual Machines/Veil/tpm")
        #expect(plan.arguments.containsSequence(["-device", "tpm-tis-device,tpmdev=tpm0,ppi=off"]))
    }

    @Test("local QEMU plan factory honors an explicit TPM runtime override")
    func localQEMUPlanFactoryHonorsExplicitTPMRuntimeOverride() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let tpmPath = "/Users/test/Veil Runtime/swtpm"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == tpmPath
            },
            environment: [LocalQEMUWindowsBootPlanFactory.tpmEmulatorEnvironmentKey: tpmPath]
        )

        #expect(plan.tpmEmulatorPath == tpmPath)
        #expect(plan.isTPMEmulatorAvailable)
        #expect(plan.arguments.containsSequence(["-device", "tpm-tis-device,tpmdev=tpm0,ppi=off"]))
    }

    @Test("local QEMU plan factory accepts network adapter environment override")
    func localQEMUPlanFactoryAcceptsNetworkAdapterEnvironmentOverride() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            },
            isHostPortFree: { _ in true },
            environment: [
                QEMUWindowsNetworkAdapter.environmentVariableName: "e1000e"
            ]
        )

        #expect(plan.networkAdapter == .e1000e)
        #expect(plan.networkDeviceArgument == "e1000e,netdev=net0")
        #expect(plan.arguments.containsSequence(["-device", "e1000e,netdev=net0"]))
        #expect(plan.warnings.isEmpty)
    }

    @Test("local QEMU plan factory keeps explicit network override when driver media is configured")
    func localQEMUPlanFactoryKeepsExplicitNetworkOverrideWhenDriverMediaIsConfigured() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.driverMediaPath = "/Users/test/Downloads/virtio-win.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            },
            isHostPortFree: { _ in true },
            environment: [
                QEMUWindowsNetworkAdapter.environmentVariableName: "e1000e"
            ]
        )

        #expect(plan.networkAdapter == .e1000e)
        #expect(plan.networkDeviceArgument == "e1000e,netdev=net0")
        #expect(plan.arguments.containsSequence(["-device", "e1000e,netdev=net0"]))
        #expect(!plan.warnings.contains { $0.contains("Using virtio-net-pci because driver media is configured") })
    }

    @Test("local QEMU plan factory warns and falls back for unsupported network adapter override")
    func localQEMUPlanFactoryWarnsAndFallsBackForUnsupportedNetworkAdapterOverride() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            },
            isHostPortFree: { _ in true },
            environment: [
                QEMUWindowsNetworkAdapter.environmentVariableName: "bad-nic"
            ]
        )

        #expect(plan.networkAdapter == .usbNet)
        #expect(plan.networkDeviceArgument == "usb-net,netdev=net0")
        #expect(plan.arguments.containsSequence(["-device", "usb-net,netdev=net0"]))
        #expect(plan.warnings.count == 1)
        #expect(plan.warnings[0].contains("Ignoring unsupported VEIL_QEMU_NETWORK_DEVICE=bad-nic."))
    }

    @Test("local QEMU plan factory keeps Secure Boot incomplete when only secure vars are available")
    func localQEMUPlanFactoryKeepsSecureBootIncompleteWithOnlySecureVars() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            },
            secureVarsTemplatePaths: [
                "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd"
            ],
            isHostPortFree: { _ in true }
        )

        #expect(plan.firmwarePath == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd")
        #expect(plan.firmwareVarsTemplatePath == "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd")
        #expect(plan.isSecureBootFirmwareAvailable == false)
        #expect(plan.warnings.isEmpty)
    }

    @Test("local QEMU plan factory uses secure code and vars as a pair")
    func localQEMUPlanFactoryUsesSecureCodeAndVarsAsPair() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-secure-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            },
            secureVarsTemplatePaths: [
                "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd"
            ]
        )

        #expect(plan.firmwarePath == "/opt/homebrew/share/qemu/edk2-aarch64-secure-code.fd")
        #expect(plan.firmwareVarsTemplatePath == "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd")
        #expect(plan.isSecureBootFirmwareAvailable)
        #expect(plan.arguments.containsSequence(["-drive", "if=pflash,format=raw,readonly=on,file=/opt/homebrew/share/qemu/edk2-aarch64-secure-code.fd"]))
    }

    @Test("local QEMU plan factory handles empty firmware vars candidate lists")
    func localQEMUPlanFactoryHandlesEmptyFirmwareVarsCandidateLists() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let plan = try LocalQEMUWindowsBootPlanFactory.makePlan(
            for: profile,
            architecture: "arm64",
            minimumOSSupported: true,
            providerProbe: VMRuntimeProviderProbe(
                environment: [:],
                fileExists: { $0 == "/opt/homebrew/bin/qemu-system-aarch64" },
                executableVersion: { _ in "QEMU emulator version 11.0.2" }
            ),
            fileExists: { path in
                path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
            },
            secureVarsTemplatePaths: [],
            firmwareVarsTemplatePaths: []
        )

        #expect(plan.firmwareVarsTemplatePath == "/opt/homebrew/share/qemu/edk2-arm-vars.fd")
        #expect(plan.isFirmwareVarsTemplateAvailable == false)
        #expect(plan.isSecureBootFirmwareAvailable == false)
    }

    @Test("doctor warns when secure boot vars are available but not live verified")
    func doctorWarnsWhenSecureBootVarsAreAvailableButNotLiveVerified() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-secure-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: true,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/bin/qemu-system-aarch64"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-secure-code.fd"
                    || path == "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
                    || path == "/Users/test/Virtual Machines/Veil/tpm"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)
        let secureBootCheck = try #require(report.checks.first { $0.id == "secure-boot" })

        #expect(report.overallState == .ready)
        #expect(secureBootCheck.state == .warning)
        #expect(secureBootCheck.detail == "AArch64 EDK2 secure variable template is available, but Secure Boot is not proven until a live Windows setup smoke passes the requirement check.")
    }

    @Test("doctor warns when secure vars are available without secure code")
    func doctorWarnsWhenSecureVarsAreAvailableWithoutSecureCode() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/bin/qemu-system-aarch64"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/Users/test/Library/Application Support/Veil/Firmware/edk2-arm-secure-vars.fd"
                    || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
                    || path == "/Users/test/Virtual Machines/Veil/tpm"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)
        let secureBootCheck = try #require(report.checks.first { $0.id == "secure-boot" })

        #expect(report.overallState == .ready)
        #expect(secureBootCheck.state == .warning)
        #expect(secureBootCheck.detail == "AArch64 EDK2 secure variable template is available, but matching edk2-aarch64-secure-code.fd is missing.")
        #expect(report.nextActions.contains("Provide edk2-aarch64-secure-code.fd alongside edk2-arm-secure-vars.fd before rerunning Windows Setup smoke."))
    }

    @Test("doctor blocks when UEFI vars store is missing")
    func doctorBlocksWhenUEFIVarsStoreIsMissing() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/bin/qemu-system-aarch64"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                    || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                    || path == "/opt/homebrew/bin/swtpm"
                    || path == "/Users/test/Virtual Machines/Veil/tpm"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)
        let firmwareCheck = try #require(report.checks.first { $0.id == "uefi-firmware" })

        #expect(report.overallState == .blocked)
        #expect(firmwareCheck.state == .blocked)
        #expect(firmwareCheck.detail == "Writable Arm UEFI variable store is missing at /Users/test/Virtual Machines/Veil/uefi-vars.fd.")
        #expect(report.nextActions.contains("Run veil-vmctl prepare --installer /path/to/Windows.iso to create Veil's writable UEFI variable store."))
    }

    @Test("doctor blocks when QEMU executable is missing")
    func doctorBlocksWhenQEMUExecutableIsMissing() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: false,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)
        let qemuCheck = try #require(report.checks.first { $0.id == "qemu-executable" })

        #expect(report.overallState == .blocked)
        #expect(qemuCheck.state == .blocked)
        #expect(qemuCheck.detail == "qemu-system-aarch64 is not available at /opt/homebrew/bin/qemu-system-aarch64.")
        #expect(report.nextActions.contains("Install QEMU with Homebrew or set VEIL_QEMU_SYSTEM_AARCH64 to the local qemu-system-aarch64 path."))
    }

    @Test("doctor blocks when TPM emulator is missing")
    func doctorBlocksWhenTPMEmulatorIsMissing() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: false,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/bin/qemu-system-aarch64"
                    || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)
        let tpmCheck = try #require(report.checks.first { $0.id == "tpm-emulator" })

        #expect(report.overallState == .blocked)
        #expect(tpmCheck.state == .blocked)
        #expect(tpmCheck.detail == "swtpm is not available at /opt/homebrew/bin/swtpm.")
        #expect(report.nextActions.contains("Install swtpm locally so Veil can attach a TPM 2.0 emulator for Windows 11 setup."))
    }

    @Test("doctor blocks when UEFI firmware is missing")
    func doctorBlocksWhenFirmwareIsMissing() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"

        let planner = QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: false
        )
        let plan = try planner.makePlan(for: profile)
        let doctor = QEMUWindowsReadinessDoctor(
            fileExists: { path in
                path == "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
                    || path == "/Users/test/Veil Shared/VeilAutoInstall.iso"
                    || path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                    || path == "/opt/homebrew/bin/qemu-system-aarch64"
            }
        )

        let report = doctor.makeReport(profile: profile, plan: plan)
        let firmwareCheck = try #require(report.checks.first { $0.id == "uefi-firmware" })

        #expect(plan.warnings.contains("QEMU Arm UEFI firmware is not available at /opt/homebrew/share/qemu/edk2-aarch64-code.fd. Install QEMU from Homebrew or point Veil at an edk2-aarch64-code.fd file."))
        #expect(report.overallState == .blocked)
        #expect(firmwareCheck.state == .blocked)
        #expect(firmwareCheck.detail == "Arm UEFI firmware is not available at /opt/homebrew/share/qemu/edk2-aarch64-code.fd.")
        #expect(report.nextActions.contains("Install QEMU from Homebrew or point Veil at edk2-aarch64-code.fd and edk2-arm-vars.fd before launching Windows setup."))
    }

    @Test("smoke analyzer reports UEFI shell fallback with boot timeout evidence")
    func smokeAnalyzerReportsUEFIShellFallback() {
        let serialOutput = """
        BdsDxe: starting Boot0001 "UEFI QEMU QEMU USB HARDDRIVE 1-0000:00:01.0-1"
        Error: Image at 001BC344000 start failed: Time out
        BdsDxe: failed to start Boot0001 "UEFI QEMU QEMU USB HARDDRIVE 1-0000:00:01.0-1": Time out
        UEFI Interactive Shell v2.2
        Shell>
        """

        let report = QEMUWindowsBootSmokeAnalyzer.makeReport(
            durationSeconds: 45,
            processOutput: "",
            serialOutput: serialOutput,
            didRemainRunningUntilTimeout: true,
            serialLogPath: "/tmp/serial.log",
            processLogPath: "/tmp/process.log",
            consoleScreenshotPath: "/tmp/qemu-console.png"
        )

        #expect(report.outcome == .uefiShell)
        #expect(report.evidence.contains("boot-image-timeout"))
        #expect(report.evidence.contains("uefi-shell"))
        #expect(report.consoleScreenshotPath == "/tmp/qemu-console.png")
        #expect(report.detail == "QEMU reached Arm UEFI, but Windows Setup did not start and firmware fell back to the EDK II shell.")
        #expect(report.nextActions.contains("Confirm the installer ISO is attached as the first bootable USB/CD-ROM device and contains efi/boot/bootaa64.efi."))
        #expect(report.nextActions.contains("Open the console screenshot and serial log together to compare the visible firmware state with the boot text."))
    }

    @Test("smoke analyzer reports argument failures before firmware")
    func smokeAnalyzerReportsArgumentFailure() {
        let report = QEMUWindowsBootSmokeAnalyzer.makeReport(
            durationSeconds: 5,
            processOutput: "qemu-system-aarch64: -accel hvf: Addressing limited to 32 bits",
            serialOutput: "",
            didRemainRunningUntilTimeout: false,
            serialLogPath: "/tmp/serial.log",
            processLogPath: "/tmp/process.log",
            consoleScreenshotPath: "/tmp/qemu-console.png"
        )

        #expect(report.outcome == .argumentFailure)
        #expect(report.evidence == ["qemu-argument-error"])
        #expect(report.consoleScreenshotPath == "/tmp/qemu-console.png")
        #expect(report.nextActions.contains("Open the process log and fix the rejected QEMU argument or local resource path before retrying."))
    }

    @Test("smoke analyzer ignores expected timeout termination text")
    func smokeAnalyzerIgnoresExpectedTerminationText() {
        let report = QEMUWindowsBootSmokeAnalyzer.makeReport(
            durationSeconds: 25,
            processOutput: "qemu-system-aarch64: terminating on signal 15 from pid 4766",
            serialOutput: "Error: Image at 0027C344000 start failed: Time out\nUEFI Interactive Shell v2.2\nShell>",
            didRemainRunningUntilTimeout: true,
            serialLogPath: "/tmp/serial.log",
            processLogPath: "/tmp/process.log",
            consoleScreenshotPath: "/tmp/qemu-console.png"
        )

        #expect(report.outcome == .uefiShell)
        #expect(report.evidence == ["boot-image-timeout", "uefi-shell"])
    }

    @Test("smoke analyzer reports boot prompt key evidence")
    func smokeAnalyzerReportsBootPromptKeyEvidence() {
        let report = QEMUWindowsBootSmokeAnalyzer.makeReport(
            durationSeconds: 25,
            processOutput: "qemu-system-aarch64: terminating on signal 15 from pid 4766",
            serialOutput: "Error: Image at 0027C344000 start failed: Time out\nUEFI Interactive Shell v2.2\nShell>",
            didRemainRunningUntilTimeout: true,
            serialLogPath: "/tmp/serial.log",
            processLogPath: "/tmp/process.log",
            consoleScreenshotPath: "/tmp/qemu-console.png",
            runEvidence: ["boot-prompt-key-sent"]
        )

        #expect(report.outcome == .uefiShell)
        #expect(report.evidence == ["boot-prompt-key-sent", "boot-image-timeout", "uefi-shell"])
        #expect(report.nextActions.contains("The smoke run already sent boot prompt key input; inspect the console screenshot before changing the device recipe."))
    }

    @Test("smoke analyzer records TPM evidence from firmware output")
    func smokeAnalyzerRecordsTPMEvidence() {
        let report = QEMUWindowsBootSmokeAnalyzer.makeReport(
            durationSeconds: 120,
            processOutput: "",
            serialOutput: "SyncPcrAllocationsAndPcrMask!\nTpm2GetCapabilityPcrs - 00000004\nalg - B",
            didRemainRunningUntilTimeout: true,
            serialLogPath: "/tmp/serial.log",
            processLogPath: "/tmp/process.log",
            consoleScreenshotPath: "/tmp/qemu-console.png",
            runEvidence: ["boot-prompt-key-sent"]
        )

        #expect(report.outcome == .runningNoDecision)
        #expect(report.evidence.contains("tpm2-detected"))
    }

    @Test("smoke planner converts the interactive plan into a headless bounded smoke run")
    func smokePlannerBuildsHeadlessArguments() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        let arguments = QEMUWindowsBootSmokePlanner().makeArguments(
            from: plan,
            serialLogPath: "/tmp/veil-qemu-smoke.serial.log",
            monitorSocketPath: "/tmp/veil-qemu-smoke.sock",
            qmpSocketPath: "/tmp/veil-qemu-smoke.qmp.sock"
        )

        #expect(arguments.contains("-snapshot"))
        #expect(arguments.containsSequence(["-display", "none"]))
        #expect(arguments.containsSequence(["-serial", "file:/tmp/veil-qemu-smoke.serial.log"]))
        #expect(arguments.containsSequence(["-monitor", "unix:/tmp/veil-qemu-smoke.sock,server,nowait"]))
        #expect(arguments.containsSequence(["-qmp", "unix:/tmp/veil-qemu-smoke.qmp.sock,server,nowait"]))
        #expect(arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Virtual Machines/Veil/Windows 11 Arm.img,if=none,id=system"))
        #expect(!arguments.contains("cocoa"))
    }

    @Test("launch planner keeps visible display and attaches monitor without snapshot mode")
    func launchPlannerBuildsVisiblePersistentArguments() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        let arguments = QEMUWindowsBootLaunchPlanner().makeArguments(
            from: plan,
            serialLogPath: "/tmp/veil-qemu-launch.serial.log",
            monitorSocketPath: "/tmp/veil-qemu-launch.sock",
            qmpSocketPath: "/tmp/veil-qemu-launch.qmp.sock"
        )

        #expect(!arguments.contains("-snapshot"))
        #expect(arguments.containsSequence(["-display", "cocoa"]))
        #expect(arguments.containsSequence(["-serial", "file:/tmp/veil-qemu-launch.serial.log"]))
        #expect(arguments.containsSequence(["-monitor", "unix:/tmp/veil-qemu-launch.sock,server,nowait"]))
        #expect(arguments.containsSequence(["-qmp", "unix:/tmp/veil-qemu-launch.qmp.sock,server,nowait"]))
        #expect(arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=/Users/test/Virtual Machines/Veil/Windows 11 Arm.img,if=none,id=system"))
    }

    @Test("launch planner supports headless embedded preview display")
    func launchPlannerSupportsHeadlessEmbeddedPreviewDisplay() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        let arguments = QEMUWindowsBootLaunchPlanner().makeArguments(
            from: plan,
            serialLogPath: "/tmp/veil-qemu-launch.serial.log",
            monitorSocketPath: "/tmp/veil-qemu-launch.sock",
            qmpSocketPath: "/tmp/veil-qemu-launch.qmp.sock",
            displayMode: .headless
        )

        #expect(arguments.containsSequence(["-display", "none"]))
        #expect(!arguments.containsSequence(["-display", "cocoa"]))
        #expect(!arguments.contains("-snapshot"))
        #expect(arguments.containsSequence(["-monitor", "unix:/tmp/veil-qemu-launch.sock,server,nowait"]))
        #expect(arguments.containsSequence(["-qmp", "unix:/tmp/veil-qemu-launch.qmp.sock,server,nowait"]))
    }

    @Test("launch planner supports VNC loopback embedded display endpoint")
    func launchPlannerSupportsVNCLoopbackEmbeddedDisplayEndpoint() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        let arguments = QEMUWindowsBootLaunchPlanner().makeArguments(
            from: plan,
            serialLogPath: "/tmp/veil-qemu-launch.serial.log",
            monitorSocketPath: "/tmp/veil-qemu-launch.sock",
            qmpSocketPath: "/tmp/veil-qemu-launch.qmp.sock",
            displayMode: .vncLoopback,
            vncDisplay: 7
        )

        #expect(arguments.containsSequence(["-display", "none"]))
        #expect(arguments.containsSequence(["-vnc", "127.0.0.1:7"]))
        #expect(!arguments.containsSequence(["-display", "cocoa"]))
        #expect(arguments.containsSequence(["-qmp", "unix:/tmp/veil-qemu-launch.qmp.sock,server,nowait"]))
    }

    @Test("launch planner can prefer the installed disk after Windows setup has started")
    func launchPlannerCanPreferInstalledDiskAfterSetupHasStarted() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = "/Users/test/Downloads/Win11_25H2_Korean_Arm64_v2.iso"
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true
        ).makePlan(for: profile)

        let arguments = QEMUWindowsBootLaunchPlanner().makeArguments(
            from: plan,
            serialLogPath: "/tmp/veil-qemu-launch.serial.log",
            monitorSocketPath: "/tmp/veil-qemu-launch.sock",
            qmpSocketPath: "/tmp/veil-qemu-launch.qmp.sock",
            bootDiskFirst: true
        )

        #expect(arguments.containsSequence(["-boot", "order=c"]))
        #expect(!arguments.containsSequence(["-boot", "order=d"]))
    }

    @Test("installer boot key policy keeps staged disks on installer media")
    func installerBootKeyPolicyKeepsStagedDisksOnInstallerMedia() {
        #expect(QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            windowsInstalled: false,
            virtualDiskAllocatedBytes: nil
        ))
        #expect(QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            windowsInstalled: false,
            virtualDiskAllocatedBytes: 16 * 1024
        ))
        #expect(QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            windowsInstalled: false,
            virtualDiskAllocatedBytes: 7 * 1_024 * 1_024 * 1_024
        ))
        #expect(!QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            windowsInstalled: false,
            virtualDiskAllocatedBytes: 8 * 1_024 * 1_024 * 1_024
        ))
        #expect(QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            windowsInstalled: false,
            virtualDiskAllocatedBytes: 2 * 1024 * 1024 * 1024
        ))
        #expect(!QEMUWindowsInstallerBootPolicy.shouldSendBootKey(
            windowsInstalled: true,
            virtualDiskAllocatedBytes: 16 * 1024
        ))
    }

    @Test("boot prompt automation keeps pressing long enough for a slow installer prompt")
    func bootPromptAutomationCoversSlowPrompt() {
        #expect(QEMUWindowsBootPromptAutomation().maxSendCount == 120)
    }

    @Test("boot key presses stop once the installer media starts loading boot.wim")
    func installerBootStartedFromBlockstats() {
        func blockstats(installerReadBytes: Int64) -> String {
            """
            system: idle_time_ns=0\r
                                      bytes       operations            total_time_ns     merged\r
            Read:                  90000000              120                  5000000          0\r
            Write:                        0                0                        0          0\r
            \r
            installer: idle_time_ns=10\r
                                      bytes       operations            total_time_ns     merged\r
            Read:            \(installerReadBytes)               20                  1000000          0\r
            Write:                        0                0                        0          0\r
            Flush:                                         0                        0\r
            \r
            autounattend: idle_time_ns=0\r
                                      bytes       operations            total_time_ns     merged\r
            Read:                  70000000                5                    10000          0\r
            """
        }

        #expect(QEMUWindowsBootPromptAutomation.readBytes(driveID: "installer", blockstats: blockstats(installerReadBytes: 1_048_576)) == 1_048_576)
        #expect(!QEMUWindowsBootPromptAutomation.installerBootHasStarted(blockstats: blockstats(installerReadBytes: 1_048_576)))
        #expect(QEMUWindowsBootPromptAutomation.installerBootHasStarted(blockstats: blockstats(installerReadBytes: 660_023_806)))
        #expect(QEMUWindowsBootPromptAutomation.readBytes(driveID: "missing", blockstats: blockstats(installerReadBytes: 1)) == nil)
        #expect(!QEMUWindowsBootPromptAutomation.installerBootHasStarted(blockstats: "Error: no QEMU"))
    }

    @Test("smoke boot prompt automation sends bounded key attempts")
    func smokeBootPromptAutomationSendsBoundedKeyAttempts() {
        var automation = QEMUWindowsBootPromptAutomation(maxSendCount: 12)
        let monitorSocketURL = URL(fileURLWithPath: "/tmp/veil-qemu-smoke.sock")
        var sentPaths: [String] = []
        var sendResults: [Bool] = []

        for elapsedSecond in [0, 1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14] {
            let didSend = automation.tick(elapsedSeconds: elapsedSecond, monitorSocketURL: monitorSocketURL) { url in
                sentPaths.append(url.path)
                return true
            }
            sendResults.append(didSend)
        }

        #expect(sentPaths.count == 12)
        #expect(sentPaths.allSatisfy { $0 == monitorSocketURL.path })
        #expect(sendResults == [
            false,
            true,
            false,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            false,
            false
        ])
    }

    @Test("doctor treats installer media as optional after Windows install")
    func doctorTreatsInstallerMediaAsOptionalAfterWindowsInstall() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.windowsInstalled = true
        profile.guestAgentVersion = "0.1.0"
        profile.installerMediaPath = nil
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
        profile.sharedFolderPath = "/Users/test/Veil Shared"
        let supportMediaPath = "/Users/test/Veil Shared/VeilAutoInstall.iso"

        let plan = try QEMUWindowsBootPlanner(
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: "/opt/homebrew/share/qemu/edk2-arm-vars.fd",
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: "/Users/test/Virtual Machines/Veil/uefi-vars.fd",
            isSecureBootFirmwareAvailable: true,
            tpmEmulatorPath: "/opt/homebrew/bin/swtpm",
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: "/Users/test/Virtual Machines/Veil/tpm"
        ).makePlan(for: profile)
        let report = QEMUWindowsReadinessDoctor(fileExists: { path in
            path == "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"
                || path == "/opt/homebrew/bin/qemu-system-aarch64"
                || path == "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
                || path == "/opt/homebrew/share/qemu/edk2-arm-vars.fd"
                || path == "/Users/test/Virtual Machines/Veil/uefi-vars.fd"
                || path == "/opt/homebrew/bin/swtpm"
                || path == "/Users/test/Virtual Machines/Veil/tpm"
                || path == supportMediaPath
        }).makeReport(profile: profile, plan: plan)

        #expect(report.overallState == .ready)
        #expect(report.checks.first { $0.id == "installer-media" }?.detail.contains("no longer required") == true)
        #expect(report.checks.first { $0.id == "automatic-install-media" }?.detail.contains("guest support media") == true)
    }

    @Test("doctor blocks a stale installed flag when the system disk is missing")
    func doctorBlocksStaleInstalledFlagWhenSystemDiskIsMissing() throws {
        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.windowsInstalled = true
        profile.installerMediaPath = nil
        profile.virtualDiskPath = "/Users/test/Virtual Machines/Veil/Windows 11 Arm.img"

        let report = QEMUWindowsReadinessDoctor(fileExists: { _ in false })
            .makeReport(profile: profile, plan: nil)
        let installerCheck = try #require(report.checks.first { $0.id == "installer-media" })

        #expect(report.overallState == .blocked)
        #expect(installerCheck.state == .blocked)
        #expect(installerCheck.detail == "Windows is marked installed, but its system disk is missing at /Users/test/Virtual Machines/Veil/Windows 11 Arm.img. Re-run prepare with a Windows installer ISO to recover the VM.")
        #expect(report.nextActions.contains("Run veil-vmctl prepare --installer /path/to/Windows.iso to create Veil's default writable system disk."))
    }

    @Test("smoke boot prompt automation retries when the monitor socket is not ready")
    func smokeBootPromptAutomationRetriesWhenMonitorSocketIsNotReady() {
        var automation = QEMUWindowsBootPromptAutomation()
        let monitorSocketURL = URL(fileURLWithPath: "/tmp/veil-qemu-smoke.sock")
        var attempts = 0

        let firstAttempt = automation.tick(elapsedSeconds: 1, monitorSocketURL: monitorSocketURL) { _ in
            attempts += 1
            return false
        }
        let retryAttempt = automation.tick(elapsedSeconds: 1, monitorSocketURL: monitorSocketURL) { _ in
            attempts += 1
            return true
        }

        #expect(firstAttempt == false)
        #expect(retryAttempt == true)
        #expect(attempts == 2)
    }

    @Test("QEMU boot key sender reports a missing monitor socket")
    func qemuBootKeySenderReportsMissingMonitorSocket() {
        let missingSocketURL = URL(fileURLWithPath: "/tmp/veil-missing-\(UUID().uuidString).sock")

        #expect(QEMUVMRuntimeBooter.sendWindowsInstallerBootKey(monitorSocketURL: missingSocketURL) == false)
    }

    @Test("QMP keyboard command builder emits send-key qcode payloads")
    func qmpKeyboardCommandBuilderEmitsSendKeyPayloads() throws {
        let command = try QEMUQMPKeyboardCommandBuilder.sendKeyCommand(for: "shift-f10")
        let data = try #require(command.data(using: .utf8))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let arguments = try #require(object["arguments"] as? [String: Any])
        let keys = try #require(arguments["keys"] as? [[String: String]])

        #expect(object["execute"] as? String == "send-key")
        #expect(keys == [
            ["type": "qcode", "data": "shift"],
            ["type": "qcode", "data": "f10"]
        ])
    }

    @Test("QMP keyboard command builder emits input event key down and up payloads")
    func qmpKeyboardCommandBuilderEmitsInputEventPayloads() throws {
        let command = try QEMUQMPKeyboardCommandBuilder.inputEventCommand(for: "shift-f10")
        let data = try #require(command.data(using: .utf8))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let arguments = try #require(object["arguments"] as? [String: Any])
        let events = try #require(arguments["events"] as? [[String: Any]])
        let payloads = events.compactMap { event -> (String, Bool)? in
            guard let data = event["data"] as? [String: Any],
                  let down = data["down"] as? Bool,
                  let key = data["key"] as? [String: String],
                  let qcode = key["data"] else {
                return nil
            }
            return (qcode, down)
        }

        #expect(object["execute"] as? String == "input-send-event")
        #expect(payloads.map(\.0) == ["shift", "f10", "f10", "shift"])
        #expect(payloads.map(\.1) == [true, true, false, false])
    }

    @Test("QMP keyboard command builder maps Windows key aliases")
    func qmpKeyboardCommandBuilderMapsWindowsKeyAliases() throws {
        let command = try QEMUQMPKeyboardCommandBuilder.inputEventCommand(for: "cmd-r")
        let data = try #require(command.data(using: .utf8))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let arguments = try #require(object["arguments"] as? [String: Any])
        let events = try #require(arguments["events"] as? [[String: Any]])
        let qcodes = events.compactMap { event -> String? in
            guard let data = event["data"] as? [String: Any],
                  let key = data["key"] as? [String: String] else {
                return nil
            }
            return key["data"]
        }

        #expect(qcodes == ["meta_l", "r", "r", "meta_l"])
    }

    @Test("QMP keyboard command builder maps OOBE bypass key sequence")
    func qmpKeyboardCommandBuilderMapsOOBEBypassSequence() throws {
        let commands = try QEMUQMPKeyboardCommandBuilder.oobeBypassCommands()
        let escapeCommand = try QEMUQMPKeyboardCommandBuilder.inputEventCommand(for: "esc")
        let shiftF10Command = try QEMUQMPKeyboardCommandBuilder.inputEventCommand(for: "shift-f10")
        let backslashCommand = try QEMUQMPKeyboardCommandBuilder.inputEventCommand(for: "backslash")
        let returnCommand = try QEMUQMPKeyboardCommandBuilder.inputEventCommand(for: "ret")

        #expect(commands.first == escapeCommand)
        #expect(commands.dropFirst().first == shiftF10Command)
        #expect(commands.contains(backslashCommand))
        #expect(commands.last == returnCommand)
    }

    @Test("QMP keyboard command builder maps bounded ASCII text")
    func qmpKeyboardCommandBuilderMapsBoundedASCIIText() throws {
        let keys = try QEMUQMPKeyboardCommandBuilder.keySequence(forText: #"PowerShell -NoP -C "$v='VEIL_AUTO'; E:\Veil Guest Agent\Install Veil Agent.cmd""#)

        #expect(keys.prefix(10) == [
            "shift-p", "o", "w", "e", "r",
            "shift-s", "h", "e", "l", "l"
        ])
        #expect(keys.contains("shift-4"))
        #expect(keys.contains("shift-apostrophe"))
        #expect(keys.contains("shift-semicolon"))
        #expect(keys.contains("backslash"))
        #expect(keys.contains("spc"))
    }

    @Test("QEMU console keyboard input mapper converts Mac keys to QMP keys")
    func qemuConsoleKeyboardInputMapperConvertsMacKeysToQMPKeys() {
        let mapper = QEMUConsoleKeyboardInputMapper()

        #expect(mapper.key(charactersIgnoringModifiers: "c", keyCode: 8, modifiers: [.command]) == "ctrl-c")
        #expect(mapper.key(charactersIgnoringModifiers: "a", keyCode: 0, modifiers: [.shift]) == "shift-a")
        #expect(mapper.key(charactersIgnoringModifiers: "/", keyCode: 44, modifiers: [.shift]) == "shift-slash")
        #expect(mapper.key(charactersIgnoringModifiers: nil, keyCode: 123) == "left")
        #expect(mapper.key(charactersIgnoringModifiers: nil, keyCode: 36) == "enter")
        #expect(mapper.key(charactersIgnoringModifiers: nil, keyCode: 109) == "f10")
    }

    @Test("a Korean input source still types through the physical key position")
    func qemuConsoleKeyboardInputMapperUsesPhysicalKeysForNonLatinInput() {
        let mapper = QEMUConsoleKeyboardInputMapper()

        #expect(mapper.key(charactersIgnoringModifiers: "ㅁ", keyCode: 0) == "a")
        #expect(mapper.key(charactersIgnoringModifiers: "ㅁ", keyCode: 0, modifiers: [.shift]) == "shift-a")
        #expect(mapper.key(charactersIgnoringModifiers: "ㅅ", keyCode: 1) == "s")
        #expect(mapper.key(charactersIgnoringModifiers: "ㅓ", keyCode: 40) == "k")
        #expect(mapper.key(charactersIgnoringModifiers: "₩", keyCode: 42) == "backslash")
        #expect(mapper.key(charactersIgnoringModifiers: "", keyCode: 18) == "1")
        #expect(mapper.key(charactersIgnoringModifiers: "ㅁ", keyCode: 200) == nil)
    }

    @Test("guest agent install sequence opens run dialog and invokes short VEIL_AUTO entrypoint")
    func guestAgentInstallSequenceOpensRunDialogAndInvokesVEILAUTOInstaller() throws {
        let steps = try QEMUGuestAgentInstallKeySequence.steps
        let keys = steps.map(\.key)

        #expect(Array(keys.prefix(3)) == ["esc", "meta-r", "ctrl-a"])
        #expect(keys.last == "ret")
        #expect(QEMUGuestAgentInstallKeySequence.commandText.hasPrefix("cmd.exe /c for %d"))
        #expect(QEMUGuestAgentInstallKeySequence.commandText.contains("V.cmd"))
        #expect(!QEMUGuestAgentInstallKeySequence.commandText.contains("Repair Veil Agent Connectivity.cmd"))
        #expect(!QEMUGuestAgentInstallKeySequence.commandText.contains("Install Veil Agent.cmd"))
        #expect(keys.contains("backslash"))
        #expect(keys.contains("shift-5"))
        #expect(keys.count < 200)
        #expect(QEMUGuestAgentInstallKeySequence.uacApproveKeySteps.map(\.key) == ["left", "ret"])
    }

    @Test("sparse package sequence opens run dialog and invokes short VEIL_AUTO entrypoint")
    func sparsePackageSequenceOpensRunDialogAndInvokesShortEntryPoint() throws {
        let steps = try QEMUSparsePackagePreparationKeySequence.steps
        let keys = steps.map(\.key)

        #expect(Array(keys.prefix(3)) == ["esc", "meta-r", "ctrl-a"])
        #expect(keys.last == "ret")
        #expect(QEMUSparsePackagePreparationKeySequence.commandText.hasPrefix("cmd.exe /c for %d"))
        #expect(QEMUSparsePackagePreparationKeySequence.commandText.contains("P.cmd"))
        #expect(!QEMUSparsePackagePreparationKeySequence.commandText.contains("Prepare Sparse Package.cmd"))
        #expect(keys.contains("backslash"))
        #expect(keys.contains("shift-5"))
        #expect(keys.count < 200)
        #expect(QEMUSparsePackagePreparationKeySequence.uacApproveKeySteps.map(\.key) == ["left", "ret"])
    }

    @Test("guest agent install sequence supports direct Run dialog input")
    func guestAgentInstallSequenceSupportsDirectRunDialogInput() throws {
        let steps = try QEMUGuestAgentInstallKeySequence.stepsAfterRunOpened
        let openRunSteps = QEMUGuestAgentInstallKeySequence.openRunSteps
        let commandTextSteps = try QEMUGuestAgentInstallKeySequence.commandTextSteps
        let fallbackSteps = try QEMUGuestAgentInstallKeySequence.steps
        let keys = steps.map(\.key)

        #expect(QEMUGuestAgentInstallKeySequence.startButtonTapNormalizedX > 0.25)
        #expect(QEMUGuestAgentInstallKeySequence.startButtonTapNormalizedX < 0.35)
        #expect(QEMUGuestAgentInstallKeySequence.startButtonTapNormalizedY > 0.9)
        #expect(QEMUGuestAgentInstallKeySequence.runConfirmTapNormalizedX > 0.15)
        #expect(QEMUGuestAgentInstallKeySequence.runConfirmTapNormalizedX < 0.3)
        #expect(QEMUGuestAgentInstallKeySequence.runConfirmTapNormalizedY > 0.8)
        #expect(QEMUGuestAgentInstallKeySequence.runConfirmTapNormalizedY < 0.9)
        #expect(QEMUGuestAgentInstallKeySequence.uacApproveTapNormalizedX > 0.3)
        #expect(QEMUGuestAgentInstallKeySequence.uacApproveTapNormalizedX < 0.45)
        #expect(QEMUGuestAgentInstallKeySequence.uacApproveTapNormalizedY > 0.7)
        #expect(QEMUGuestAgentInstallKeySequence.uacApproveTapNormalizedY < 0.8)
        #expect(Array(keys.prefix(7)) == ["meta-r", "ctrl-a", "c", "m", "d", "dot", "e"])
        #expect(openRunSteps.map(\.key) == ["meta-r"])
        #expect(commandTextSteps.first?.key == "ctrl-a")
        #expect(steps == openRunSteps + commandTextSteps)
        #expect(keys.last != "ret")
        #expect(steps.last?.delayAfterSend == 1.0)
        #expect(keys.count < fallbackSteps.count)
    }

    @Test("the app's tools setup presses Return after typing into the Run box")
    func appToolsSetupRunsTypedCommand() throws {
        let typed = try QEMUGuestAgentInstallKeySequence.stepsAfterRunOpened
        let sent = QEMUVMRuntimeBooter.runDialogCommandSteps(typing: typed)

        #expect(Array(sent.dropLast()) == typed)
        #expect(sent.last?.key == "ret")
    }

    @Test("QEMU key sequence sender prefers QMP when launch record has QMP socket")
    func qemuKeySequenceSenderPrefersQMPWhenLaunchRecordHasQMPSocket() async throws {
        let launchRecord = QEMULaunchRecord(
            pid: 123,
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            arguments: [],
            processLogPath: "/tmp/qemu.log",
            monitorSocketPath: "/tmp/veil-monitor.sock",
            qmpSocketPath: "/tmp/veil-qmp.sock",
            startedAt: Date(timeIntervalSince1970: 1)
        )
        final class Capture: @unchecked Sendable {
            var calls: [[String]] = []
        }
        let capture = Capture()
        let sender = QEMUKeySequenceSender(
            launchRecordStore: StaticQEMULaunchRecordStore(record: launchRecord),
            fileExists: { $0 == "/tmp/veil-qmp.sock" },
            lineSender: { channel, socketPath, lines in
                #expect(channel == .qmp)
                capture.calls.append([socketPath] + lines)
                return 0
            },
            now: { Date(timeIntervalSince1970: 2) }
        )

        let record = try await sender.send(
            steps: [
                QEMUKeySequenceStep(key: "cmd-r", delayAfterSend: 0),
                QEMUKeySequenceStep(key: "ret", delayAfterSend: 0)
            ]
        )

        #expect(record.monitorSocketPath == "/tmp/veil-monitor.sock")
        #expect(record.keys == ["cmd-r", "ret"])
        #expect(record.sentAt == Date(timeIntervalSince1970: 2))
        #expect(record.results.map(\.transport) == ["qmp", "qmp"])
        #expect(record.results.allSatisfy { $0.socketPath == "/tmp/veil-qmp.sock" })
        #expect(record.results.first?.monitorCommand.contains("input-send-event") == true)
        #expect(record.results.first?.monitorCommand.contains("meta_l") == true)
        #expect(capture.calls.count == 2)
        #expect(capture.calls.first?.contains(QEMUQMPKeyboardCommandBuilder.capabilitiesCommand()) == true)
    }

    @Test("QMP keyboard command builder rejects unsupported text")
    func qmpKeyboardCommandBuilderRejectsUnsupportedText() throws {
        #expect(throws: QEMUQMPKeyboardCommandError.unsupportedCharacter("한")) {
            _ = try QEMUQMPKeyboardCommandBuilder.keySequence(forText: "한")
        }
        #expect(throws: QEMUQMPKeyboardCommandError.textTooLong(maximum: 4)) {
            _ = try QEMUQMPKeyboardCommandBuilder.keySequence(forText: "12345", maximumLength: 4)
        }
    }

    @Test("OOBE bypass sequence dismisses modals and waits for command prompt")
    func oobeBypassSequenceDismissesModalsAndWaitsForCommandPrompt() {
        let steps = QEMUOOBEBypassKeySequence.steps

        #expect(steps.prefix(2).map(\.key) == ["esc", "shift-f10"])
        #expect(steps[1].delayAfterSend >= 3.0)
        #expect(steps.map(\.key).suffix(15) == [
            "o", "o", "b", "e",
            "backslash",
            "b", "y", "p", "a", "s", "s", "n", "r", "o",
            "ret"
        ])
    }

    @Test("QMP control command builder emits system powerdown payload")
    func qmpControlCommandBuilderEmitsSystemPowerdownPayload() throws {
        let command = try QEMUQMPControlCommandBuilder.powerDownCommand()
        let data = try #require(command.data(using: .utf8))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(object["execute"] as? String == "system_powerdown")
    }

    @Test("QMP pointer command builder emits absolute move payload")
    func qmpPointerCommandBuilderEmitsAbsoluteMovePayload() throws {
        let command = try QEMUQMPPointerCommandBuilder.absoluteMoveCommand(x: 19_800, y: 27_300)
        let data = try #require(command.data(using: .utf8))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let arguments = try #require(object["arguments"] as? [String: Any])
        let events = try #require(arguments["events"] as? [[String: Any]])
        let payloads = events.compactMap { event -> (String, Int)? in
            guard let data = event["data"] as? [String: Any],
                  let axis = data["axis"] as? String,
                  let value = data["value"] as? Int else {
                return nil
            }
            return (axis, value)
        }

        #expect(object["execute"] as? String == "input-send-event")
        #expect(payloads.map(\.0) == ["x", "y"])
        #expect(payloads.map(\.1) == [19_800, 27_300])
    }

    @Test("QMP pointer command builder rejects out of range coordinates")
    func qmpPointerCommandBuilderRejectsOutOfRangeCoordinates() {
        #expect(throws: QEMUQMPPointerCommandError.coordinateOutOfRange(axis: "x", value: -1)) {
            _ = try QEMUQMPPointerCommandBuilder.absoluteMoveCommand(x: -1, y: 0)
        }
        #expect(throws: QEMUQMPPointerCommandError.coordinateOutOfRange(axis: "y", value: 32_768)) {
            _ = try QEMUQMPPointerCommandBuilder.absoluteMoveCommand(x: 0, y: 32_768)
        }
    }

    @Test("QEMU pointer event sender maps preview taps to QMP absolute pointer events")
    func qemuPointerEventSenderMapsPreviewTapsToQMPAbsolutePointerEvents() async throws {
        let launchRecord = QEMULaunchRecord(
            pid: 123,
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            arguments: [],
            processLogPath: "/tmp/qemu.log",
            monitorSocketPath: "/tmp/veil-monitor.sock",
            qmpSocketPath: "/tmp/veil-qmp.sock",
            startedAt: Date(timeIntervalSince1970: 1)
        )
        final class Capture: @unchecked Sendable {
            var calls: [[String]] = []
        }
        let capture = Capture()
        let sender = QEMUPointerEventSender(
            launchRecordStore: StaticQEMULaunchRecordStore(record: launchRecord),
            fileExists: { $0 == "/tmp/veil-qmp.sock" },
            lineSender: { channel, socketPath, lines in
                #expect(channel == .qmp)
                capture.calls.append([socketPath] + lines)
                return 0
            },
            now: { Date(timeIntervalSince1970: 2) }
        )

        let record = try await sender.sendTap(normalizedX: 0.25, normalizedY: 0.75)

        #expect(record.qmpSocketPath == "/tmp/veil-qmp.sock")
        #expect(record.absoluteX == 8_192)
        #expect(record.absoluteY == 24_575)
        #expect(record.commands.count == 3)
        #expect(record.commands[0].contains(#""axis":"x""#))
        #expect(record.commands[0].contains(#""value":8192"#))
        #expect(record.commands[1].contains(#""button":"left""#))
        #expect(record.commands[1].contains(#""down":true"#))
        #expect(record.commands[2].contains(#""down":false"#))
        #expect(record.terminationStatus == 0)
        #expect(record.didLaunchSender)
        #expect(record.sentAt == Date(timeIntervalSince1970: 2))
        #expect(capture.calls.first?.contains(QEMUQMPKeyboardCommandBuilder.capabilitiesCommand()) == true)
        #expect(capture.calls.first?.contains(record.commands[0]) == true)
        #expect(capture.calls.first?.contains(record.commands[1]) == true)
        #expect(capture.calls.first?.contains(record.commands[2]) == true)
    }

    @Test("QEMU pointer event sender requires a QMP socket and valid normalized coordinates")
    func qemuPointerEventSenderRequiresQMPSocketAndValidNormalizedCoordinates() async throws {
        let launchRecord = QEMULaunchRecord(
            pid: 123,
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            arguments: [],
            processLogPath: "/tmp/qemu.log",
            monitorSocketPath: "/tmp/veil-monitor.sock",
            qmpSocketPath: nil,
            startedAt: Date(timeIntervalSince1970: 1)
        )
        let missingQMPSender = QEMUPointerEventSender(
            launchRecordStore: StaticQEMULaunchRecordStore(record: launchRecord),
            fileExists: { _ in false },
            lineSender: { _, _, _ in 0 }
        )

        await #expect(throws: QEMUPointerEventSenderError.qmpUnavailable) {
            _ = try await missingQMPSender.sendTap(normalizedX: 0.5, normalizedY: 0.5)
        }

        let sender = QEMUPointerEventSender(
            launchRecordStore: StaticQEMULaunchRecordStore(record: QEMULaunchRecord(
                pid: 123,
                executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
                arguments: [],
                processLogPath: "/tmp/qemu.log",
                monitorSocketPath: "/tmp/veil-monitor.sock",
                qmpSocketPath: "/tmp/veil-qmp.sock",
                startedAt: Date(timeIntervalSince1970: 1)
            )),
            fileExists: { $0 == "/tmp/veil-qmp.sock" },
            lineSender: { _, _, _ in 0 }
        )

        await #expect(throws: QEMUPointerEventSenderError.normalizedCoordinateOutOfRange(axis: "x", value: -0.1)) {
            _ = try await sender.sendTap(normalizedX: -0.1, normalizedY: 0.5)
        }
    }

    @Test("force stop authorization requires the exact risk acknowledgement flag")
    func forceStopAuthorizationRequiresTheExactRiskAcknowledgementFlag() {
        #expect(QEMUForceStopAuthorization.isAuthorized(arguments: []) == false)
        #expect(QEMUForceStopAuthorization.isAuthorized(arguments: ["--confirm"]) == false)
        #expect(QEMUForceStopAuthorization.isAuthorized(arguments: ["--i-understand-data-loss"]) == true)
    }

    @Test("TPM emulator startup terminates with the QEMU connection")
    func tpmEmulatorStartupTerminatesWithQEMUConnection() throws {
        let directory = try temporaryDirectory()
        let swtpmURL = directory.appendingPathComponent("swtpm")
        let argumentsURL = directory.appendingPathComponent("swtpm-args.txt")
        let tpmStateURL = directory.appendingPathComponent("tpm", isDirectory: true)
        let script = """
        #!/bin/sh
        printf '%s\\n' "$@" > '\(argumentsURL.path)'
        exit 0
        """
        try Data(script.utf8).write(to: swtpmURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swtpmURL.path)

        let plan = QEMUWindowsBootPlan(
            provider: "QEMU/HVF",
            executablePath: "/opt/homebrew/bin/qemu-system-aarch64",
            isExecutableAvailable: true,
            firmwarePath: "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            isFirmwareAvailable: true,
            tpmEmulatorPath: swtpmURL.path,
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: tpmStateURL.path,
            automaticInstallMediaPath: nil,
            summary: "test",
            arguments: [],
            warnings: []
        )

        try QEMUVMRuntimeBooter.startTPMEmulatorIfNeeded(plan: plan)

        let arguments = try String(contentsOf: argumentsURL, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
        #expect(FileManager.default.fileExists(atPath: tpmStateURL.path))
        #expect(arguments.containsSequence(["--ctrl", "type=unixio,path=\(tpmStateURL.path)/swtpm.sock,terminate"]))
        #expect(arguments.containsSequence(["--pid", "file=\(tpmStateURL.path)/swtpm.pid"]))
    }

    @Test("QEMU runtime booter starts the local console process")
    func qemuRuntimeBooterStartsLocalConsoleProcess() async throws {
        let directory = try temporaryDirectory()
        let installerURL = directory.appendingPathComponent("Windows.iso")
        let diskURL = directory.appendingPathComponent("Windows.img")
        let sharedFolderURL = directory.appendingPathComponent("Veil Shared", isDirectory: true)
        let autoInstallURL = sharedFolderURL.appendingPathComponent("VeilAutoInstall.iso")
        let qemuURL = directory.appendingPathComponent("qemu-system-aarch64")
        let firmwareURL = directory.appendingPathComponent("edk2-aarch64-code.fd")
        let firmwareVarsTemplateURL = directory.appendingPathComponent("edk2-arm-vars.fd")
        let firmwareVarsURL = directory.appendingPathComponent("uefi-vars.fd")
        let swtpmURL = directory.appendingPathComponent("swtpm")
        let tpmStateURL = directory.appendingPathComponent("tpm", isDirectory: true)
        try FileManager.default.createDirectory(at: sharedFolderURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tpmStateURL, withIntermediateDirectories: true)
        try Data("installer".utf8).write(to: installerURL)
        try Data("disk".utf8).write(to: diskURL)
        try Data("auto".utf8).write(to: autoInstallURL)
        try Data("qemu".utf8).write(to: qemuURL)
        try Data("firmware".utf8).write(to: firmwareURL)
        try Data("vars-template".utf8).write(to: firmwareVarsTemplateURL)
        try Data("vars".utf8).write(to: firmwareVarsURL)
        try Data("swtpm".utf8).write(to: swtpmURL)

        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = installerURL.path
        profile.virtualDiskPath = diskURL.path
        profile.sharedFolderPath = sharedFolderURL.path

        let plan = try QEMUWindowsBootPlanner(
            executablePath: qemuURL.path,
            isExecutableAvailable: true,
            firmwarePath: firmwareURL.path,
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: firmwareVarsTemplateURL.path,
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: firmwareVarsURL.path,
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: swtpmURL.path,
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: tpmStateURL.path
        ).makePlan(for: profile)
        final class Capture: @unchecked Sendable {
            var executablePath: String?
            var arguments: [String] = []
            var tpmPlan: QEMUWindowsBootPlan?
        }
        let capture = Capture()
        let booter = QEMUVMRuntimeBooter(
            diagnosticsDirectory: directory,
            planBuilder: { _ in plan },
            tpmEmulatorRunner: { plan in
                capture.tpmPlan = plan
            },
            processRunner: { process in
                capture.executablePath = process.executableURL?.path
                capture.arguments = process.arguments ?? []
            },
            frontmostRunner: {},
            bootKeySender: { _ in true },
            // Not asked of this Mac: a Windows running here would hold the port.
            agentHostPortChooser: { QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: $0.arguments) }
        )

        let state = try await booter.start(profile: profile)

        #expect(state == .running)
        #expect(capture.tpmPlan?.tpmEmulatorPath == swtpmURL.path)
        #expect(capture.executablePath == qemuURL.path)
        #expect(capture.arguments.containsSequence(["-display", "cocoa"]))
        #expect(capture.arguments.contains("-monitor"))
        #expect(capture.arguments.contains("-qmp"))
        #expect(capture.arguments.contains { $0.hasPrefix("unix:") && $0.hasSuffix(",server,nowait") })
        #expect(capture.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=\(autoInstallURL.path),if=none,id=autounattend,media=cdrom,readonly=on"))

        let recordURL = directory
            .appendingPathComponent("QEMU Launch", isDirectory: true)
            .appendingPathComponent("qemu-launch-latest.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(QEMULaunchRecord.self, from: Data(contentsOf: recordURL))
        #expect(record.kind == "qemuWindowsArmLaunch")
        #expect(record.provider == "QEMU/HVF")
        #expect(record.isServerBacked == false)
        #expect(record.displayMode == .nativeCocoa)
        #expect(record.executablePath == qemuURL.path)
        #expect(record.arguments.containsSequence(["-display", "cocoa"]))
        #expect(record.arguments.contains("driver=raw,file.driver=file,file.locking=off,file.filename=\(autoInstallURL.path),if=none,id=autounattend,media=cdrom,readonly=on"))
        #expect(record.processLogPath.hasSuffix(".log"))
        #expect(record.monitorSocketPath.contains("/tmp/vq-"))
        #expect(record.qmpSocketPath?.contains("/tmp/vq-") == true)
        #expect(record.arguments.contains("-qmp"))
        #expect(record.consoleScreenshotPath?.contains("qemu-console-") == true)
        #expect(record.consoleScreenshotPath?.hasSuffix(".png") == true)
    }

    @Test("QEMU runtime booter embeds VNC display without foregrounding QEMU")
    func qemuRuntimeBooterEmbedsVNCDisplayWithoutForegroundingQEMU() async throws {
        let directory = try temporaryDirectory()
        let installerURL = directory.appendingPathComponent("Windows.iso")
        let diskURL = directory.appendingPathComponent("Windows.img")
        let sharedFolderURL = directory.appendingPathComponent("Veil Shared", isDirectory: true)
        let autoInstallURL = sharedFolderURL.appendingPathComponent("VeilAutoInstall.iso")
        let qemuURL = directory.appendingPathComponent("qemu-system-aarch64")
        let firmwareURL = directory.appendingPathComponent("edk2-aarch64-code.fd")
        let firmwareVarsTemplateURL = directory.appendingPathComponent("edk2-arm-vars.fd")
        let firmwareVarsURL = directory.appendingPathComponent("uefi-vars.fd")
        let swtpmURL = directory.appendingPathComponent("swtpm")
        let tpmStateURL = directory.appendingPathComponent("tpm", isDirectory: true)
        try FileManager.default.createDirectory(at: sharedFolderURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tpmStateURL, withIntermediateDirectories: true)
        try Data("installer".utf8).write(to: installerURL)
        try Data("disk".utf8).write(to: diskURL)
        try Data("auto".utf8).write(to: autoInstallURL)
        try Data("qemu".utf8).write(to: qemuURL)
        try Data("firmware".utf8).write(to: firmwareURL)
        try Data("vars-template".utf8).write(to: firmwareVarsTemplateURL)
        try Data("vars".utf8).write(to: firmwareVarsURL)
        try Data("swtpm".utf8).write(to: swtpmURL)

        var profile = VMProfile.defaultWindows11Arm(createdAt: Date(timeIntervalSince1970: 1_782_752_400))
        profile.installerMediaPath = installerURL.path
        profile.virtualDiskPath = diskURL.path
        profile.sharedFolderPath = sharedFolderURL.path

        let plan = try QEMUWindowsBootPlanner(
            executablePath: qemuURL.path,
            isExecutableAvailable: true,
            firmwarePath: firmwareURL.path,
            isFirmwareAvailable: true,
            firmwareVarsTemplatePath: firmwareVarsTemplateURL.path,
            isFirmwareVarsTemplateAvailable: true,
            firmwareVarsPath: firmwareVarsURL.path,
            isSecureBootFirmwareAvailable: false,
            tpmEmulatorPath: swtpmURL.path,
            isTPMEmulatorAvailable: true,
            tpmStateDirectoryPath: tpmStateURL.path
        ).makePlan(for: profile)
        final class Capture: @unchecked Sendable {
            var executablePath: String?
            var arguments: [String] = []
            var frontmostCallCount = 0
        }
        let capture = Capture()
        let booter = QEMUVMRuntimeBooter(
            diagnosticsDirectory: directory,
            planBuilder: { _ in plan },
            tpmEmulatorRunner: { _ in },
            processRunner: { process in
                capture.executablePath = process.executableURL?.path
                capture.arguments = process.arguments ?? []
            },
            frontmostRunner: {
                capture.frontmostCallCount += 1
            },
            bootKeySender: { _ in true },
            displayMode: .vncLoopback,
            agentAccessDirectory: directory.appendingPathComponent("Agent Access", isDirectory: true),
            agentHostPortChooser: { QEMUWindowsBootPlanner.guestAgentHostPort(inArguments: $0.arguments) }
        )

        let state = try await booter.start(profile: profile)

        #expect(state == .running)
        #expect(capture.executablePath == qemuURL.path)
        #expect(capture.arguments.containsSequence(["-display", "none"]))
        let vncIndex = try #require(capture.arguments.firstIndex(of: "-vnc"))
        let vncArgument = capture.arguments[vncIndex + 1]
        #expect(vncArgument.hasPrefix("unix:/tmp/vq-") && vncArgument.hasSuffix(".vnc.sock"))
        #expect(!capture.arguments.contains { $0.hasPrefix("127.0.0.1:") })
        #expect(!capture.arguments.containsSequence(["-display", "cocoa"]))
        #expect(capture.frontmostCallCount == 0)
        // A cold boot hands Windows new agent secrets by file, never in the arguments, and they are the
        // ones connections use once QEMU runs.
        let access = try #require(
            GuestAgentAccessStore.load(directory: directory.appendingPathComponent("Agent Access", isDirectory: true))
        )
        let token = try #require(access.token)
        let key = try #require(access.key)
        let smbiosFiles = capture.arguments
            .filter { $0.hasPrefix("type=11,path=") }
            .map { URL(fileURLWithPath: String($0.dropFirst("type=11,path=".count))) }
        #expect(smbiosFiles.map(\.lastPathComponent) == ["agent-token.smbios", "agent-key.smbios"])
        #expect(GuestAgentAccessToken.load(fileURL: smbiosFiles[0]) == token)
        #expect(GuestAgentChallenge.loadKey(fileURL: smbiosFiles[1]) == key)
        #expect(!capture.arguments.contains { $0.contains(token) || $0.contains(GuestAgentChallenge.hex(key)) })

        let recordURL = directory
            .appendingPathComponent("QEMU Launch", isDirectory: true)
            .appendingPathComponent("qemu-launch-latest.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(QEMULaunchRecord.self, from: Data(contentsOf: recordURL))
        #expect(record.displayMode == .vncLoopback)
        #expect(record.vncHost == nil)
        #expect(record.vncPort == nil)
        #expect(record.vncSocketPath.map { vncArgument == "unix:\($0)" } == true)
        #expect(record.arguments.containsSequence(["-display", "none"]))
        #expect(record.arguments.containsSequence(["-vnc", vncArgument]))
    }
}

private extension [String] {
    func containsSequence(_ sequence: [String]) -> Bool {
        guard !sequence.isEmpty, count >= sequence.count else {
            return false
        }

        for startIndex in 0...(count - sequence.count) {
            if Array(self[startIndex..<(startIndex + sequence.count)]) == sequence {
                return true
            }
        }

        return false
    }
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private struct StaticQEMULaunchRecordStore: QEMULaunchRecordStore {
    var record: QEMULaunchRecord?

    func loadLatest() async throws -> QEMULaunchRecord? {
        record
    }
}

import AppKit
import Carbon
import CoreText
import ServiceManagement
import SwiftUI

@main
struct QuicknoteApp: App {
    @NSApplicationDelegateAdaptor(QuicknoteAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("quicknote", systemImage: "note.text") {
            QuicknoteMenuView()
        }
        .menuBarExtraStyle(.menu)
    }
}

private final class QuicknoteAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        for fontName in ["Inter", "Inter-Italic"] {
            if let fontURL = Bundle.main.url(forResource: fontName, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
            }
        }

        QuickNoteHotKey.shared.register(
            quickNoteAction: { QuickNotePanelController.shared.toggle() },
            notepadAction: { NotepadWindowController.shared.toggle() }
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

private final class QuickNoteHotKey {
    static let shared = QuickNoteHotKey()

    private var quickNoteHotKeyRef: EventHotKeyRef?
    private var notepadHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var quickNoteAction: (() -> Void)?
    private var notepadAction: (() -> Void)?

    func register(quickNoteAction: @escaping () -> Void, notepadAction: @escaping () -> Void) {
        self.quickNoteAction = quickNoteAction
        self.notepadAction = notepadAction
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handler: EventHandlerProcPtr = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }

            var pressedHotKey = EventHotKeyID()
            let readStatus = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &pressedHotKey
            )
            guard readStatus == noErr else { return readStatus }

            let controller = Unmanaged<QuickNoteHotKey>.fromOpaque(userData).takeUnretainedValue()
            let pressedHotKeyID = pressedHotKey.id
            DispatchQueue.main.async {
                switch pressedHotKeyID {
                case 1:
                    controller.quickNoteAction?()
                case 2:
                    controller.notepadAction?()
                default:
                    break
                }
            }
            return noErr
        }

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )
        guard installStatus == noErr else { return }

        let quickNoteID = EventHotKeyID(signature: OSType(0x514E4F54), id: 1)
        let quickNoteStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_Q),
            UInt32(optionKey),
            quickNoteID,
            GetApplicationEventTarget(),
            0,
            &quickNoteHotKeyRef
        )
        guard quickNoteStatus == noErr else {
            if let eventHandlerRef {
                RemoveEventHandler(eventHandlerRef)
                self.eventHandlerRef = nil
            }
            return
        }

        let notepadID = EventHotKeyID(signature: OSType(0x514E4F54), id: 2)
        let notepadStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_Q),
            UInt32(optionKey | shiftKey),
            notepadID,
            GetApplicationEventTarget(),
            0,
            &notepadHotKeyRef
        )
        if notepadStatus != noErr {
            NSLog("Could not register Shift-Option-Q: %d", notepadStatus)
        }
    }
}

private struct QuicknoteMenuView: View {
    @State private var launchAtLoginEnabled = SMAppService.mainApp.status == .enabled

    var body: some View {
        Button("quicknote  ⌥Q") {
            QuickNotePanelController.shared.show()
        }
        Button("Notepad  ⇧⌥Q") {
            NotepadWindowController.shared.show()
        }

        Divider()

        Toggle("Open at Login", isOn: $launchAtLoginEnabled)
            .onChange(of: launchAtLoginEnabled) { isEnabled in
                do {
                    if isEnabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    launchAtLoginEnabled = SMAppService.mainApp.status == .enabled
                }
            }

        if SMAppService.mainApp.status == .requiresApproval {
            Button("Review Login Items…") {
                SMAppService.openSystemSettingsLoginItems()
            }
        }

        Divider()

        Button("Quit quicknote") {
            NSApp.terminate(nil)
        }
    }
}

private enum AppStyle {
    static let accent = Color(red: 0.482, green: 0.286, blue: 1.0)
    static let background = Color(red: 23.0 / 255.0, green: 23.0 / 255.0, blue: 26.0 / 255.0)
    static let panel = Color(red: 32.0 / 255.0, green: 32.0 / 255.0, blue: 35.0 / 255.0)
    static let muted = Color.white.opacity(0.48)
}

/// Native Liquid Glass on macOS 26+, with a material fallback for macOS 13–15.
private extension View {
    @ViewBuilder
    func adaptiveGlass<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(Color.white.opacity(0.12), lineWidth: 1) }
        }
    }
}

struct MainWindowView: View {
    @AppStorage("fullPadText") private var fullPadText = ""
    @AppStorage("fullPadRTF") private var fullPadRTF = Data()
    @StateObject private var editorState = RichTextEditorState()

    var body: some View {
        VStack(spacing: 0) {
            NoteWindowHeader()

            HStack {
                Text("notepad")
                    .font(.system(size: 28, weight: .semibold, design: .default))
                    .tracking(-0.6)
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            RichTextFormattingToolbar(state: editorState, compactSpacing: true)
                .padding(.horizontal, 16)

            ZStack {
                if fullPadText.isEmpty {
                    Text("Start writing")
                        .font(.system(size: 13))
                        .foregroundStyle(AppStyle.muted.opacity(0.72))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                }
                RichTextEditor(text: $fullPadText, richTextData: $fullPadRTF, state: editorState, defaultFontSize: 14)
                    .accessibilityLabel("notepad")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(NoteEditorSurface(cornerRadius: 18, topInset: 8))
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppStyle.background)
        .tint(AppStyle.accent)
    }
}

private struct NoteWindowHeader: View {
    var onClose: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "note.text")
                .foregroundStyle(AppStyle.accent)
            Text("quicknote")
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 12)
            Text("AUTOSAVED")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(AppStyle.muted)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close quicknote")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
        }
    }
}

private struct NoteEditorSurface: ViewModifier {
    let cornerRadius: CGFloat
    let topInset: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(.horizontal, 14)
            .padding(.top, topInset)
            .padding(.bottom, 14)
            .background(AppStyle.panel.opacity(0.8), in: shape)
            .overlay {
                shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            }
    }
}

private final class NotepadWindowController: NSObject, NSWindowDelegate {
    static let shared = NotepadWindowController()
    func toggle() {
        if let window, window.isVisible {
            window.orderOut(nil)
        } else {
            show()
        }
    }

    private var window: NSWindow?

    func show() {
        NSApp.activate(ignoringOtherApps: true)

        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "quicknote"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(
            rootView: MainWindowView()
                .frame(minWidth: 640, minHeight: 440)
                .preferredColorScheme(.dark)
        )

        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow,
              closingWindow === window else { return }
        window = nil
    }
}

private final class QuickNotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class QuickNotePanelController: NSObject, NSWindowDelegate {
    static let shared = QuickNotePanelController()
    func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
        } else {
            show()
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private var panel: NSPanel?
    private var dragMonitor: Any?
    private var dragStartPoint: NSPoint?
    private var dragStartOrigin: NSPoint?

    private func installDragMonitor() {
        guard dragMonitor == nil else { return }
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, event.window === panel else { return event }

            switch event.type {
            case .leftMouseDown:
                if let contentView = panel.contentView {
                    let point = contentView.convert(event.locationInWindow, from: nil)
                    let bounds = contentView.bounds
                    let headerHeight: CGFloat = 36
                    let toolbarHeight: CGFloat = 34
                    let editorTopInset: CGFloat = 12
                    let dragHeight = headerHeight + toolbarHeight + editorTopInset
                    let isFlipped = contentView.isFlipped
                    let dragRegion = CGRect(
                        x: bounds.minX,
                        y: isFlipped ? bounds.minY : max(bounds.minY, bounds.maxY - dragHeight),
                        width: bounds.width,
                        height: min(dragHeight, bounds.height)
                    )

                    let toolbarTop = isFlipped
                        ? bounds.minY + headerHeight
                        : bounds.maxY - headerHeight - toolbarHeight
                    let buttonY = toolbarTop + 2
                    let formattingButtonRects = (0..<4).map { index in
                        CGRect(
                            x: bounds.minX + 8 + CGFloat(index) * 46,
                            y: buttonY,
                            width: 40,
                            height: 30
                        )
                    }
                    let closeButtonRect = CGRect(
                        x: bounds.maxX - 44,
                        y: isFlipped ? bounds.minY : bounds.maxY - headerHeight,
                        width: 44,
                        height: headerHeight
                    )
                    let isFormattingButton = formattingButtonRects.contains { $0.contains(point) }
                    let isCloseButton = closeButtonRect.contains(point)

                    if dragRegion.contains(point), !isFormattingButton, !isCloseButton {
                        self.dragStartPoint = NSEvent.mouseLocation
                        self.dragStartOrigin = panel.frame.origin
                    }
                }
                return event

            case .leftMouseDragged:
                if let startPoint = self.dragStartPoint, let startOrigin = self.dragStartOrigin {
                    let currentPoint = NSEvent.mouseLocation
                    panel.setFrameOrigin(NSPoint(
                        x: startOrigin.x + currentPoint.x - startPoint.x,
                        y: startOrigin.y + currentPoint.y - startPoint.y
                    ))
                    return nil
                }
                return event

            case .leftMouseUp:
                let wasDragging = self.dragStartPoint != nil
                self.dragStartPoint = nil
                self.dragStartOrigin = nil
                return wasDragging ? nil : event

            default:
                return event
            }
        }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)

        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let panel = QuickNotePanel(
            contentRect: NSRect(x: 0, y: 0, width: 336, height: 376),
            styleMask: [.borderless, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "quicknote"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.isMovable = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = false
        panel.delegate = self
        panel.contentView = NSHostingView(
            rootView: QuickNoteWindowView()
                .frame(
                    minWidth: 280, idealWidth: 320, maxWidth: 520,
                    minHeight: 240, idealHeight: 360, maxHeight: 700
                )
                .preferredColorScheme(.dark)
        )

        self.panel = panel
        installDragMonitor()
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingPanel = notification.object as? NSPanel,
              closingPanel === panel else { return }
        panel = nil
    }
}

private struct QuickNoteWindowView: View {
    @AppStorage("quickNoteText") private var quickNoteText = ""
    @AppStorage("quickNoteRTF") private var quickNoteRTF = Data()
    @StateObject private var editorState = RichTextEditorState()
    private let panelShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        VStack(spacing: 0) {
            NoteWindowHeader(onClose: { QuickNotePanelController.shared.hide() })

            RichTextFormattingToolbar(state: editorState)

            ZStack {
                if quickNoteText.isEmpty {
                    Text("Start writing")
                        .font(.system(size: 13))
                        .foregroundStyle(AppStyle.muted.opacity(0.72))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                }
                RichTextEditor(text: $quickNoteText, richTextData: $quickNoteRTF, state: editorState, defaultFontSize: 12)
                    .accessibilityLabel("quicknote text")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(NoteEditorSurface(cornerRadius: 16, topInset: 8))
            .padding(12)
        }
        .background(QuickNoteGlassBackground(shape: panelShape))
        .clipShape(panelShape)
        .overlay {
            panelShape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.28), radius: 20, x: 0, y: 10)
        .background(Color.clear)
        .tint(AppStyle.accent)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                editorState.focus()
            }
        }
    }
}

private struct QuickNoteGlassBackground<S: Shape>: View {
    let shape: S

    var body: some View {
        ZStack {
            shape.fill(AppStyle.background)
            shape.fill(Color.white.opacity(0.018))
        }
    }
}

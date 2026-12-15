import AppKit

@MainActor
extension PetApp {
    func startVisibilityWatch() {
        restorePetVisibility(reason: "launch")
        visibilityTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPetVisibility() }
        }
        timer.tolerance = 0.15; visibilityTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(petDisplaysChanged),
                                              name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func expectTemporaryInvisibility(home: NSPoint, seconds: TimeInterval) {
        if visibilityEffectHome == nil { visibilityEffectHome = home }
        visibilityEffectDeadline = max(visibilityEffectDeadline ?? 0,
                                       ProcessInfo.processInfo.systemUptime + seconds)
    }

    func restorePetVisibility(reason: String, origin: NSPoint? = nil, areas: [NSRect]? = nil) {
        guard let pet, let character else { return }
        let before: [String: Any] = ["reason": reason, "date": Date(), "alpha": pet.alphaValue,
                                    "windowVisible": pet.isVisible, "skin": character.skin,
                                    "frame": NSStringFromRect(pet.frame),
                                    "suspended": character.renderingSuspended,
                                    "timerValid": character.hasLiveRenderTimer,
                                    "screenEffect": perimeterSprint != nil]
        visibilityGeneration += 1
        let home = origin ?? visibilityEffectHome ?? diveHome ?? warpHome ?? pet.frame.origin
        visibilityEffectHome = nil; visibilityEffectDeadline = nil
        perimeterSprint?.stop(); perimeterSprint = nil
        glideTimer?.invalidate(); glideTimer = nil
        warpHome = nil; diveHome = nil; landing = nil
        poseReset?.invalidate()
        blastPanels.forEach { $0.close() }; blastPanels.removeAll()
        pixelFXPanels.forEach { $0.close() }; pixelFXPanels.removeAll()
        beamScorch?.stop(); beamScorch = nil
        beamPanel?.close(); beamPanel = nil
        character.restoreVisiblePose(quiet ? .sleeping : .idle, suspended: !sessionAvailable)
        let screens = areas ?? NSScreen.screens.map(\.visibleFrame)
        let drawing = character.dragDrawingBounds
        let worldDrawing = drawing.offsetBy(dx: home.x, dy: home.y)
        let target = screens.first { $0.intersects(worldDrawing) } ?? screens.min {
            hypot($0.midX - worldDrawing.midX, $0.midY - worldDrawing.midY) <
            hypot($1.midX - worldDrawing.midX, $1.midY - worldDrawing.midY)
        }
        pet.setFrameOrigin(target.map { PetDragBounds(area: $0).origin(home, drawing: drawing) } ?? home)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0; pet.animator().alphaValue = 1
        }
        pet.alphaValue = 1
        pet.orderFrontRegardless()
        if bubble?.isVisible == true { placeBubble() }
        var history = preferences.array(forKey: "visibilityRecoveryHistory") as? [[String: Any]] ?? []
        history.append(before)
        preferences.set(Array(history.suffix(32)), forKey: "visibilityRecoveryHistory")
    }

    @objc func petDisplaysChanged() {
        guard sessionAvailable, !character.isDragging else { return }
        restorePetVisibility(reason: "displays-changed")
    }

    func checkPetVisibility(at time: TimeInterval = ProcessInfo.processInfo.systemUptime, areas: [NSRect]? = nil) {
        guard sessionAvailable, let pet, let character, !character.isDragging else { return }
        if let deadline = visibilityEffectDeadline {
            if time < deadline { return }
            if perimeterSprint != nil || pet.alphaValue < 0.99 || character.renderingSuspended ||
                diveHome != nil || warpHome != nil {
                restorePetVisibility(reason: "effect-deadline-expired", areas: areas)
                return
            }
            visibilityEffectDeadline = nil; visibilityEffectHome = nil
        }
        var issues = character.renderingIssues(at: time)
        if pet.alphaValue < 0.99 { issues.append("window-transparent") }
        if !pet.isVisible { issues.append("window-not-ordered") }
        let screens = areas ?? NSScreen.screens.map(\.visibleFrame)
        let drawing = character.dragDrawingBounds.offsetBy(dx: pet.frame.minX, dy: pet.frame.minY)
        if !screens.isEmpty && !screens.contains(where: { $0.intersects(drawing) }) {
            issues.append("body-outside-displays")
        }
        if !issues.isEmpty { restorePetVisibility(reason: issues.joined(separator: ","), areas: screens) }
    }
}

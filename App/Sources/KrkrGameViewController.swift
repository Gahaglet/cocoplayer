import AVFoundation
import CKiriKit
import Metal
import UIKit

/// Plays a KiriKiri game: ticks the engine on a display link, presents its frames
/// (KrkrPresenter) and turns touches into the pointer, touch and wheel events it expects.
/// A tap is a click, two fingers tap for the right button, swipe down for the backlog,
/// swipe right for skip (Ctrl down until the next tap), two-finger hold to leave.
@MainActor
final class KrkrGameViewController: UIViewController {
    private let folder: URL
    private let exeName: String
    private let onExit: () -> Void

    private var api: UnsafePointer<shiorikrkr_api_t>?
    private var presenter: KrkrPresenter?
    private var displayLink: CADisplayLink?
    private var ticking = false
    private var leaving = false
    private var lastSerial: UInt64 = 0
    private var frameSize: CGSize = .zero
    private weak var pointerTouch: UITouch?
    private var pointerButton = Int32(SHIORIKRKR_BUTTON_LEFT)
    private var fingerIDs: [ObjectIdentifier: Int32] = [:]
    private var nextFingerID: Int32 = 1
    private var skipLatched = false
    private var keyDownAt: [Int32: CFTimeInterval] = [:]
    private var leaveAlert: UIAlertController?

    init(folder: URL, exeName: String, onExit: @escaping () -> Void) {
        self.folder = folder
        self.exeName = exeName
        self.onExit = onExit
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func loadView() {
        let presenter = KrkrPresenter(upscaling: true)
        self.presenter = presenter
        view = presenter.view
        view.backgroundColor = .black
        view.isMultipleTouchEnabled = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let menu = UITapGestureRecognizer(target: self, action: #selector(rightClick(_:)))
        menu.numberOfTouchesRequired = 2
        menu.cancelsTouchesInView = false
        view.addGestureRecognizer(menu)

        let leave = UILongPressGestureRecognizer(target: self, action: #selector(askToLeave(_:)))
        leave.numberOfTouchesRequired = 2
        leave.minimumPressDuration = 1.0
        leave.cancelsTouchesInView = false
        view.addGestureRecognizer(leave)

        let backlog = UISwipeGestureRecognizer(target: self, action: #selector(scrollBack(_:)))
        backlog.direction = .down
        backlog.numberOfTouchesRequired = 2
        backlog.cancelsTouchesInView = false
        view.addGestureRecognizer(backlog)

        let skip = UISwipeGestureRecognizer(target: self, action: #selector(swipedSkip))
        skip.direction = .right
        skip.numberOfTouchesRequired = 2
        skip.cancelsTouchesInView = false
        view.addGestureRecognizer(skip)

        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSystemData() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        OrientationLock.set(.landscape, in: view.window?.windowScene)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.startIfNeeded() }
    }

    private func startIfNeeded() {
        guard api == nil, !leaving else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            KrkrLog.write("Audio session: \(error)")
        }
        do {
            api = try KrkrRuntime.start(folder: folder, exeName: exeName, controller: self)
        } catch {
            fail(error.localizedDescription)
            return
        }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick() {
        guard let api, !leaving, !ticking else { return }
        ticking = true
        defer { ticking = false }
        if api.pointee.tick() == 0 {
            leave()
            return
        }
        var frame = shiorikrkr_frame_t()
        if api.pointee.frame(&frame) != 0, frame.pixels != nil || frame.texture != nil {
            frameSize = CGSize(width: Int(frame.width), height: Int(frame.height))
            let isNew = frame.serial != lastSerial
            lastSerial = frame.serial
            if let raw = frame.texture,
               let texture = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? MTLTexture {
                var event: MTLSharedEvent?
                if let pointer = frame.event {
                    event = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? MTLSharedEvent
                }
                presenter?.present(texture: texture, event: event, value: frame.event_value,
                                   width: Int(frame.width), height: Int(frame.height), changed: isNew)
            } else if let pixels = frame.pixels {
                presenter?.present(pixels: pixels, width: Int(frame.width), height: Int(frame.height),
                                   pitch: Int(frame.pitch), changed: isNew,
                                   bgra: frame.format == Int32(SHIORIKRKR_FRAME_BGRA))
            }
        }
    }

    // MARK: Messages

    /// A message box the game shows; the engine waits for the answer in a nested run loop.
    func ask(_ message: String, title: String, buttons: [String]) -> Int32 {
        final class Answer { var index: Int32? }
        let answer = Answer()
        let alert = UIAlertController(title: title.isEmpty ? nil : title, message: message, preferredStyle: .alert)
        for (index, name) in buttons.enumerated() {
            alert.addAction(UIAlertAction(title: name, style: .default) { _ in answer.index = Int32(index) })
        }
        if buttons.isEmpty {
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer.index = -1 })
        }
        var top: UIViewController = self
        while let presented = top.presentedViewController { top = presented }
        guard top.viewIfLoaded?.window != nil else { return 0 }
        top.present(alert, animated: true)
        while answer.index == nil, !leaving {
            _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
        return answer.index ?? -1
    }

    // MARK: Input

    private var gameRect: CGRect {
        guard frameSize.width > 0, frameSize.height > 0 else { return view.bounds }
        return AVMakeRect(aspectRatio: frameSize, insideRect: view.bounds)
    }

    private func normalized(_ point: CGPoint) -> (Float, Float) {
        let rect = gameRect
        guard rect.width > 0, rect.height > 0 else { return (0, 0) }
        return (Float(min(max((point.x - rect.minX) / rect.width, 0), 1)),
                Float(min(max((point.y - rect.minY) / rect.height, 0), 1)))
    }

    private func pointer(_ phase: Int32, _ point: CGPoint, button: Int32 = Int32(SHIORIKRKR_BUTTON_LEFT)) {
        guard let api else { return }
        let (x, y) = normalized(point)
        api.pointee.pointer(phase, x, y, button)
    }

    private func sendKey(_ code: Int32, down: Bool) {
        api?.pointee.key(code, down ? 1 : 0)
    }

    /// KAG reads a key's state when the press arrives, so a press is held at least 0.1 s.
    private func press(_ code: Int32, down: Bool) {
        let now = CACurrentMediaTime()
        if down {
            keyDownAt[code] = now
        } else if let at = keyDownAt[code], now - at < 0.1 {
            keyDownAt[code] = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + (0.1 - (now - at))) { [weak self] in
                self?.sendKey(code, down: false)
            }
            return
        }
        sendKey(code, down: down)
    }

    private func sendFingers(_ touches: Set<UITouch>, phase: Int32) {
        guard let api else { return }
        for touch in touches {
            if touch.type == .indirectPointer { continue }
            let key = ObjectIdentifier(touch)
            let id: Int32
            if let known = fingerIDs[key] {
                id = known
            } else {
                guard phase == 0 else { continue }
                id = nextFingerID
                nextFingerID = nextFingerID % 1000 + 1
                fingerIDs[key] = id
            }
            if phase == 2 { fingerIDs[key] = nil }
            let (x, y) = normalized(touch.location(in: view))
            api.pointee.touch(phase, x, y, id)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if skipLatched {
            releaseSkipLatch()
            return
        }
        sendFingers(touches, phase: 0)
        guard pointerTouch == nil, (event?.allTouches?.count ?? 1) == 1, let touch = touches.first else { return }
        pointerTouch = touch
        pointerButton = Int32(SHIORIKRKR_BUTTON_LEFT)
        pointer(Int32(SHIORIKRKR_POINTER_DOWN), touch.location(in: view), button: pointerButton)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        sendFingers(touches, phase: 1)
        guard let touch = pointerTouch, touches.contains(touch) else { return }
        pointer(Int32(SHIORIKRKR_POINTER_MOVED), touch.location(in: view))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        sendFingers(touches, phase: 2)
        guard let touch = pointerTouch, touches.contains(touch) else { return }
        pointerTouch = nil
        pointer(Int32(SHIORIKRKR_POINTER_UP), touch.location(in: view), button: pointerButton)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        sendFingers(touches, phase: 2)
        guard let touch = pointerTouch, touches.contains(touch) else { return }
        cancelPointer()
    }

    private func cancelPointer() {
        guard let touch = pointerTouch else { return }
        pointerTouch = nil
        pointer(Int32(SHIORIKRKR_POINTER_CANCEL), touch.location(in: view), button: pointerButton)
    }

    @objc private func rightClick(_ gesture: UITapGestureRecognizer) {
        cancelPointer()
        releaseSkipLatch()
        let point = gesture.location(in: view)
        pointer(Int32(SHIORIKRKR_POINTER_DOWN), point, button: Int32(SHIORIKRKR_BUTTON_RIGHT))
        pointer(Int32(SHIORIKRKR_POINTER_UP), point, button: Int32(SHIORIKRKR_BUTTON_RIGHT))
    }

    @objc private func scrollBack(_ gesture: UISwipeGestureRecognizer) {
        cancelPointer()
        let (x, y) = normalized(gesture.location(in: view))
        api?.pointee.wheel(1, x, y)
    }

    /// Ctrl held down by a two-finger swipe right: KAG skips while it's down, until the next
    /// touch lets it go.
    @objc private func swipedSkip() {
        cancelPointer()
        if skipLatched {
            releaseSkipLatch()
            return
        }
        skipLatched = true
        press(0x11, down: true)
    }

    private func releaseSkipLatch() {
        guard skipLatched else { return }
        skipLatched = false
        sendKey(0x11, down: false)
    }

    // MARK: Leaving

    @objc private func askToLeave(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, leaveAlert == nil, !leaving else { return }
        cancelPointer()
        releaseSkipLatch()
        let alert = UIAlertController(title: nil, message: "Выйти из игры?", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Выйти", style: .destructive) { [weak self] _ in
            self?.leaveAlert = nil
            self?.saveSystemData()
            self?.leave()
        })
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel) { [weak self] _ in
            self?.leaveAlert = nil
        })
        leaveAlert = alert
        present(alert, animated: true)
    }

    private func fail(_ message: String) {
        let alert = UIAlertController(title: "Игра не запустилась", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.leave() })
        present(alert, animated: true)
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        displayLink?.invalidate()
        displayLink = nil
        releaseSkipLatch()
        api?.pointee.stop()
        OrientationLock.set(.all, in: view.window?.windowScene)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        onExit()
    }

    private func evaluate(_ tjs: String) -> String? {
        guard let api, !ticking, !leaving else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let status = api.pointee.eval(tjs, &buffer, UInt32(buffer.count))
        guard status == 0 else {
            KrkrLog.write("TJS didn't run (\(status)): \(String(cString: buffer))")
            return nil
        }
        return String(cString: buffer)
    }

    /// KAG's system data (settings, read text) as the app leaves the screen.
    private func saveSystemData() {
        let tjs = """
            (function() {
                if (typeof global.kag != "Object" || !isvalid kag) return "none";
                if (typeof kag.saveSystemVariables != "Object") return "none";
                kag.saveSystemVariables();
                return "system";
            })()
            """
        if let result = evaluate(tjs) {
            KrkrLog.write("System data: \(result)")
        }
    }
}

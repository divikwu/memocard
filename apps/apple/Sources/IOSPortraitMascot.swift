import SwiftUI
import UIKit

// 3×3 atlas cells and millisecond holds from preview/devinV3Clips.ts and DevinPortrait.tsx.
private enum PortraitMotion {
    enum Mark: Int {
        case sparkles = 1, glint, bulb, question, flash, hearts, sleep, notes, surprise, ellipsis, laugh = 13

        func placement(for icon: IOSAppIcon) -> (x: CGFloat, y: CGFloat, size: CGFloat) {
            switch self {
            case .sparkles: (24, 50, 44)
            case .glint: (60, 68, 26)
            case .bulb: (151, 34, 48)
            case .question: (27, 43, 44)
            case .flash:
                switch icon {
                case .mia: (63, 64, 34)
                case .coco: (59, 62, 34)
                default: (63, 73, 34)
                }
            case .hearts: (150, 53, 46)
            case .sleep: (146, 38, 50)
            case .notes: (154, 48, 40)
            case .surprise: (151, 44, 42)
            case .ellipsis: (150, 42, 46)
            case .laugh: (151, 45, 42)
            }
        }
    }

    typealias Frame = (sheet: String, cell: Int, ms: Int, mark: Mark?)
    struct Clip {
        let peak: Int
        let frames: [Frame]
        var lowerOnInterrupt = false

        func release(at index: Int) -> [Frame] {
            if lowerOnInterrupt { return Array(frames.suffix(index == peak ? 2 : 1)) }
            // Retrace a partial lift or finish lowering. Skip repeated waves, laughs and yawns.
            let poses = index < peak ? Array(frames[...index].reversed()) : Array(frames[index...])
            var path: [Frame] = []
            for pose in poses {
                if let repeatIndex = path.firstIndex(where: { $0.sheet == pose.sheet && $0.cell == pose.cell }) {
                    path.removeSubrange(repeatIndex...)
                }
                path.append((pose.sheet, pose.cell, 60, nil))
            }
            path.removeFirst()
            return path.count <= 3 ? path : [path[0], path[path.count / 2], path[path.count - 1]]
        }
    }

    static let devin = [
        // photo
        Clip(peak: 6, frames: [
            ("camera", 1, 55, nil), ("camera", 2, 55, nil), ("camera", 3, 55, nil), ("camera", 4, 55, nil),
            ("camera", 5, 60, nil), ("camera", 6, 100, nil), ("camera", 7, 330, .flash), ("camera", 5, 65, nil),
            ("camera", 4, 75, nil), ("camera", 8, 165, nil), ("camera", 0, 140, nil),
        ]),
        // sip
        Clip(peak: 3, frames: [
            ("coffee", 2, 65, nil), ("coffee", 3, 70, nil), ("coffee", 4, 55, nil), ("coffee", 5, 550, .notes),
            ("coffee", 4, 60, nil), ("coffee", 7, 90, nil), ("coffee", 8, 95, nil), ("lift", 0, 115, nil),
        ]),
        // push
        Clip(peak: 4, frames: [
            ("glasses", 1, 70, nil), ("glasses", 2, 75, nil), ("glasses", 3, 75, nil), ("glasses", 4, 70, nil),
            ("glasses", 5, 340, .glint), ("glasses", 6, 75, nil), ("glasses", 7, 80, nil), ("glasses", 2, 70, nil),
            ("glasses", 8, 165, nil), ("glasses", 0, 130, nil),
        ]),
        // idea
        Clip(peak: 4, frames: [
            ("gaze", 2, 90, nil), ("mood", 3, 360, .question), ("mood", 0, 90, nil), ("mood", 4, 90, nil),
            ("mood", 5, 490, .bulb), ("glasses", 8, 165, nil), ("glasses", 0, 130, nil),
        ]),
        // peace
        Clip(peak: 5, frames: [
            ("lift", 0, 65, nil), ("lift", 3, 65, nil), ("lift", 4, 75, nil), ("signs", 1, 85, nil),
            ("lift", 5, 60, nil), ("signs", 2, 440, .sparkles), ("lift", 5, 85, nil), ("signs", 1, 85, nil),
            ("lift", 4, 75, nil), ("lift", 3, 90, nil), ("lift", 0, 120, nil),
        ]),
        // heart
        Clip(peak: 4, frames: [
            ("lift", 0, 75, nil), ("lift", 6, 75, nil), ("signs", 3, 85, nil), ("signs", 4, 90, nil),
            ("signs", 5, 530, .hearts), ("signs", 4, 90, nil), ("signs", 3, 80, nil), ("lift", 6, 90, nil),
            ("lift", 0, 125, nil),
        ]),
        // sleep
        Clip(peak: 7, frames: [
            ("nap", 0, 170, nil), ("nap", 1, 110, nil), ("nap", 2, 330, nil), ("nap", 1, 85, nil),
            ("nap", 0, 90, nil), ("nap", 3, 130, nil), ("nap", 4, 170, nil), ("nap", 5, 1000, .sleep),
            ("nap", 6, 140, nil), ("nap", 7, 200, nil), ("nap", 8, 270, nil), ("camera", 0, 165, nil),
        ]),
        // hello
        Clip(peak: 3, frames: [
            ("lift", 0, 70, nil), ("social", 0, 95, nil), ("social", 1, 135, nil), ("social", 2, 230, .sparkles),
            ("social", 1, 120, nil), ("social", 2, 170, nil), ("social", 1, 110, nil), ("social", 0, 100, nil),
            ("lift", 0, 125, nil),
        ]),
        // laugh
        Clip(peak: 3, frames: [
            ("glasses", 8, 90, nil), ("social", 3, 110, nil), ("social", 4, 100, nil), ("social", 5, 340, .laugh),
            ("social", 4, 100, nil), ("social", 5, 170, nil), ("social", 4, 105, nil), ("social", 3, 135, nil),
            ("glasses", 8, 165, nil), ("glasses", 0, 130, nil),
        ]),
        // think
        Clip(peak: 3, frames: [
            ("lift", 0, 75, nil), ("social", 6, 90, nil), ("social", 7, 155, nil), ("social", 8, 680, .ellipsis),
            ("social", 7, 145, nil), ("social", 6, 120, nil), ("lift", 0, 150, nil),
        ]),
        // shy
        Clip(peak: 4, frames: [
            ("lift", 0, 90, nil), ("lift", 1, 125, nil), ("signs", 7, 140, nil), ("lift", 8, 90, nil),
            ("signs", 8, 520, .hearts), ("lift", 8, 95, nil), ("signs", 7, 125, nil), ("lift", 1, 115, nil),
            ("lift", 0, 145, nil),
        ]),
        // surprise
        Clip(peak: 1, frames: [
            ("mood", 0, 110, nil), ("mood", 1, 350, .surprise), ("mood", 2, 370, nil), ("mood", 5, 145, nil),
            ("glasses", 8, 165, nil), ("glasses", 0, 130, nil),
        ]),
    ]
    static let breath = Clip(peak: 0, frames: [
        ("mood", 6, 540, nil), ("mood", 7, 650, nil), ("mood", 8, 410, nil), ("mood", 7, 280, nil),
    ])

    static func lift(_ sheet: String, _ start: Int, _ hold: Int, _ mark: Mark? = nil) -> Clip {
        Clip(peak: 2, frames: [
            (sheet, start, 90, nil), (sheet, start + 1, 95, nil), (sheet, start + 2, hold, mark),
            (sheet, start + 1, 100, nil), (sheet, start, 95, nil),
        ], lowerOnInterrupt: true)
    }

    static let sleep = Clip(peak: 3, frames: [
        ("emotions", 3, 180, nil), ("emotions", 4, 360, nil), ("emotions", 5, 200, nil),
        ("emotions", 6, 1100, .sleep), ("emotions", 7, 350, .question), ("emotions", 8, 250, nil),
    ])
    static let mia = [
        lift("reactions", 0, 350, .flash), lift("reactions", 6, 550, .notes),
        Clip(peak: 2, frames: [
            ("emotions", 0, 400, .question), ("emotions", 1, 130, nil),
            ("emotions", 2, 540, .bulb), ("emotions", 8, 160, nil),
        ]),
        lift("hands", 0, 420, .sparkles), lift("hands", 3, 530, .hearts), sleep,
    ]
    static let coco = [
        lift("reactions", 0, 360, .flash), lift("reactions", 6, 580, .notes), lift("hands", 0, 560, .sparkles),
        Clip(peak: 2, frames: [
            ("emotions", 0, 360, .question), ("emotions", 1, 190, nil), ("emotions", 2, 550, .bulb),
        ]),
        lift("hands", 3, 460, .sparkles), lift("hands", 6, 620, .hearts), sleep,
    ]
    static let wind = Clip(peak: 3, frames: [
        ("breeze", 0, 110, nil), ("breeze", 1, 140, nil), ("breeze", 2, 240, nil), ("breeze", 3, 460, nil),
        ("breeze", 2, 180, nil), ("breeze", 4, 160, nil), ("breeze", 5, 120, nil),
    ])

    static func clips(for icon: IOSAppIcon) -> (clicks: [Clip], rests: [Clip]) {
        switch icon {
        case .devin: (devin, [devin[1], devin[2], devin[9], devin[10], devin[6], devin[3]])
        case .mia: (mia, [mia[1], mia[2], lift("hands", 6, 440), sleep])
        case .coco: (coco, [wind, lift("breeze", 6, 440), coco[1], sleep])
        default: ([], [])
        }
    }
}

struct IOSPortraitMascot: UIViewRepresentable {
    let icon: IOSAppIcon
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> PortraitButton { PortraitButton(icon: icon) }
    func updateUIView(_ view: PortraitButton, context: Context) { view.reduced = reduceMotion }

    final class PortraitButton: UIButton {
        private let icon: IOSAppIcon
        private typealias Clip = PortraitMotion.Clip
        private typealias Frame = PortraitMotion.Frame
        private enum Playback { case action, idle, blink, transition, gaze }

        private let clips: (clicks: [Clip], rests: [Clip])
        private let stage = CALayer(), face = CALayer(), overlay = CALayer(), symbol = CALayer()
        private var mark: PortraitMotion.Mark?
        private var animation: Task<Void, Error>?
        private var selection: Task<Void, Error>?
        private var idle: Task<Void, Error>?
        private var blink: Task<Void, Error>?
        private var playing: (clip: Clip, index: Int, kind: Playback)?
        private var recentRests: [Int] = []
        private var lastTap: ContinuousClock.Instant?
        private var tapIndex = 0
        private var direction = 4
        private lazy var pointer = UIHoverGestureRecognizer(target: self, action: #selector(aim))
        private var scrolling: NSKeyValueObservation?
        var reduced = false {
            didSet { if reduced != oldValue { reset() } }
        }

        init(icon: IOSAppIcon) {
            self.icon = icon
            clips = PortraitMotion.clips(for: icon)
            super.init(frame: .zero)
            accessibilityLabel = "MemoCard 吉祥物"
            accessibilityIdentifier = "home-mascot"
            accessibilityValue = icon.title
            addTarget(self, action: #selector(tap), for: .primaryActionTriggered)
            stage.bounds = CGRect(x: 0, y: 0, width: 180, height: 180)
            layer.addSublayer(stage)
            for part in [face, overlay] {
                part.frame = stage.bounds
                stage.addSublayer(part)
            }
            overlay.addSublayer(symbol)
            rest()
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            stage.position = CGPoint(x: bounds.midX, y: bounds.midY)
            stage.setAffineTransform(CGAffineTransform(scaleX: bounds.width / 180, y: bounds.height / 180))
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pointer.view?.removeGestureRecognizer(pointer)
            scrolling = nil
            direction = 4
            lastTap = nil
            reset()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UICollectionView) { ancestor = view.superview }
            guard let collection = ancestor as? UICollectionView else { return }
            collection.addGestureRecognizer(pointer)
            scrolling = collection.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.aim() }
            }
        }

        @objc private func aim() {
            let cells = [5, 8, 7, 6, 3, 0, 1, 2]
            var next = 4
            var lead = direction == 4
            if pointer.state == .began || pointer.state == .changed {
                let point = pointer.location(in: self)
                let dx = point.x - bounds.midX, dy = point.y - bounds.midY
                let radius: CGFloat = icon == .devin && direction != 4 ? 62 : 70
                if hypot(dx, dy) >= bounds.width * radius / 180 {
                    let angle = atan2(dy, dx), sector = CGFloat.pi / 4
                    if let old = cells.firstIndex(of: direction) {
                        let delta = angle - CGFloat(old) * sector
                        if cos(delta) > cos(sector / 2 + 0.12) { return }
                        lead = cos(delta) < 0
                    }
                    next = cells[(Int(round(angle / sector)) + 8) % 8]
                }
            }
            guard next != direction else { return }
            direction = next
            if icon == .devin { scheduleIdle() }
            guard selection == nil, playing?.kind != .action, playing?.kind != .transition else { return }
            if icon == .devin, let playing, playing.kind == .idle {
                transition(playing.clip.release(at: playing.index))
            } else {
                animation?.cancel()
                playing = nil
                follow(lead: lead)
                if icon != .devin { scheduleIdle() }
            }
        }

        @objc private func tap() {
            let now = ContinuousClock.now
            defer { lastTap = now }
            if clips.clicks.isEmpty {
                tapIndex = lastTap.map { $0.duration(to: now) < .milliseconds(1600) } == true ? (tapIndex + 1) % 4 : 0
                let frames: [Frame] = tapIndex == 3 ? [("reactions", 7, 1100, nil)] :
                    [("reactions", 0, 120, nil), ("reactions", [1, 2, 8][tapIndex], 440, nil)]
                play(Clip(peak: 0, frames: frames), as: .action)
                return
            }

            let clip = clips.clicks[tapIndex]
            tapIndex = (tapIndex + 1) % clips.clicks.count
            if reduced {
                let key = clip.frames[clip.peak]
                play(Clip(peak: 0, frames: [(key.sheet, key.cell, 900, key.mark)]), as: .action)
                return
            }
            if icon == .devin { scheduleIdle() }
            else { idle?.cancel() }
            // Gather a burst of taps while the previous prop lowers or the eyes blink.
            if selection == nil {
                if let playing, icon == .devin || playing.clip.lowerOnInterrupt {
                    transition(playing.clip.release(at: playing.index))
                } else if icon == .devin {
                    transition([("half", direction, 45, nil), ("closed", 4, 65, nil), ("half", 4, 75, nil)])
                } else {
                    transition([("reactions", 3, 45, nil), ("reactions", 4, 65, nil),
                                ("reactions", 3, 40, nil), ("reactions", 5, 65, nil)])
                }
            } else if playing == nil { rest() }
            selection?.cancel()
            selection = Task { [weak self] in
                try await Task.sleep(for: .milliseconds(185))
                self?.selection = nil
                self?.play(clip, as: .action)
            }
        }

        private func transition(_ frames: [Frame]) {
            animation?.cancel()
            playing = nil
            if !frames.isEmpty { play(Clip(peak: 0, frames: frames), as: .transition) }
        }

        private func reset() {
            animation?.cancel()
            playing = nil
            selection?.cancel()
            selection = nil
            rest()
            scheduleBlink()
            scheduleIdle()
        }

        private func scheduleBlink() {
            blink?.cancel()
            guard window != nil, !reduced, !clips.clicks.isEmpty else { return }
            let delay = icon == .devin ? Int.random(in: 3000...7000) : 4800
            blink = Task { [weak self] in
                try await Task.sleep(for: .milliseconds(delay))
                guard let self else { return }
                if playing == nil, selection == nil {
                    if icon == .devin {
                        var frames: [Frame] = [("half", direction, 55, nil), ("closed", direction, 80, nil),
                                               ("half", direction, 60, nil)]
                        if Int.random(in: 0..<10) == 0 {
                            frames += [("directions", direction, 145, nil)] + frames
                        }
                        play(Clip(peak: 1, frames: frames), as: .blink)
                    } else if direction == 4 {
                        play(Clip(peak: 1, frames: [("reactions", 3, 50, nil), ("reactions", 4, 100, nil),
                                                    ("reactions", 3, 50, nil)]), as: .blink)
                    }
                }
                scheduleBlink()
            }
        }

        private func scheduleIdle(light: Bool = true) {
            idle?.cancel()
            guard window != nil, !reduced, !clips.rests.isEmpty else { return }
            let delay: Int
            if icon == .devin {
                delay = light ? .random(in: 5200...9200) : .random(in: 7200...14200)
            } else {
                guard direction == 4 else { return }
                delay = (recentRests.isEmpty && lastTap == nil ? 5000 : 8000) + .random(in: 0...3000)
            }
            idle = Task { [weak self] in
                try await Task.sleep(for: .milliseconds(delay))
                guard let self else { return }
                if selection == nil, playing == nil || playing?.kind == .blink {
                    if icon == .devin && light {
                        play(PortraitMotion.breath, as: .idle)
                    } else if let index = clips.rests.indices.filter({ !self.recentRests.contains($0) }).randomElement() {
                        recentRests = [index] + recentRests.prefix(1)
                        play(clips.rests[index], as: .idle)
                    }
                }
                if icon == .devin { scheduleIdle(light: !light) }
            }
        }

        private func play(_ clip: Clip, as kind: Playback) {
            animation?.cancel()
            animation = Task { [weak self] in
                var deadline = ContinuousClock.now
                for (index, frame) in clip.frames.enumerated() {
                    try Task.checkCancellation()
                    self?.playing = (clip, index, kind)
                    self?.show(frame)
                    deadline += .milliseconds(frame.ms)
                    try await Task.sleep(until: deadline, clock: .continuous)
                }
                guard let self else { return }
                playing = nil
                guard selection == nil else { return }
                if kind == .action || kind == .idle {
                    scheduleBlink()
                    if icon != .devin { scheduleIdle() }
                }
                follow(lead: kind != .gaze && (kind != .blink || clip.frames[0].cell != direction))
            }
        }

        private func follow(lead: Bool) {
            if lead, icon == .devin, direction != 4, !reduced {
                play(Clip(peak: 0, frames: [("gaze", direction, 100, nil)]), as: .gaze)
            } else { rest() }
        }

        private func rest() { show(("directions", direction, 0, nil)) }

        private func show(_ frame: Frame) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            face.contents = UIImage(named: "memocard-\(icon.portraitSource)-\(frame.sheet).webp")?.cgImage
            face.contentsRect = cellRect(frame.cell)
            if mark != frame.mark {
                mark = frame.mark
                overlay.removeAllAnimations()
                symbol.removeAllAnimations()
                symbol.isHidden = mark == nil
                if let mark {
                    let (x, y, size) = mark.placement(for: icon)
                    let sheet = mark.rawValue < 9 ? "zhixing-marks" : "devin-studio-accents"
                    symbol.contents = UIImage(named: "memocard-\(sheet).webp")?.cgImage
                    symbol.contentsRect = cellRect(mark.rawValue % 9)
                    symbol.frame = CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)
                    if !reduced {
                        mark.animate(symbol)
                        let fade = CAKeyframeAnimation(keyPath: "opacity")
                        fade.keyTimes = [0, 0.15, 0.78, 1]
                        fade.values = [0, 1, 1, 0]
                        fade.duration = Double(frame.ms) / 1000
                        fade.fillMode = .forwards
                        fade.isRemovedOnCompletion = false
                        overlay.add(fade, forKey: "opacity")
                    }
                }
            }
            CATransaction.commit()
        }

        private func cellRect(_ cell: Int) -> CGRect {
            CGRect(x: CGFloat(cell % 3) / 3, y: CGFloat(cell / 3) / 3, width: 1.0 / 3, height: 1.0 / 3)
        }
    }
}

private extension IOSAppIcon {
    var portraitSource: String {
        switch self {
        case .devin: "devin-v3"
        case .mia: "mia-portrait"
        case .coco: "coco-portrait"
        case .max: "atuo-portrait"
        case .kiki: "xiaojing-portrait"
        case .kai: "qingye-portrait"
        case .momo: "xiaoman-portrait"
        case .standard: preconditionFailure("The default mascot uses its own artwork")
        }
    }
}

// Match the symbol keyframes on the preview's 180-point stage.
private extension PortraitMotion.Mark {
    func animate(_ layer: CALayer) {
        let times: [NSNumber], duration: Double
        let scales: [Double], degrees: [Double], opacity: [Double]
        let flash = self == .glint || self == .flash
        switch self {
        case .glint, .flash:
            times = [0, 0.28, 0.60, 1]
            duration = 0.41
            scales = [0.25, 1.12, 0.9, 0.45]
            degrees = [-24, 0, 8, 18]
            opacity = [0, 1, 1, 0]
        case .hearts, .sleep, .notes:
            times = [0, 0.26, 0.80, 1]
            duration = self == .sleep ? 1.1 : self == .hearts ? 0.82 : 0.6
            scales = [0.5, 1.04, 1, 1]
            degrees = [0, -4, 3, 4]
            opacity = [0, 1, 1, 0]
        default:
            times = [0, 0.45, 0.75, 1]
            duration = 0.34
            scales = [0.45, 1.12, 0.96, 1]
            degrees = [-12, 4, -1, 0]
            opacity = [0, 1, 1, 1]
        }
        let origin = flash ? 0 : layer.bounds.height * 0.35
        let offsets: [CGFloat] = [.hearts, .sleep, .notes].contains(self) ? [6, 0, -4, -7] : [0, 0, 0, 0]
        let transforms = scales.indices.map { i in
            let transform = CGAffineTransform(translationX: 0, y: origin + offsets[i])
                .rotated(by: degrees[i] * .pi / 180).scaledBy(x: scales[i], y: scales[i])
                .translatedBy(x: 0, y: -origin)
            return NSValue(caTransform3D: CATransform3DMakeAffineTransform(transform))
        }
        for (key, values) in [("transform", transforms as [Any]), ("opacity", opacity as [Any])] {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.keyTimes = times
            animation.duration = duration
            animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeOut), count: 3)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: key)
        }
    }
}

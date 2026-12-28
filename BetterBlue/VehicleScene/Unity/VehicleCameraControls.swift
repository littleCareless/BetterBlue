import SwiftUI
import UIKit

struct VehicleCameraFraming: Equatable {
    static let home = VehicleCameraFraming(yaw: -0.28, zoom: 1.39, offset: CGPoint(x: 0, y: 0.06))
    var yaw: Float = 0
    var zoom: CGFloat = 1
    var offset: CGPoint = .zero
}

struct VehicleCameraTouchLayer: UIViewRepresentable {
    @Binding var framing: VehicleCameraFraming
    let enabled: Bool
    var resetFraming = VehicleCameraFraming()

    func makeCoordinator() -> Coordinator { Coordinator(framing: $framing, resetFraming: resetFraming) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isOpaque = false
        let input = context.coordinator

        let orbit = UIPanGestureRecognizer(target: input, action: #selector(Coordinator.orbit(_:)))
        orbit.maximumNumberOfTouches = 1
        let pan = UIPanGestureRecognizer(target: input, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: input, action: #selector(Coordinator.pinch(_:)))
        let reset = UITapGestureRecognizer(target: input, action: #selector(Coordinator.reset(_:)))
        reset.numberOfTapsRequired = 2

        for gesture in [orbit, pan, pinch, reset] as [UIGestureRecognizer] {
            gesture.delegate = input
            view.addGestureRecognizer(gesture)
        }
        input.orbitGesture = orbit
        view.isUserInteractionEnabled = enabled
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.framing = $framing
        view.isUserInteractionEnabled = enabled
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var framing: Binding<VehicleCameraFraming>
        weak var orbitGesture: UIPanGestureRecognizer?
        let resetFraming: VehicleCameraFraming

        init(framing: Binding<VehicleCameraFraming>, resetFraming: VehicleCameraFraming) {
            self.framing = framing
            self.resetFraming = resetFraming
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === orbitGesture, let orbitGesture else { return true }
            let velocity = orbitGesture.velocity(in: orbitGesture.view)
            return abs(velocity.x) > abs(velocity.y) * 1.3
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            // Let a two-finger drag and pinch compose in the same viewport.
            gestureRecognizer.view === other.view
                && (gestureRecognizer is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer)
        }

        @objc func orbit(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed else { return }
            let x = gesture.translation(in: gesture.view).x
            gesture.setTranslation(.zero, in: gesture.view)
            framing.wrappedValue.yaw = (framing.wrappedValue.yaw + Float(x) * 0.008)
                .truncatingRemainder(dividingBy: 2 * .pi)
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed, let view = gesture.view else { return }
            let distance = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            let current = framing.wrappedValue.offset
            framing.wrappedValue.offset = CGPoint(
                x: min(0.40, max(-0.40, current.x + distance.x / max(1, view.bounds.width))),
                y: min(0.40, max(-0.40, current.y + distance.y / max(1, view.bounds.height)))
            )
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed else { return }
            framing.wrappedValue.zoom = min(1.85, max(0.55, framing.wrappedValue.zoom * gesture.scale))
            gesture.scale = 1
        }

        @objc func reset(_ gesture: UITapGestureRecognizer) {
            guard framing.wrappedValue != resetFraming else { return }
            framing.wrappedValue = resetFraming
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }
}

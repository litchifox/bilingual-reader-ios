import Foundation

/// Manages countdown tasks for sleep timers independently from audio playback engines.
@MainActor
final class SleepTimerController {
    private var task: Task<Void, Never>?

    func start(minutes: Int, onTick: @escaping @MainActor (Int?) -> Void, onExpired: @escaping @MainActor () -> Void) {
        cancel(onTick: onTick)
        guard minutes > 0 else { return }

        var remaining = minutes * 60
        onTick(remaining)

        task = Task {
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                remaining -= 1
                onTick(remaining)
            }
            guard !Task.isCancelled else { return }
            onExpired()
        }
    }

    func cancel(onTick: (@MainActor (Int?) -> Void)? = nil) {
        task?.cancel()
        task = nil
        onTick?(nil)
    }
}

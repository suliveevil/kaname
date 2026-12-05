import Foundation

/// The one place that owns "this callback is delivered on the main queue, so the main actor is
/// where it runs".
///
/// `NotificationCenter` takes a non-isolated `@Sendable` closure and has no main-actor
/// overload, so every observer that wanted main-actor state wrote `MainActor.assumeIsolated`
/// for itself: the same assertion, twenty times, each one a runtime trap instead of a
/// compile-time proof, and each one a place where a future `queue:` change would go unnoticed
/// until it crashed. Here the assertion is written once, next to the `queue: .main` that
/// justifies it, and the handlers are typed `@MainActor @Sendable` — so their bodies are
/// checked by the compiler like any other main-actor code.
@MainActor
enum MainActorDelivery {

    /// Observes `name` on the main queue and runs `handler` on the main actor.
    ///
    /// For a notification whose payload matters, use the `extract:` overload: `Notification`
    /// is not `Sendable`, so it cannot cross into a main-actor closure.
    static func observe(
        _ name: NSNotification.Name,
        object: Any? = nil,
        center: NotificationCenter = .default,
        handler: @escaping @MainActor @Sendable () -> Void
    ) -> NSObjectProtocol {
        center.addObserver(forName: name, object: object, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }
    }

    /// The same, for a notification that carries something the handler needs.
    ///
    /// `extract` runs in the notification centre's own delivery context and returns only a
    /// `Sendable` value, which is what lets the payload cross onto the main actor at all.
    static func observe<Value: Sendable>(
        _ name: NSNotification.Name,
        object: Any? = nil,
        center: NotificationCenter = .default,
        extract: @escaping @Sendable (Notification) -> Value,
        handler: @escaping @MainActor @Sendable (Value) -> Void
    ) -> NSObjectProtocol {
        center.addObserver(forName: name, object: object, queue: .main) { note in
            let value = extract(note)
            MainActor.assumeIsolated { handler(value) }
        }
    }
}

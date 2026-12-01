import Foundation

extension NativeLogbookDraft {
    /// Preserve event identity/time/operation correlation. Body/category never determine success.
    package init(productEvent event: ProductEvent, context supplied: NativeLogbookContext? = nil) {
        var context = supplied ?? .init(correlationID: event.operationID ?? event.id, observation: .legacyProductEvent)
        if let operation = event.operationID { context.correlationID = operation }
        // The legacy event does not carry a receipt. Extra context cannot upgrade its outcome.
        context.observation = .legacyProductEvent
        self.init(eventID: event.id, time: event.time, source: .unknown, action: .legacyEvent,
                  severity: .info, outcome: .unknown, context: context,
                  freeText: event.message)
    }
}

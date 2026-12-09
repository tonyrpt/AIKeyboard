import Foundation

@main
struct ReplyQualityChecks {
    static func main() throws {
        let English = [
            "I'm so sorry. That sounds like a really hard day.",
            "Take the evening for yourself. There's no rush to reply.",
            "Thanks for telling me. I hope tomorrow feels a little lighter."
        ]
        let Spanish = [
            "Gracias por avisarme con tiempo.",
            "Entendido, la cita ahora es el jueves a las tres.",
            "Sí, ya me llegó el aviso."
        ]
        let englishPurposes = ["empathize", "offerNextStep", "showAppreciation"]
        let spanishPurposes = ["showAppreciation", "acknowledge", "answer"]
        precondition(ReplyQuality.accepts(English, purposes: englishPurposes, previous: []))
        precondition(ReplyQuality.accepts(Spanish, purposes: spanishPurposes, previous: []))
        precondition(!ReplyQuality.accepts(English, purposes: ["empathize", "empathize", "showAppreciation"], previous: []))
        precondition(!ReplyQuality.accepts(Spanish, purposes: ["acknowledge", "acknowledge", "acknowledge"], previous: []))
        precondition(!ReplyQuality.accepts([Spanish[0], Spanish[0].uppercased() + "!", Spanish[2]],
                                          purposes: spanishPurposes, previous: []))
        precondition(!ReplyQuality.accepts(English, purposes: englishPurposes, previous: [English[1]]))
        precondition(!ReplyQuality.accepts([
            "I appreciate the update about the meeting tomorrow morning.",
            "I really appreciate the update about the meeting tomorrow morning.",
            "Thanks for the heads-up."
        ], purposes: englishPurposes, previous: []))
        precondition(!ReplyQuality.accepts(["", Spanish[1], Spanish[2]], purposes: spanishPurposes, previous: []))

        let draft = "Ill be there around 7. Do you want me to bring anything?"
        let repaired = "I'll be there around 7. Do you want me to bring anything?"
        precondition(RewriteQuality.fixingObviousContractions(draft) == repaired)
        precondition(RewriteQuality.changed(repaired, from: draft))
        precondition(RewriteQuality.preservesNumbers(repaired, from: draft))
        precondition(!RewriteQuality.preservesNumbers("I'll be there around 8.", from: draft))
        precondition(!RewriteQuality.changed("  I’ll be there around 7.\nDo you want me to bring anything? ", from: repaired))
        precondition(RewriteQuality.fixingObviousContractions("I'm ill.") == "I'm ill.")
        precondition(RewriteQuality.changed("¿Nos vemos?", from: "Nos vemos?"))

        precondition(DraftTranslationLanguage.normalized("en_US") == "en")
        precondition(DraftTranslationLanguage.normalized("en-GB") == "en")
        precondition(DraftTranslationLanguage.normalized("es-419") == "es")
        precondition(DraftTranslationLanguage.normalized("zh-Hant") != DraftTranslationLanguage.normalized("zh-Hans"))

        let document = UUID()
        let visible = DraftSnapshot(document: document, selection: nil, before: "See you ", after: "tomorrow.")
        precondition(visible.source == "See you tomorrow.")
        precondition(!visible.canReplace(in: visible))
        let selection = DraftSnapshot(document: document, selection: "you", before: "See ", after: " tomorrow.")
        precondition(selection.source == "you" && selection.canReplace(in: selection))
        precondition(!selection.canReplace(in: DraftSnapshot(document: document, selection: "you", before: "Call ", after: " tomorrow.")))
        precondition(!selection.canReplace(in: DraftSnapshot(document: UUID(), selection: "you", before: "See ", after: " tomorrow.")))

        let message = "La cita pasó al jueves a las tres. ¿Te llegó el aviso?"
        let earlier = "La clínica cambiará el horario de la cita."
        for context in [[], [earlier]] {
            let payload = try ReplyQuality.payload(message: message, confirmedEarlierMessages: context, previous: Spanish)
            let data = try JSONDecoder().decode([String: [String]].self, from: Data(payload.utf8))
            precondition(data["incomingMessage"] == [message])
            precondition(data["confirmedEarlierMessages"] == context)
            precondition(data["previousReplies"] == Spanish)
        }
        print("Reply quality checks passed.")
    }
}

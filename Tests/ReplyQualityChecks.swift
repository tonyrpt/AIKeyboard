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
            "Gracias por avisarme del cambio al jueves.",
            "Entendido, la cita quedó para el jueves a las tres.",
            "Ya tengo el nuevo horario: jueves, 3 de la tarde."
        ]
        precondition(ReplyQuality.accepts(English, previous: []))
        precondition(ReplyQuality.accepts(Spanish, previous: []))
        precondition(!ReplyQuality.accepts([Spanish[0], "GRACIAS POR AVISARME DEL CAMBIO AL JUEVES!", Spanish[2]], previous: []))
        precondition(!ReplyQuality.accepts(English, previous: [English[1]]))
        precondition(!ReplyQuality.accepts([
            "I appreciate the update about the meeting tomorrow morning.",
            "I really appreciate the update about the meeting tomorrow morning.",
            "Thanks for the heads-up."
        ], previous: []))
        precondition(!ReplyQuality.accepts(["", Spanish[1], Spanish[2]], previous: []))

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

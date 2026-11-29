import Foundation

protocol ChatPersisting: Sendable {
    func prepare(paperTitle: String) async throws
    func saveTurn(userMessage: ChatMessage, assistantMessage: ChatMessage, paperTitle: String) async throws
}

actor ParseChatPersistenceService: ChatPersisting {
    private let destination: SavedPaperDestination
    private let settings: ParseRESTSettings?
    private let session: URLSession
    private let sessionToken: @Sendable () -> String?

    private var conversationId: String?
    private var nextSequenceNumber: Int
    private var savedMessageIDs: Set<UUID> = []
    private let conversationRequestID = UUID()

    init(
        destination: SavedPaperDestination,
        conversationId: String? = nil,
        nextSequenceNumber: Int = 0,
        settings: ParseRESTSettings? = .fromParseConfiguration(),
        session: URLSession = .shared,
        sessionToken: @escaping @Sendable () -> String? = { KeychainSessionStore().read() }
    ) {
        self.destination = destination
        self.conversationId = conversationId
        self.nextSequenceNumber = nextSequenceNumber
        self.settings = settings
        self.session = session
        self.sessionToken = sessionToken
    }

    func prepare(paperTitle: String) async throws {
        guard conversationId == nil else { return }
        let body: [String: Any] = [
            "projectId": destination.project.id,
            "paperId": destination.paperId,
            "title": paperTitle,
            "ACL": ownerACL,
        ]
        conversationId = try await create(className: "Conversation", body: body, requestID: conversationRequestID)
    }

    func saveTurn(userMessage: ChatMessage, assistantMessage: ChatMessage, paperTitle: String) async throws {
        try await prepare(paperTitle: paperTitle)
        guard let conversationId else { throw ProjectServiceError.unexpectedResponse }

        try await saveMessage(userMessage, conversationId: conversationId)
        try await saveMessage(assistantMessage, conversationId: conversationId)
        try await touchConversation(conversationId, title: paperTitle)
        try await ParseProjectService(settings: settings, session: session, sessionToken: sessionToken)
            .touchProject(destination.project.id, ownerId: destination.project.ownerId)
    }

    private var ownerACL: [String: [String: Bool]] {
        [destination.project.ownerId: ["read": true, "write": true]]
    }

    private func saveMessage(_ message: ChatMessage, conversationId: String) async throws {
        guard !savedMessageIDs.contains(message.id) else { return }
        _ = try await create(
            className: "Message",
            body: [
                "conversationId": conversationId,
                "role": message.role.rawValue,
                "content": message.text,
                "sequenceNumber": nextSequenceNumber,
                "ACL": ownerACL,
            ], requestID: message.id
        )
        savedMessageIDs.insert(message.id)
        nextSequenceNumber += 1
    }

    private func create(className: String, body: [String: Any], requestID: UUID) async throws -> String {
        var request = try makeRequest(
            className: className,
            method: "POST",
            objectId: nil,
            body: body
        )
        request.setValue(requestID.uuidString, forHTTPHeaderField: "X-Parse-Request-Id")
        let data = try await perform(request, operation: "create \(className)")
        guard let response = try? JSONDecoder().decode(ChatCreateResponse.self, from: data) else {
            logDecodeFailure(className: className, data: data)
            throw ProjectServiceError.unexpectedResponse
        }
        return response.objectId
    }

    private func touchConversation(_ objectId: String, title: String) async throws {
        let request = try makeRequest(
            className: "Conversation",
            method: "PUT",
            objectId: objectId,
            body: ["title": title, "paperId": destination.paperId]
        )
        _ = try await perform(request, operation: "update Conversation")
    }

    private func makeRequest(
        className: String,
        method: String,
        objectId: String?,
        body: [String: Any]
    ) throws -> URLRequest {
        guard let settings else { throw ProjectServiceError.notConfigured }
        guard let token = sessionToken(), !token.isEmpty else { throw ProjectServiceError.notLoggedIn }
        var url = settings.baseURL.appendingPathComponent("classes/\(className)")
        if let objectId {
            url.appendPathComponent(objectId)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(settings.applicationID, forHTTPHeaderField: "X-Parse-Application-Id")
        request.setValue(settings.restAPIKey, forHTTPHeaderField: "X-Parse-REST-API-Key")
        request.setValue(token, forHTTPHeaderField: "X-Parse-Session-Token")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
        #if DEBUG
        if let httpBody = request.httpBody {
            print("[ParseChatPersistenceService] \(method) \(url.absoluteString) request body:\n\(String(decoding: httpBody, as: UTF8.self))")
        }
        #endif
        return request
    }

    private func perform(_ request: URLRequest, operation: String) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            #if DEBUG
            print("[ParseChatPersistenceService] \(operation) network error: \(error)")
            #endif
            throw ProjectServiceError(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw ProjectServiceError.unexpectedResponse
        }
        guard (200...299).contains(http.statusCode) else {
            #if DEBUG
            print("[ParseChatPersistenceService] \(operation) HTTP \(http.statusCode): \(String(decoding: data, as: UTF8.self))")
            #endif
            if let parseError = try? JSONDecoder().decode(ChatParseError.self, from: data) {
                if parseError.code == 209 {
                    throw ProjectServiceError.sessionExpired
                }
                throw ProjectServiceError.backend(code: parseError.code, message: parseError.error)
            }
            throw ProjectServiceError.server(statusCode: http.statusCode)
        }
        return data
    }

    private func logDecodeFailure(className: String, data: Data) {
        #if DEBUG
        print("[ParseChatPersistenceService] Could not decode \(className): \(String(decoding: data, as: UTF8.self))")
        #endif
    }
}

private struct ChatCreateResponse: Decodable {
    let objectId: String
}

private struct ChatParseError: Decodable {
    let code: Int
    let error: String
}

import Foundation

struct RemoteError: LocalizedError {
    let message: String
    /// The same request may work later: the server was busy or failing.
    var isTransient = false
    /// HTTP status, when the server answered.
    var status: Int?
    var errorDescription: String? { message }

    /// Whether trying again later makes sense: no connection, or a busy server.
    static func isTransient(_ error: Error) -> Bool {
        if let error = error as? RemoteError { return error.isTransient }
        return error is URLError
    }
}

/// An entry of a provider's model list.
struct RemoteModel {
    let id: String
    /// What the model returns ("text", "transcription"…); only OpenRouter tells.
    let outputs: [String]?
}

/// Minimal client for OpenAI-compatible services: speech-to-text and chat completions.
enum OpenAICompatible {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration)
    }()

    // MARK: - Speech to text

    /// Sends 16 kHz mono Int16 PCM to `{baseURL}/audio/transcriptions` and returns the transcript.
    static func transcribe(
        pcm16: Data, provider: Provider, apiKey: String, language: DictationLanguage
    ) async throws -> String {
        guard !provider.transcriptionModel.isEmpty else {
            throw RemoteError(message: String(localized: "У провайдера «\(provider.name)» не задана модель распознавания"))
        }
        var request = try makeRequest(provider: provider, path: "audio/transcriptions", apiKey: apiKey)
        let wav = PCM.wav(fromInt16: pcm16)
        let body: Data

        switch provider.api {
        case .openAIMultipart:
            let boundary = "golos-\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            var fields = [("model", provider.transcriptionModel), ("response_format", "json")]
            if provider.transcriptionModel == "gpt-transcribe" {
                // This model takes a list and rejects the singular field.
                fields += language.isoCodes.map { ("languages[]", $0) }
            } else if let code = language.isoCode {
                fields.append(("language", code))
            }
            body = multipart(boundary: boundary, fields: fields, fileName: "audio.wav", fileType: "audio/wav", file: wav)

        case .openRouterJSON:
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var json: [String: Any] = [
                "model": provider.transcriptionModel,
                "input_audio": ["data": wav.base64EncodedString(), "format": "wav"],
            ]
            if let code = language.isoCode { json["language"] = code }
            body = try JSONSerialization.data(withJSONObject: json)
        }

        let object = try await send(request, body: body)
        guard let text = object["text"] as? String else {
            throw RemoteError(message: String(localized: "В ответе «\(provider.name)» нет поля text"))
        }
        return text
    }

    // MARK: - Chat

    /// One system + user exchange through `{baseURL}/chat/completions`; returns the reply text.
    static func chat(system: String, user: String, provider: Provider, apiKey: String) async throws -> String {
        guard !provider.chatModel.isEmpty else {
            throw RemoteError(message: String(localized: "У провайдера «\(provider.name)» не задана модель для клинапа"))
        }
        var request = try makeRequest(provider: provider, path: "chat/completions", apiKey: apiKey)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // No temperature: some model families reject any value but their default.
        var json: [String: Any] = [
            "model": provider.chatModel,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        let object: [String: Any]
        if let effort = quickEffort(for: provider.chatModel) {
            do {
                json["reasoning_effort"] = effort
                object = try await send(request, body: try JSONSerialization.data(withJSONObject: json))
            } catch let error as RemoteError where error.status == 400 {
                // This model or service does not take the parameter: let it use its default.
                json["reasoning_effort"] = nil
                object = try await send(request, body: try JSONSerialization.data(withJSONObject: json))
            }
        } else {
            object = try await send(request, body: try JSONSerialization.data(withJSONObject: json))
        }
        guard let choices = object["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw RemoteError(message: String(localized: "В ответе «\(provider.name)» нет текста"))
        }
        return content
    }

    /// The least reasoning a model allows. Cleaning up a dictation needs little thought, and the
    /// default effort ("medium" on most of these) makes the user wait.
    static func quickEffort(for model: String) -> String? {
        let id = model.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if id.contains("luna") || id.hasPrefix("claude-haiku-5") { return "none" }
        if id.hasPrefix("gpt-oss") || id.hasPrefix("gpt-5") || id.hasPrefix("gpt-6") || id.hasPrefix("gemini-3") {
            return "low"
        }
        return nil
    }

    // MARK: - Models

    static func models(provider: Provider, apiKey: String) async throws -> [RemoteModel] {
        // OpenRouter leaves transcription models out unless asked for every kind.
        let isOpenRouter = provider.baseURL.contains("openrouter.ai")
        var request = try makeRequest(
            provider: provider, path: isOpenRouter ? "models?output_modalities=all" : "models", apiKey: apiKey)
        request.httpMethod = "GET"
        let object = try await send(request, body: nil)
        guard let list = object["data"] as? [[String: Any]] else {
            throw RemoteError(message: String(localized: "«\(provider.name)» не вернул список моделей"))
        }
        return list.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            return RemoteModel(
                id: id, outputs: (item["architecture"] as? [String: Any])?["output_modalities"] as? [String])
        }
    }

    // MARK: - Plumbing

    static func makeRequest(provider: Provider, path: String, apiKey: String) throws -> URLRequest {
        // The base address may carry parameters of its own, such as Azure's ?api-version=.
        var base = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var query = ""
        if let mark = base.firstIndex(of: "?") {
            query = String(base[base.index(after: mark)...])
            base = String(base[..<mark])
        }
        while base.hasSuffix("/") { base.removeLast() }
        base += "/" + path
        if !query.isEmpty { base += (path.contains("?") ? "&" : "?") + query }
        guard var address = URLComponents(string: base), let scheme = address.scheme,
            scheme == "https" || scheme == "http", !(address.host ?? "").isEmpty
        else {
            throw RemoteError(message: String(localized: "Неверный адрес провайдера «\(provider.name)»"))
        }
        let keyName = provider.keyName.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider.keyPlacement == .header || provider.keyPlacement == .query, keyName.isEmpty {
            throw RemoteError(message: String(localized: "У «\(provider.name)» не указано, как называется поле для ключа"))
        }
        if provider.keyPlacement == .query {
            address.queryItems = (address.queryItems ?? []) + [URLQueryItem(name: keyName, value: apiKey)]
            // URLComponents leaves "+" alone, and servers read it as a space.
            address.percentEncodedQuery = address.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = address.url else {
            throw RemoteError(message: String(localized: "Неверный адрес провайдера «\(provider.name)»"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        switch provider.keyPlacement {
        case .bearer: request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .header: request.setValue(apiKey, forHTTPHeaderField: keyName)
        case .query, .none: break
        }
        return request
    }

    private static func send(_ request: URLRequest, body: Data?) async throws -> [String: Any] {
        let (data, response): (Data, URLResponse)
        if let body {
            (data, response) = try await session.upload(for: request, from: body)
        } else {
            (data, response) = try await session.data(for: request)
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw RemoteError(message: String(localized: "Ошибка \(status): \(errorMessage(object: object, data: data))"),
                isTransient: status == 408 || status == 429 || status >= 500, status: status)
        }
        guard let object else { throw RemoteError(message: String(localized: "Сервер вернул не JSON")) }
        return object
    }

    /// Pulls the human-readable part out of the usual `{"error": {"message": ...}}` shapes.
    private static func errorMessage(object: [String: Any]?, data: Data) -> String {
        if let error = object?["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        if let message = object?["error"] as? String { return message }
        if let message = object?["message"] as? String { return message }
        let text = String(data: data.prefix(200), encoding: .utf8) ?? ""
        return text.isEmpty ? String(localized: "пустой ответ") : text
    }

    private static func multipart(
        boundary: String, fields: [(String, String)], fileName: String, fileType: String, file: Data
    ) -> Data {
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(
            Data(
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: \(fileType)\r\n\r\n"
                    .utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }
}

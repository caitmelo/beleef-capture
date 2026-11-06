import Foundation

enum UploadClient {
    struct Result {
        var id: String
    }

    static func upload(
        endpoint: URL,
        json: Data,
        usdz: Data,
        addressLine1: String,
        addressLine2: String,
        onProgress: @escaping (Double) -> Void
    ) async throws -> Result {
        let boundary = "BeleefBoundary\(UUID().uuidString)"
        var request = URLRequest(url: endpoint.appending(path: "api/scans"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let payload = body(
            boundary: boundary,
            json: json,
            usdz: usdz,
            addressLine1: addressLine1,
            addressLine2: addressLine2
        )
        let delegate = ProgressDelegate { fraction in
            DispatchQueue.main.async { onProgress(fraction) }
        }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        let (data, response) = try await session.upload(for: request, from: payload)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode >= 400 {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error ?? "Upload failed (\(http.statusCode))."
            throw UploadError(message: message)
        }
        let decoded = try JSONDecoder().decode(Created.self, from: data)
        return Result(id: decoded.id)
    }

    private struct Created: Decodable { var id: String }
    private struct ErrorBody: Decodable { var error: String }

    struct UploadError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    private final class ProgressDelegate: NSObject, URLSessionTaskDelegate {
        var onProgress: (Double) -> Void
        init(onProgress: @escaping (Double) -> Void) { self.onProgress = onProgress }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didSendBodyData bytesSent: Int64,
            totalBytesSent: Int64,
            totalBytesExpectedToSend: Int64
        ) {
            guard totalBytesExpectedToSend > 0 else { return }
            onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
        }
    }

    private static func body(boundary: String, json: Data, usdz: Data, addressLine1: String, addressLine2: String) -> Data {
        var data = Data()
        func field(_ name: String, _ value: String) {
            data.append(Data("--\(boundary)\r\n".utf8))
            data.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            data.append(Data(value.utf8))
            data.append(Data("\r\n".utf8))
        }
        field("addressLine1", addressLine1)
        field("addressLine2", addressLine2)
        data.append(Data("--\(boundary)\r\n".utf8))
        data.append(Data("Content-Disposition: form-data; name=\"capture\"; filename=\"structure.json\"\r\n".utf8))
        data.append(Data("Content-Type: application/json\r\n\r\n".utf8))
        data.append(json)
        data.append(Data("\r\n".utf8))
        data.append(Data("--\(boundary)\r\n".utf8))
        data.append(Data("Content-Disposition: form-data; name=\"usdz\"; filename=\"home.usdz\"\r\n".utf8))
        data.append(Data("Content-Type: model/vnd.usdz+zip\r\n\r\n".utf8))
        data.append(usdz)
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return data
    }
}

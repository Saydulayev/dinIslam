//
//  NetworkManager.swift
//  dinIslam
//
//  Created by Saydulayev on 20.10.25.
//

import Foundation
import Network
import Observation
import OSLog

// MARK: - Network Error Types
enum NetworkError: Error, LocalizedError {
    case invalidURL
    case noInternetConnection
    case serverError(Int)
    case clientError(Int)
    case timeout
    case decodingError(Error)
    case responseTooLarge(Int)
    case unknownError(Error)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .noInternetConnection:
            return "No internet connection"
        case .serverError(let code):
            return "Server error: \(code)"
        case .clientError(let code):
            return "Client error: \(code)"
        case .timeout:
            return "Request timeout"
        case .decodingError(let error):
            return "Decoding error: \(error.localizedDescription)"
        case .responseTooLarge(let size):
            return "Response is too large: \(size) bytes"
        case .unknownError(let error):
            return "Unknown error: \(error.localizedDescription)"
        }
    }
    
    var isRetryable: Bool {
        switch self {
        case .noInternetConnection, .timeout, .serverError:
            return true
        case .invalidURL, .clientError, .decodingError, .responseTooLarge, .unknownError:
            return false
        }
    }
}

// MARK: - Network Response with Metadata
struct NetworkResponse<T: Codable> {
    let data: T
    let etag: String?
    let lastModified: Date?
    let statusCode: Int
    let notModified: Bool
    
    init(data: T, etag: String?, lastModified: Date?, statusCode: Int) {
        self.data = data
        self.etag = etag
        self.lastModified = lastModified
        self.statusCode = statusCode
        self.notModified = statusCode == 304
    }
}

// MARK: - Network Configuration
struct NetworkConfiguration {
    let timeout: TimeInterval
    let maxRetries: Int
    let retryDelay: TimeInterval
    let maxRetryDelay: TimeInterval
    /// Больше этого ответ не разбирается: файлы вопросов сейчас около 300 КБ,
    /// а испорченный файл в десятки мегабайт подвешивал бы приложение при каждом запуске
    var maxResponseSize: Int = 5 * 1024 * 1024
    
    static let `default` = NetworkConfiguration(
        timeout: 30.0,
        maxRetries: 3,
        retryDelay: 1.0,
        maxRetryDelay: 10.0
    )
}

// MARK: - Network Manager
@Observable
class NetworkManager {
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let configuration: NetworkConfiguration
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let queue = DispatchQueue(label: "NetworkMonitor")
    
    var isConnected = true
    
    /// - Parameters:
    ///   - session: custom URLSession (used by tests to stub network responses).
    ///   - monitorsNetwork: pass `false` in tests to keep `isConnected` under test control.
    init(
        configuration: NetworkConfiguration = .default,
        session: URLSession? = nil,
        monitorsNetwork: Bool = true
    ) {
        self.configuration = configuration
        
        if let session {
            self.session = session
        } else {
            let sessionConfig = URLSessionConfiguration.default
            sessionConfig.timeoutIntervalForRequest = configuration.timeout
            sessionConfig.timeoutIntervalForResource = configuration.timeout * 2
            // Без URLCache: иначе система сама отвечает на If-None-Match и превращает 304 в 200,
            // и мы заново скачиваем и разбираем файл вместо использования своего кэша.
            sessionConfig.urlCache = nil
            self.session = URLSession(configuration: sessionConfig)
        }
        
        if monitorsNetwork {
            startNetworkMonitoring()
        }
    }
    
    deinit {
        monitor.cancel()
    }
    
    private func startNetworkMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isConnected = path.status == .satisfied
            }
        }
        monitor.start(queue: queue)
    }
    
    // MARK: - Request with ETag Support
    
    /// Ответ сервера без разбора: нужен, чтобы проверить подпись файла до декодирования.
    /// При 304 `data` пустые — вызывающий использует свой кэш
    func requestDataWithMetadata(
        url: String,
        cachedEtag: String? = nil,
        retryCount: Int = 0
    ) async throws -> NetworkResponse<Data> {
        guard isConnected else {
            throw NetworkError.noInternetConnection
        }
        
        guard let requestURL = URL(string: url) else {
            throw NetworkError.invalidURL
        }
        
        // Create request with conditional headers
        var request = URLRequest(url: requestURL)
        if let etag = cachedEtag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            AppLogger.network.info("Sending conditional request with ETag: \(etag)")
        }
        
        do {
            let (data, response) = try await session.data(for: request)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw NetworkError.unknownError(NSError(domain: "Invalid response", code: -1))
            }
            
            // Extract ETag and Last-Modified from response headers
            let newEtag = httpResponse.value(forHTTPHeaderField: "ETag")
            let lastModifiedString = httpResponse.value(forHTTPHeaderField: "Last-Modified")
            let lastModified = lastModifiedString.flatMap { RFC1123DateFormatter.date(from: $0) }
            
            switch httpResponse.statusCode {
            case 304:
                AppLogger.network.info("Content not modified (304)")
                return NetworkResponse(
                    data: Data(),
                    etag: newEtag ?? cachedEtag,
                    lastModified: lastModified,
                    statusCode: 304
                )
                
            case 200...299:
                guard data.count <= configuration.maxResponseSize else {
                    AppLogger.network.error("Response too large: \(data.count) bytes")
                    throw NetworkError.responseTooLarge(data.count)
                }
                AppLogger.network.info("Content updated (200), new ETag: \(newEtag ?? "none")")
                return NetworkResponse(
                    data: data,
                    etag: newEtag,
                    lastModified: lastModified,
                    statusCode: httpResponse.statusCode
                )
                
            case 400...499:
                throw NetworkError.clientError(httpResponse.statusCode)
                
            case 500...599:
                throw NetworkError.serverError(httpResponse.statusCode)
                
            default:
                throw NetworkError.unknownError(NSError(domain: "Unknown status code", code: httpResponse.statusCode))
            }
            
        } catch let error as NetworkError {
            if error.isRetryable && retryCount < configuration.maxRetries {
                return try await retryRequestDataWithMetadata(url: url, cachedEtag: cachedEtag, retryCount: retryCount + 1)
            }
            throw error
        } catch {
            let networkError = NetworkError.unknownError(error)
            if networkError.isRetryable && retryCount < configuration.maxRetries {
                return try await retryRequestDataWithMetadata(url: url, cachedEtag: cachedEtag, retryCount: retryCount + 1)
            }
            throw networkError
        }
    }
    
    /// То же с разбором JSON. При 304 — пустой массив (для типов-массивов) или `cachedData`
    func requestWithMetadata<T: Codable>(
        url: String,
        responseType: T.Type,
        cachedEtag: String? = nil,
        cachedData: T? = nil
    ) async throws -> NetworkResponse<T> {
        let raw = try await requestDataWithMetadata(url: url, cachedEtag: cachedEtag)
        
        if raw.notModified {
            if let decoded = try? JSONDecoder().decode(T.self, from: Data("[]".utf8)) {
                return NetworkResponse(data: decoded, etag: raw.etag, lastModified: raw.lastModified, statusCode: 304)
            } else if let cachedData {
                return NetworkResponse(data: cachedData, etag: raw.etag, lastModified: raw.lastModified, statusCode: 304)
            }
            throw NetworkError.unknownError(NSError(domain: "Cannot handle 304 response without cached data", code: 304))
        }
        
        do {
            let decoded = try JSONDecoder().decode(T.self, from: raw.data)
            return NetworkResponse(data: decoded, etag: raw.etag, lastModified: raw.lastModified, statusCode: raw.statusCode)
        } catch {
            throw NetworkError.decodingError(error)
        }
    }
    
    private func retryRequestDataWithMetadata(
        url: String,
        cachedEtag: String?,
        retryCount: Int
    ) async throws -> NetworkResponse<Data> {
        let delay = min(
            self.configuration.retryDelay * pow(2.0, Double(retryCount - 1)),
            self.configuration.maxRetryDelay
        )
        
        AppLogger.network.info("Retrying metadata request in \(delay) seconds (attempt \(retryCount + 1)/\(self.configuration.maxRetries))")
        
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        return try await requestDataWithMetadata(url: url, cachedEtag: cachedEtag, retryCount: retryCount)
    }
}

// MARK: - RFC 1123 Date Formatter
private enum RFC1123DateFormatter {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(abbreviation: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter
    }()
    
    static func date(from string: String) -> Date? {
        return formatter.date(from: string)
    }
}

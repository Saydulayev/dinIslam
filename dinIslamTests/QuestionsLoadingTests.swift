//
//  QuestionsLoadingTests.swift
//  dinIslamTests
//
//  Загрузка вопросов: кэш → GitHub → встроенные. Сеть подменяется через URLProtocol,
//  кэш пишется во временную папку — реальный кэш приложения не трогается.
//  Тесты помечены @MainActor: в приложении типы по умолчанию привязаны к главному
//  потоку (SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor).
//

import CryptoKit
import XCTest
@testable import dinIslam

final class QuestionsLoadingTests: XCTestCase {

    private var cacheDirectory: URL!

    override func setUp() {
        super.setUp()
        cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuestionsLoadingTests-\(UUID().uuidString)")
        StubURLProtocol.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cacheDirectory)
        StubURLProtocol.reset()
        cacheDirectory = nil
        super.tearDown()
    }

    // MARK: - GitHub

    @MainActor
    func testNoCache_loadsFromGitHub_andSavesToCache() async {
        StubURLProtocol.respond(status: 200, etag: "\"v1\"", body: Self.remoteJSON(ids: ["q1", "q2"]))
        let (service, cache) = makeService()

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(questions.map(\.id), ["q1", "q2"])
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(StubURLProtocol.requests.first?.url?.lastPathComponent, "questions.json")
        let cached = cache.getCachedDataWithMetadata([Question].self, for: EnhancedRemoteQuestionsService.cacheKey(for: .russian))
        XCTAssertEqual(cached?.data.map(\.id), ["q1", "q2"])
        XCTAssertEqual(cached?.etag, "\"v1\"")
    }

    @MainActor
    func testEnglish_requestsEnglishFile() async {
        StubURLProtocol.respond(status: 200, etag: nil, body: Self.remoteJSON(ids: ["e1"]))
        let (service, _) = makeService()

        let questions = await service.fetchQuestions(for: .english, manageLoadingState: false)

        XCTAssertEqual(questions.map(\.id), ["e1"])
        XCTAssertEqual(StubURLProtocol.requests.first?.url?.lastPathComponent, "questions_en.json")
    }

    // MARK: - Кэш

    @MainActor
    func testFreshCache_isUsedWithoutNetworkRequest() async {
        let (service, cache) = makeService()
        cache.cacheData(Self.questions(ids: ["c1", "c2"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(questions.map(\.id), ["c1", "c2"])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "Свежий кэш не должен вызывать запрос в сеть")
    }

    @MainActor
    func testExpiredCache_304_returnsCachedQuestions_andSendsETag() async {
        StubURLProtocol.respond(status: 304, etag: "\"v1\"", body: Data())
        let (service, cache) = makeService(ttl: -1) // кэш сразу считается устаревшим
        cache.cacheData(Self.questions(ids: ["c1", "c2"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)
        _ = try? await service.pendingRefresh(for: .russian)?.value

        XCTAssertEqual(questions.map(\.id), ["c1", "c2"])
        XCTAssertEqual(StubURLProtocol.requests.first?.value(forHTTPHeaderField: "If-None-Match"), "\"v1\"")
    }

    /// Просроченный кэш отдаётся сразу, без ожидания сети; новые вопросы — со следующей загрузки.
    @MainActor
    func testExpiredCache_isReturnedImmediately_andRefreshedInBackground() async throws {
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.remoteJSON(ids: ["n1", "n2", "n3"]))
        let (service, cache) = makeService(ttl: -1)
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let first = await service.fetchQuestions(for: .russian, manageLoadingState: false)
        XCTAssertEqual(first.map(\.id), ["c1"])

        let refresh = try XCTUnwrap(service.pendingRefresh(for: .russian), "Просроченный кэш должен обновляться в фоне")
        _ = try await refresh.value

        let second = await service.fetchQuestions(for: .russian, manageLoadingState: false)
        _ = try? await service.pendingRefresh(for: .russian)?.value
        XCTAssertEqual(second.map(\.id), ["n1", "n2", "n3"])
        let cached = cache.getCachedDataWithMetadata([Question].self, for: EnhancedRemoteQuestionsService.cacheKey(for: .russian))
        XCTAssertEqual(cached?.data.map(\.id), ["n1", "n2", "n3"])
        XCTAssertEqual(cached?.etag, "\"v2\"")
    }

    @MainActor
    func testNetworkError_usesExpiredCache() async {
        StubURLProtocol.fail(with: URLError(.notConnectedToInternet))
        let (service, cache) = makeService(ttl: -1)
        cache.cacheData(Self.questions(ids: ["c1", "c2"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)
        _ = try? await service.pendingRefresh(for: .russian)?.value

        XCTAssertEqual(questions.map(\.id), ["c1", "c2"])
    }

    /// Без сети используется кэш, а не встроенные вопросы, и запросов в сеть нет.
    @MainActor
    func testNoConnection_repositoryUsesCacheInsteadOfBundled() async throws {
        let (service, cache, network) = makeServiceWithNetwork(ttl: -1)
        network.isConnected = false
        cache.cacheData(Self.questions(ids: ["c1", "c2"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")
        let repository = EnhancedQuestionsRepository(remoteService: service)

        let questions = try await repository.loadQuestions(language: "ru")
        _ = try? await service.pendingRefresh(for: .russian)?.value

        XCTAssertEqual(questions.map(\.id), ["c1", "c2"])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    /// Повторная загрузка того же языка берёт вопросы из памяти, файл кэша не читается.
    @MainActor
    func testRepeatedFetch_usesMemoryCache() async {
        let (service, cache) = makeService()
        let key = EnhancedRemoteQuestionsService.cacheKey(for: .russian)
        cache.cacheData(Self.questions(ids: ["c1"]), for: key, etag: "\"v1\"")

        let first = await service.fetchQuestions(for: .russian, manageLoadingState: false)
        cache.cacheData(Self.questions(ids: ["other"]), for: key, etag: "\"v9\"")
        let second = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(first.map(\.id), ["c1"])
        XCTAssertEqual(second.map(\.id), ["c1"])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    /// Одновременные загрузки без кэша (предзагрузка и старт викторины) ждут один запрос.
    @MainActor
    func testConcurrentFetches_withoutCache_sendSingleRequest() async {
        StubURLProtocol.respond(status: 200, etag: "\"v1\"", body: Self.remoteJSON(ids: ["q1"]))
        let (service, _) = makeService()

        async let first = service.fetchQuestions(for: .russian, manageLoadingState: false)
        async let second = service.fetchQuestions(for: .russian, manageLoadingState: false)
        let results = await [first, second]

        XCTAssertEqual(results.map { $0.map(\.id) }, [["q1"], ["q1"]])
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
    }

    /// Предзагрузка сверяет банк с GitHub один раз за запуск, даже при свежем кэше.
    @MainActor
    func testPreload_revalidatesOncePerLaunch() async throws {
        StubURLProtocol.respond(status: 304, etag: "\"v1\"", body: Data())
        let (service, cache) = makeService()
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        await service.preloadQuestions(for: .russian)
        _ = try await XCTUnwrap(service.pendingRefresh(for: .russian)).value
        await service.preloadQuestions(for: .russian)

        XCTAssertNil(service.pendingRefresh(for: .russian))
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
    }

    /// Ручное обновление сразу меняет вопросы, которые получит викторина.
    @MainActor
    func testForceSync_updatesMemoryCache() async {
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.remoteJSON(ids: ["n1"]))
        let (service, cache) = makeService()
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")
        _ = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        let synced = await service.forceSync(for: .russian)
        let next = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(synced.map(\.id), ["n1"])
        XCTAssertEqual(next.map(\.id), ["n1"])
    }

    // MARK: - Ошибки в данных

    /// Один неправильный вопрос пропускается, остальные загружаются.
    @MainActor
    func testOneInvalidQuestion_isSkipped_restAreLoaded() async {
        var items = Self.remoteItems(ids: ["n1", "n2"])
        items.append(["id": "bad", "q": "Вопрос с одним ответом", "a": ["Единственный"], "c": 0])
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.json(items))
        let (service, cache) = makeService()
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), ["n1", "n2"])
        let cached = cache.getCachedDataWithMetadata([Question].self, for: EnhancedRemoteQuestionsService.cacheKey(for: .russian))
        XCTAssertEqual(cached?.data.map(\.id), ["n1", "n2"])
        XCTAssertEqual(cached?.etag, "\"v2\"")
    }

    /// Вопрос, который вообще не читается (нет ответов), тоже не ломает весь файл.
    @MainActor
    func testUndecodableQuestion_isSkipped_restAreLoaded() async {
        var items = Self.remoteItems(ids: ["n1"])
        items.append(["id": "broken", "q": "Нет ответов"])
        items += Self.remoteItems(ids: ["n2"])
        StubURLProtocol.respond(status: 200, etag: nil, body: Self.json(items))
        let (service, _) = makeService()

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(questions.map(\.id), ["n1", "n2"])
    }

    /// Повторяющийся id: остаётся первый вопрос, файл не отбрасывается.
    @MainActor
    func testDuplicateId_keepsFirst() async {
        let items = Self.remoteItems(ids: ["n1", "n2", "n1"])
        StubURLProtocol.respond(status: 200, etag: nil, body: Self.json(items))
        let (service, _) = makeService()

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(questions.map(\.id), ["n1", "n2"])
    }

    /// Если в файле нет ни одного правильного вопроса — остаётся старый кэш.
    @MainActor
    func testNoValidQuestions_keepsOldCache() async {
        let items: [[String: Any]] = [["id": "bad", "q": "", "a": ["A", "B"], "c": 0]]
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.json(items))
        let (service, cache) = makeService()
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), ["c1"])
        XCTAssertEqual(cache.getCachedDataWithMetadata([Question].self, for: EnhancedRemoteQuestionsService.cacheKey(for: .russian))?.etag, "\"v1\"")
    }

    /// Первый запуск на медленной сети: не дольше предела — встроенные вопросы, а загрузка продолжается и попадает в кэш
    @MainActor
    func testNoCache_slowNetwork_returnsBundledThenCachesRemote() async throws {
        StubURLProtocol.respond(status: 200, etag: "\"v1\"", body: Self.remoteJSON(ids: ["slow1"]), delay: 1)
        let (service, cache) = makeService(firstLoadTimeout: .milliseconds(100))

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertEqual(questions.map(\.id), try QuestionsFile.loadBundled(for: .russian).map(\.id))
        let refreshed = try await XCTUnwrap(service.pendingRefresh(for: .russian)).value
        XCTAssertEqual(refreshed.map(\.id), ["slow1"])
        XCTAssertEqual(cache.getCachedDataWithMetadata([Question].self, for: EnhancedRemoteQuestionsService.cacheKey(for: .russian))?.data.map(\.id), ["slow1"])
    }

    // MARK: - Защита от испорченного или подменённого файла

    /// Файл без большей части известных вопросов (обрезан при выгрузке или подменён) не принимается
    @MainActor
    func testUpdateWithoutMostKnownQuestions_isRejected_keepsOldCache() async {
        let known = (1...10).map { "q\($0)" }
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.remoteJSON(ids: ["q1", "q2", "q3"]))
        let (service, cache) = makeService(referenceIds: Set(known))
        cache.cacheData(Self.questions(ids: known), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), known)
        XCTAssertEqual(cache.getCachedDataWithMetadata([Question].self, for: EnhancedRemoteQuestionsService.cacheKey(for: .russian))?.etag, "\"v1\"")
    }

    /// Новые вопросы добавляются, а один удалённый из десяти не мешает обновлению
    @MainActor
    func testUpdateKeepingKnownQuestions_isAccepted() async {
        let known = (1...10).map { "q\($0)" }
        let remote = Array(known.dropFirst()) + ["q11", "q12"]
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.remoteJSON(ids: remote))
        let (service, _) = makeService(referenceIds: Set(known))

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), remote)
    }

    @MainActor
    func testRetainsKnownQuestions_threshold() {
        let reference = Set((1...10).map { "q\($0)" })
        XCTAssertTrue(EnhancedRemoteQuestionsService.retainsKnownQuestions((1...9).map { "q\($0)" }, reference: reference))
        XCTAssertFalse(EnhancedRemoteQuestionsService.retainsKnownQuestions((1...8).map { "q\($0)" }, reference: reference))
        XCTAssertTrue(EnhancedRemoteQuestionsService.retainsKnownQuestions(["x"], reference: []))
    }

    /// Ответ больше предела не разбирается, кэш остаётся
    @MainActor
    func testOversizedResponse_isRejected_keepsOldCache() async {
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.remoteJSON(ids: (1...50).map { "n\($0)" }))
        let (service, cache) = makeService(maxResponseSize: 1024)
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), ["c1"])
    }

    /// С ключом файл с верной подписью принимается
    @MainActor
    func testSignedFile_withValidSignature_isAccepted() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let body = Self.remoteJSON(ids: ["s1", "s2"])
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: body)
        let signature = try key.signature(for: body).base64EncodedString() + "\n"
        StubURLProtocol.respond(path: "questions.json.sig", status: 200, body: Data(signature.utf8))
        let (service, _) = makeService(signaturePolicy: .required(key.publicKey))

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), ["s1", "s2"])
        XCTAssertEqual(StubURLProtocol.requests.last?.url?.lastPathComponent, "questions.json.sig")
    }

    /// Подпись другим ключом, изменённый файл или нет подписи — файл не принимается, кэш остаётся
    @MainActor
    func testSignedFile_withInvalidOrMissingSignature_isRejected() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let body = Self.remoteJSON(ids: ["s1", "s2"])
        let otherKeySignature = try Curve25519.Signing.PrivateKey().signature(for: body).base64EncodedString()
        let tamperedSignature = try key.signature(for: Self.remoteJSON(ids: ["s1"])).base64EncodedString()
        let cases: [(String, Int, Data)] = [
            ("other key", 200, Data(otherKeySignature.utf8)),
            ("tampered file", 200, Data(tamperedSignature.utf8)),
            ("not base64", 200, Data("not a signature".utf8)),
            ("missing", 404, Data("404: Not Found".utf8))
        ]

        for (name, status, signature) in cases {
            StubURLProtocol.reset()
            StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: body)
            StubURLProtocol.respond(path: "questions.json.sig", status: status, body: signature)
            let (service, cache) = makeService(signaturePolicy: .required(key.publicKey))
            cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

            let questions = await service.forceSync(for: .russian)

            XCTAssertEqual(questions.map(\.id), ["c1"], name)
        }
    }

    /// Ключ задан с ошибкой — не принимается ни один файл (а не «проверка выключена»)
    @MainActor
    func testSignaturePolicy_invalidKey_rejectsEverything() async {
        StubURLProtocol.respond(status: 200, etag: "\"v2\"", body: Self.remoteJSON(ids: ["s1"]))
        let (service, cache) = makeService(signaturePolicy: .required(nil))
        cache.cacheData(Self.questions(ids: ["c1"]), for: EnhancedRemoteQuestionsService.cacheKey(for: .russian), etag: "\"v1\"")

        let questions = await service.forceSync(for: .russian)

        XCTAssertEqual(questions.map(\.id), ["c1"])
    }

    /// Ключ в приложении (если задан) читается: опечатка в ключе выключила бы обновления вопросов
    @MainActor
    func testConfiguredPublicKey_isValid() {
        guard let base64 = QuestionsSignaturePolicy.publicKeyBase64 else { return }
        XCTAssertNotNil(QuestionsSignaturePolicy.publicKey(base64: base64))
    }

    /// Встроенные банки проходят сверку сами с собой и друг с другом (id в языках одинаковые)
    @MainActor
    func testBundledBanks_passRetainedQuestionsCheck() throws {
        let russian = try QuestionsFile.loadBundled(for: .russian).map(\.id)
        let english = try QuestionsFile.loadBundled(for: .english).map(\.id)
        XCTAssertTrue(EnhancedRemoteQuestionsService.retainsKnownQuestions(russian, reference: Set(english)))
        XCTAssertTrue(EnhancedRemoteQuestionsService.retainsKnownQuestions(english, reference: Set(russian)))
    }

    // MARK: - Встроенные вопросы

    /// Нет сети и нет кэша → загружаются вопросы, встроенные в приложение.
    @MainActor
    func testNoNetwork_noCache_fallsBackToBundledQuestions() async throws {
        StubURLProtocol.fail(with: URLError(.notConnectedToInternet))
        let (service, _) = makeService()

        let questions = await service.fetchQuestions(for: .russian, manageLoadingState: false)

        XCTAssertFalse(questions.isEmpty, "Встроенные вопросы должны загружаться без сети")
        XCTAssertEqual(questions.map(\.id), try QuestionsFile.loadBundled(for: .russian).map(\.id))
    }

    /// Все встроенные вопросы правильные: ни один не отбрасывается при загрузке.
    @MainActor
    func testBundledQuestions_allAreValid() throws {
        for language in [AppLanguage.russian, .english] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: QuestionsFile.name(for: language), withExtension: "json"))
            let raw = try JSONDecoder().decode([RemoteQuestion].self, from: Data(contentsOf: url))
            let loaded = try QuestionsFile.loadBundled(for: language)
            XCTAssertEqual(loaded.count, raw.count, "В \(language.rawValue) есть неправильные вопросы")
        }
    }

    @MainActor
    func testBundledQuestionFiles_existAndAreNotEmpty() throws {
        for name in ["questions", "questions_en"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json"), "\(name).json нет в приложении")
            let items = try JSONDecoder().decode([RemoteQuestion].self, from: Data(contentsOf: url))
            XCTAssertFalse(items.isEmpty, "\(name).json пустой")
        }
    }

    // MARK: - Старая система

    @MainActor
    func testRemoveLegacyCache_deletesOldUserDefaultsKeys() throws {
        let suiteName = "QuestionsLoadingTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data("[]".utf8), forKey: "cached_questions_ru")
        defaults.set(Data("[]".utf8), forKey: "cached_questions_en")
        defaults.set(Date(), forKey: "last_questions_update")
        defaults.set("keep", forKey: "other_key")

        EnhancedRemoteQuestionsService.removeLegacyCache(from: defaults)

        XCTAssertNil(defaults.object(forKey: "cached_questions_ru"))
        XCTAssertNil(defaults.object(forKey: "cached_questions_en"))
        XCTAssertNil(defaults.object(forKey: "last_questions_update"))
        XCTAssertEqual(defaults.string(forKey: "other_key"), "keep")
    }

    // MARK: - Тексты ошибок

    /// У каждой ошибки загрузки есть перевод: на экран не должен попадать ключ вида "error.emptyData".
    @MainActor
    func testQuestionsErrors_haveTranslations() {
        let errors: [EnhancedQuestionsError] = [.fileNotFound, .emptyData, .decodingError, .networkUnavailable, .cacheError, .timeout]
        for error in errors {
            let description = error.errorDescription ?? ""
            let suggestion = error.recoverySuggestion ?? ""
            XCTAssertFalse(description.isEmpty || description.hasPrefix("error."), "Нет перевода для \(error): \(description)")
            XCTAssertFalse(suggestion.isEmpty || suggestion.hasPrefix("error."), "Нет перевода подсказки для \(error): \(suggestion)")
        }
    }

    // MARK: - Helpers

    private func makeService(
        ttl: TimeInterval = 6 * 60 * 60,
        maxResponseSize: Int = 5 * 1024 * 1024,
        signaturePolicy: QuestionsSignaturePolicy = .disabled,
        referenceIds: Set<String> = [],
        firstLoadTimeout: Duration = .seconds(5)
    ) -> (EnhancedRemoteQuestionsService, CacheManager) {
        let (service, cache, _) = makeServiceWithNetwork(
            ttl: ttl,
            maxResponseSize: maxResponseSize,
            signaturePolicy: signaturePolicy,
            referenceIds: referenceIds,
            firstLoadTimeout: firstLoadTimeout
        )
        return (service, cache)
    }

    /// По умолчанию без подписи и без сверки со встроенным банком: в тестах банки из нескольких вопросов
    private func makeServiceWithNetwork(
        ttl: TimeInterval,
        maxResponseSize: Int = 5 * 1024 * 1024,
        signaturePolicy: QuestionsSignaturePolicy = .disabled,
        referenceIds: Set<String> = [],
        firstLoadTimeout: Duration = .seconds(5)
    ) -> (EnhancedRemoteQuestionsService, CacheManager, NetworkManager) {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [StubURLProtocol.self]
        sessionConfig.urlCache = nil
        let network = NetworkManager(
            configuration: NetworkConfiguration(
                timeout: 5,
                maxRetries: 0,
                retryDelay: 0,
                maxRetryDelay: 0,
                maxResponseSize: maxResponseSize
            ),
            session: URLSession(configuration: sessionConfig),
            monitorsNetwork: false
        )
        let cacheConfig = CacheConfiguration(ttl: ttl, maxCacheSize: 10 * 1024 * 1024, compressionEnabled: false)
        let cache = CacheManager(configuration: cacheConfig, cacheDirectory: cacheDirectory)
        let service = EnhancedRemoteQuestionsService(
            networkManager: network,
            cacheManager: cache,
            configuration: cacheConfig,
            signaturePolicy: signaturePolicy,
            referenceQuestionIds: { _ in referenceIds },
            firstLoadTimeout: firstLoadTimeout
        )
        return (service, cache, network)
    }

    private static func remoteItems(ids: [String]) -> [[String: Any]] {
        ids.map { ["id": $0, "q": "Вопрос \($0)", "a": ["Ответ 1", "Ответ 2", "Ответ 3"], "c": 1] }
    }

    private static func remoteJSON(ids: [String]) -> Data {
        json(remoteItems(ids: ids))
    }

    private static func json(_ items: [[String: Any]]) -> Data {
        // swiftlint:disable:next force_try
        try! JSONSerialization.data(withJSONObject: items)
    }

    private static func questions(ids: [String]) -> [Question] {
        ids.map {
            Question(
                id: $0,
                text: "Кэш \($0)",
                answers: [Answer(id: "a1", text: "Да"), Answer(id: "a2", text: "Нет")],
                correctIndex: 0,
                category: "test",
                difficulty: .easy
            )
        }
    }
}

// MARK: - Stub URLProtocol

private final class StubURLProtocol: URLProtocol {
    private enum Stub {
        case response(status: Int, etag: String?, body: Data, delay: TimeInterval = 0)
        case failure(Error)
    }

    private static let lock = NSLock()
    private static var stub: Stub?
    /// Ответы для отдельных файлов (по последнему компоненту пути), например questions.json.sig
    private static var pathStubs: [String: Stub] = [:]
    private static var _requests: [URLRequest] = []

    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return _requests
    }

    static func respond(status: Int, etag: String?, body: Data, delay: TimeInterval = 0) {
        lock.lock(); defer { lock.unlock() }
        stub = .response(status: status, etag: etag, body: body, delay: delay)
    }

    static func respond(path: String, status: Int, body: Data) {
        lock.lock(); defer { lock.unlock() }
        pathStubs[path] = .response(status: status, etag: nil, body: body)
    }

    static func fail(with error: Error) {
        lock.lock(); defer { lock.unlock() }
        stub = .failure(error)
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        stub = nil
        pathStubs = [:]
        _requests = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self._requests.append(request)
        let current = request.url.flatMap { Self.pathStubs[$0.lastPathComponent] } ?? Self.stub
        Self.lock.unlock()

        switch current {
        case .response(let status, let etag, let body, let delay):
            var headers = ["Content-Type": "application/json"]
            if let etag { headers["ETag"] = etag }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            let send = { [self] in
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body)
                client?.urlProtocolDidFinishLoading(self)
            }
            if delay > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: send)
            } else {
                send()
            }
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }

    override func stopLoading() {}
}

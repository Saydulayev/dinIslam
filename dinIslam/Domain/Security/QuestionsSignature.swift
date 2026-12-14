//
//  QuestionsSignature.swift
//  dinIslam
//
//  Подпись файлов вопросов (Ed25519). Банк скачивается с GitHub: без подписи любой,
//  кто получит доступ к репозиторию вопросов, мог бы подменить тексты и правильные ответы
//  у всех пользователей. С подписью приложение принимает только файлы, подписанные
//  закрытым ключом автора; неподписанный или изменённый файл отбрасывается, остаются кэш
//  и встроенные вопросы.
//
//  Как включить — scripts/sign_questions.sh: `keygen` создаёт ключи и печатает открытый ключ
//  для `publicKeyBase64`, `sign` создаёт questions.json.sig и questions_en.json.sig рядом с файлами
//  в репозитории dinIslam-questions. Закрытый ключ хранится только у автора, не на GitHub.
//  Порядок: сначала загрузить .sig в репозиторий вопросов, затем выпускать версию приложения с ключом.
//  Кэш, скачанный без проверки подписи, с ключом не используется (EnhancedRemoteQuestionsService.cacheKey).
//

import CryptoKit
import Foundation

nonisolated enum QuestionsSignaturePolicy {
    /// Подпись не проверяется (ключ ещё не задан)
    case disabled
    /// Файл принимается только с верной подписью. nil — ключ задан с ошибкой: не принимается ни один файл
    case required(Curve25519.Signing.PublicKey?)

    /// Открытый ключ Ed25519: 32 байта в base64 (печатает `scripts/sign_questions.sh keygen`).
    /// nil — проверка подписи выключена
    static let publicKeyBase64: String? = nil

    static var `default`: QuestionsSignaturePolicy {
        guard let publicKeyBase64 else { return .disabled }
        return .required(publicKey(base64: publicKeyBase64))
    }

    static func publicKey(base64: String) -> Curve25519.Signing.PublicKey? {
        guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
    }

    /// Адрес подписи: рядом с файлом, с расширением .sig
    static func signatureURL(for fileURL: String) -> String {
        fileURL + ".sig"
    }

    /// Подпись — 64 байта Ed25519 в base64 (текстовый файл, перевод строки в конце допускается)
    static func isValid(signature: Data, for data: Data, publicKey: Curve25519.Signing.PublicKey) -> Bool {
        let text = String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: text), raw.count == 64 else { return false }
        return publicKey.isValidSignature(raw, for: data)
    }
}

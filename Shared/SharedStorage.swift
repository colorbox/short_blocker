import Foundation

/// App Group 上の共有ファイル（仕様書 5）。
///
///     AppGroup/
///       configuration.json      ユーザーの設定
///       applied-state.json      Safari への適用結果
///       extension-contact.json  Web Extension からの最終通信
///       rules/active.json           Content Blocker が Safari に渡す候補ルール
///       rules/last-known-good.json  最後に適用が成功したルール
struct SharedStorage: Sendable {
    enum StorageError: LocalizedError {
        case appGroupUnavailable(String)
        case lockFailed

        var errorDescription: String? {
            switch self {
            case .appGroupUnavailable(let identifier):
                return String(localized: "App Group（\(identifier)）を利用できません。署名と Capability の設定を確認してください。")
            case .lockFailed:
                return String(localized: "ほかの処理が設定を書き込み中のため、変更できませんでした。少し待ってからもう一度お試しください。")
            }
        }
    }

    let baseURL: URL

    static var appGroupIdentifier: String {
        Bundle.main.object(forInfoDictionaryKey: "SBAppGroupIdentifier") as? String ?? ""
    }

    static var contentBlockerIdentifier: String {
        Bundle.main.object(forInfoDictionaryKey: "SBContentBlockerIdentifier") as? String ?? ""
    }

    static func appGroup() throws -> SharedStorage {
        let identifier = appGroupIdentifier
        guard !identifier.isEmpty,
              let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
        else { throw StorageError.appGroupUnavailable(identifier) }
        return SharedStorage(baseURL: url)
    }

    var configurationURL: URL { baseURL.appendingPathComponent("configuration.json") }
    /// 初期化のたびに別名で退避し、前回の退避を上書きしない。
    func corruptedConfigurationURL(at date: Date) -> URL {
        let stamp = Int(date.timeIntervalSince1970)
        return baseURL.appendingPathComponent("configuration.corrupt-\(stamp).json")
    }
    var appliedStateURL: URL { baseURL.appendingPathComponent("applied-state.json") }
    var extensionContactURL: URL { baseURL.appendingPathComponent("extension-contact.json") }
    var rulesDirectoryURL: URL { baseURL.appendingPathComponent("rules", isDirectory: true) }
    var activeRulesURL: URL { rulesDirectoryURL.appendingPathComponent("active.json") }
    var lastKnownGoodURL: URL { rulesDirectoryURL.appendingPathComponent("last-known-good.json") }
    private var lockURL: URL { baseURL.appendingPathComponent(".lock") }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// ファイルがなければ nil。
    func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? read(url) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    /// 一時ファイルに書いてから置換する。読み込み側が書きかけのファイルを見ることはない。
    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try write(Self.encoder.encode(value), to: url)
    }

    /// Content Blocker が Safari に渡すファイルを選ぶ。
    /// 候補ルール → 直近の正常なルール → 同梱の既定ルール、の順で最初に構造が正しいものを返す。
    func firstValidRulesURL(fallback: URL) -> URL {
        for candidate in [activeRulesURL, lastKnownGoodURL] {
            if let data = try? read(candidate), (try? RuleCompiler.validateStructure(data)) != nil {
                return candidate
            }
        }
        return fallback
    }

    /// アプリと拡張機能の間で書き込みを直列化するためのプロセス間ロック。
    func withLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw StorageError.lockFailed }
        defer { close(descriptor) }
        // 呼び出し元（画面のスレッドを含む）を無期限に待たせない。短い間隔で 2 秒まで再試行する。
        var acquired = false
        for _ in 0..<100 {
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
                acquired = true
                break
            }
            guard errno == EWOULDBLOCK || errno == EINTR else { break }
            usleep(20_000)
        }
        guard acquired else { throw StorageError.lockFailed }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }
}

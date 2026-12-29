import Foundation

/// 編集画面で入力中のルール。保存時に検証・正規化して BlockingRule にする。
struct RuleDraft: Identifiable, Equatable {
    let id = UUID()
    /// 既存ルールの編集なら、その元のルール。
    var original: BlockingRule?
    var name = ""
    var host = ""
    var path = ""
    var includeSubdomains = true
    var match: PathMatch = .subtree
    var caseInsensitivePath = false
    var isEnabled = true

    init() {}

    init(editing rule: BlockingRule) {
        original = rule
        name = rule.name
        host = rule.host
        path = rule.path
        includeSubdomains = rule.includeSubdomains
        match = rule.match
        caseInsensitivePath = rule.caseInsensitivePath
        isEnabled = rule.isEnabled
    }

    var isEditing: Bool { original != nil }

    /// 入力内容を検証し、正規化済みのルールを返す。
    func build(now: Date = Date()) -> Result<BlockingRule, RuleValidationError> {
        var rule = original ?? BlockingRule(host: "", path: "", createdAt: now)
        rule.name = name
        rule.host = host
        rule.path = path
        rule.includeSubdomains = includeSubdomains
        rule.match = match
        rule.caseInsensitivePath = caseInsensitivePath
        rule.isEnabled = isEnabled
        rule.updatedAt = now
        do {
            return .success(try RuleValidator.normalized(rule))
        } catch let error as RuleValidationError {
            return .failure(error)
        } catch {
            return .failure(RuleValidationError(issues: [.init(field: .general, message: error.localizedDescription)]))
        }
    }

    /// 入力済みの項目についてだけエラーを返す（未入力の項目を開いた直後から赤くしない）。
    func message(for field: RuleField) -> String? {
        let isEmpty: Bool
        switch field {
        case .host: isEmpty = host.trimmingCharacters(in: .whitespaces).isEmpty
        case .path: isEmpty = path.trimmingCharacters(in: .whitespaces).isEmpty
        default: isEmpty = false
        }
        guard !isEmpty, case .failure(let error) = build() else { return nil }
        return error.issues.first { $0.field == field }?.message
    }

    /// URL から取り出したパスの、ブロック範囲の候補。広い範囲を先に並べる。
    /// `/shorts/abc123` → `["/shorts", "/shorts/abc123"]`。個別のページだけを登録してしまうのを防ぐ。
    static func pathCandidates(for path: String) -> [String] {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !segments.isEmpty else { return [path] }
        var candidates = (1...segments.count).map { "/" + segments.prefix($0).joined(separator: "/") }
        // 末尾スラッシュなどで元のパスが候補と一致しない場合も、選べるようにしておく。
        if !candidates.contains(path) { candidates.append(path) }
        return candidates
    }
}

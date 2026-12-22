// BgmURLRewrite
// Localized errors for URL rewrite validation and persistence.

import Foundation

public enum URLRewriteStoreError: LocalizedError, Equatable, Sendable {
    case emptyName
    case duplicateName(String)
    case emptyPattern
    case invalidPattern(String)
    case invalidVersion
    case builtInRuleNotDeletable
    case builtInRuleFieldLocked
    case ruleNotFound
    case persistenceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "名称不能为空"
        case .duplicateName(let name):
            return "已存在名为“\(name)”的规则"
        case .emptyPattern:
            return "原始 URL 不能为空"
        case .invalidPattern(let detail):
            return "原始 URL 不是有效的正则表达式：\(detail)"
        case .invalidVersion:
            return "版本必须为纯数字"
        case .builtInRuleNotDeletable:
            return "内置规则不能删除"
        case .builtInRuleFieldLocked:
            return "内置规则只能修改替换 URL"
        case .ruleNotFound:
            return "规则不存在"
        case .persistenceFailed(let detail):
            return "保存规则失败：\(detail)"
        }
    }
}

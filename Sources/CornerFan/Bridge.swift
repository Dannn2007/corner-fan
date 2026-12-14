import Foundation

/// 原生 → JS 的消息编码。禁止手工拼字符串：路径里可能有引号/反斜杠/中文。
enum Bridge {
    static func jsStringLiteral(_ s: String) -> String {
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if ch.value < 0x20 {
                    out += String(format: "\\u%04x", ch.value)
                } else {
                    out.unicodeScalars.append(ch)
                }
            }
        }
        return out + "\""
    }

    static func number(_ v: CGFloat) -> String {
        String(format: "%.4f", Double(v))
    }

    /// 拖拽移动：只更新高亮
    static func dragMessage(x: CGFloat, y: CGFloat) -> String {
        "cornerFanNativeDrag && cornerFanNativeDrag(\(number(x)), \(number(y)))"
    }

    /// 拖拽结束（松手 / 拖出面板 / 被取消）：必须让页面清掉高亮，
    /// 否则那个"放大 + 蓝圈 + 光晕"的 .dragover 会永远亮着（用户报过）。
    static func clearDragMessage() -> String {
        "cornerFanNativeDragEnd && cornerFanNativeDragEnd()"
    }

    /// 落下：把真实路径交给页面
    static func dropMessage(x: CGFloat, y: CGFloat, path: String, isDir: Bool) -> String {
        "cornerFanNativeDrop && cornerFanNativeDrop({x: \(number(x)), y: \(number(y)), path: \(jsStringLiteral(path)), isDir: \(isDir)})"
    }

    /// 落下的是网址（从浏览器拖链接进来）。name 是链接文字，浏览器没给就传 null。
    static func dropURLMessage(x: CGFloat, y: CGFloat, url: String, name: String?) -> String {
        let n = name.map(jsStringLiteral) ?? "null"
        return "cornerFanNativeDrop && cornerFanNativeDrop({x: \(number(x)), y: \(number(y)), url: \(jsStringLiteral(url)), name: \(n)})"
    }

    /// 哪些「保持登录」网址正在常驻（页面据此画"运行中"小点）
    static func liveURLsMessage(_ urls: [String]) -> String {
        let arr = urls.map(jsStringLiteral).joined(separator: ",")
        return "setLiveURLs && setLiveURLs([\(arr)])"
    }
}

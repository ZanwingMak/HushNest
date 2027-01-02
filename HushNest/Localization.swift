import Foundation
#if os(iOS)
import UIKit
#endif

/// 本地化动态文案；SwiftUI 字面量继续使用同一 Localizable 资源。
func L(_ key: String) -> String {
    let text = NSLocalizedString(key, comment: "")
    guard text.contains("iPhone") || text.contains("iOS") else { return text }
    #if os(macOS)
    return text.replacingOccurrences(of: "iPhone", with: "Mac").replacingOccurrences(of: "iOS", with: "macOS")
    #else
    guard UIDevice.current.userInterfaceIdiom == .pad else { return text }
    return text.replacingOccurrences(of: "iPhone", with: "iPad").replacingOccurrences(of: "iOS", with: "iPadOS")
    #endif
}

/// 用占位符格式化动态文案，允许不同语言调整词序。
func LF(_ key: String, _ values: CVarArg...) -> String {
    String(format: L(key), locale: Locale.current, arguments: values)
}

import Foundation

/// 界面文字。源码里写简体中文，其他语言在 Resources/*.lproj/Localizable.strings；没翻译到的原样显示中文。
func L(_ text: String.LocalizationValue) -> String { String(localized: text) }

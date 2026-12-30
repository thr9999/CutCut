import Foundation

/// 界面用哪种语言：中文或英文。
/// 换的只是界面上的写法。工程里存的东西（景别这些词、文件名、同步记录）不跟着变，
/// 所以两种语言看的是同一份工程，随时可以换回来。
public enum Lang {
    nonisolated(unsafe) public static var english = false
}

/// 界面上的一句话：中文版用前一句，英文版用后一句。
public func L(_ zh: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    Lang.english ? en() : zh()
}

/// 景别、角度、运镜、进入方式里常用的那些词，英文版里怎么写。
/// 工程里存的始终是中文那个词；自己另写的词原样显示。
public enum Terms {
    /// 英文版里的写法（景别用行内通用的缩写）和它的全称。
    private static let english: [String: (short: String, full: String)] = [
        // 景别
        "大远景": ("ELS", "Extreme long shot"), "远景": ("LS", "Long shot"), "全景": ("FS", "Full shot"),
        "中景": ("MLS", "Medium long shot"), "中近景": ("MS", "Medium shot"), "近景": ("MCU", "Medium close-up"),
        "特写": ("CU", "Close-up"), "大特写": ("ECU", "Extreme close-up"),
        // 角度
        "平视": ("Eye level", "Eye level"), "俯视": ("High", "High angle"), "仰视": ("Low", "Low angle"),
        "鸟瞰": ("Bird's-eye", "Bird's-eye view"), "倾斜": ("Dutch", "Dutch angle"),
        "主观": ("POV", "Point of view"), "过肩": ("OTS", "Over the shoulder"),
        // 运镜
        "固定": ("Static", "Static"), "推": ("Push in", "Push in"), "拉": ("Pull out", "Pull out"),
        "摇": ("Pan", "Pan / tilt"), "移": ("Track", "Tracking"), "跟": ("Follow", "Follow"),
        "升降": ("Crane", "Crane up / down"), "手持": ("Handheld", "Handheld"), "变焦": ("Zoom", "Zoom"),
        "甩": ("Whip", "Whip pan"),
        // 进入方式
        "切": ("Cut", "Cut"), "叠化": ("Dissolve", "Dissolve"), "淡入": ("Fade in", "Fade in"),
        "淡出": ("Fade out", "Fade out"), "划": ("Wipe", "Wipe"), "黑场": ("Black", "From black"),
        "匹配剪辑": ("Match cut", "Match cut"),
    ]

    /// 界面上怎么写这个词。「归不进这些词」的那个记号，两种语言都画成同一个符号。
    public static func shown(_ value: String) -> String {
        if value == Chain.beyond { return Chain.beyondSign }
        return Lang.english ? (english[value]?.short ?? value) : value
    }

    /// 这个词的全称（英文版里缩写旁边的说明）；中文版只有那个记号需要说明。
    public static func full(_ value: String) -> String? {
        if value == Chain.beyond { return L("说不清：归不进这些词", "Can't be put into these words") }
        guard Lang.english, let term = english[value], term.full != term.short else { return nil }
        return term.full
    }

    /// 一整栏怎么写：镜头里有过渡的，写成「全景→近景」。
    public static func chain(_ value: String, spaced: Bool = false) -> String {
        Chain.stages(value).map(shown).joined(separator: spaced ? " \(Chain.arrow) " : Chain.arrow)
    }
}

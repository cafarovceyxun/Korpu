import Foundation

enum HelperInfo {
    static let service = "com.cafarovceyxun.korpu.helper"
    static let plist = "com.cafarovceyxun.korpu.helper.plist"
    /// Yalnız eyni komandanın sertifikatı ilə imzalanmış proqram. `signingTeam`-i build.sh yaradır;
    /// sertifikatsız qurmada boşdur və heç bir proqram bu şərtə uyğun gəlmir.
    static func requirement(_ identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(signingTeam)\""
    }
}

/// Root xidməti yalnız profil qəbul edir; Xray konfiqurasiyasını özü qurur.
@objc protocol HelperProtocol {
    func start(profile: Data, route: String, direct: [String], reply: @escaping (String?) -> Void)
    func stop(reply: @escaping () -> Void)
    func status(reply: @escaping (Bool, [String]) -> Void)
}
